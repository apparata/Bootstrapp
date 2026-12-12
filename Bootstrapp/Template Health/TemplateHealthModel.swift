//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Foundation
import Observation
import BootstrappKit

/// Keeps track of the health of every loaded template: the mistakes
/// ``BootstrappTemplateValidator`` finds, newer package versions, and known
/// security advisories for the package versions the templates use, and the
/// results of generate-and-build checks (``TemplateBuildCheckModel``).
///
/// Validation runs whenever the templates are (re)loaded. Packages are checked
/// when the templates are first loaded (if automatic checks are on) and when the
/// user asks. Each distinct package version is checked once, however many
/// templates use it. Advisory lookups are limited by GitHub to 60 an hour, so
/// their results are kept on disk for ``advisoryCacheLifetime``.
@MainActor
@Observable
final class TemplateHealthModel {

    // MARK: Types

    /// A package as the checks see it: the same repository at the same version
    /// is checked once, however many templates use it.
    struct PackageKey: Hashable, Codable {
        let url: String
        let version: String

        init(_ package: BootstrappPackage) {
            var url = package.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            while url.hasSuffix("/") { url.removeLast() }
            if url.hasSuffix(".git") { url.removeLast(4) }
            self.url = url
            self.version = package.version.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Ordered from good to bad, so the worst status of several is their `max()`.
    enum Status: Int, Comparable {
        case healthy
        case updatesAvailable
        case warnings
        case vulnerable
        case errors

        static func < (lhs: Status, rhs: Status) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct PackageHealth: Identifiable {
        var id: String { package.name }
        let package: BootstrappPackage
        /// `nil` until the package has been checked.
        let update: PackageUpdate?
        /// `nil` until the package's advisories have been looked up.
        let checkedAdvisories: [PackageAdvisory]?
        /// Why the advisories could not be looked up, if they couldn't.
        let advisoryFailure: String?

        var advisories: [PackageAdvisory] { checkedAdvisories ?? [] }
    }

    struct Report {
        let template: BootstrappTemplate
        /// `nil` until the template has been validated.
        let issues: [BootstrappTemplateIssue]?
        let packages: [PackageHealth]
        /// The last generate-and-build check, if the template has been checked.
        let build: TemplateBuildCheckModel.Result?

        /// A build check that failed and is still current.
        var buildFailed: Bool { build.map { !$0.isOutdated && $0.check.failed } ?? false }

        var errorCount: Int { issues?.filter { $0.severity == .error }.count ?? 0 }
        var warningCount: Int { (issues?.count ?? 0) - errorCount }
        var vulnerablePackages: [PackageHealth] { packages.filter { !$0.advisories.isEmpty } }
        var updatablePackages: [PackageHealth] { packages.filter { $0.update?.isUpdateAvailable == true } }
        var advisoryCount: Int { packages.reduce(0) { $0 + $1.advisories.count } }

        var status: Status {
            if errorCount > 0 || buildFailed { return .errors }
            if !vulnerablePackages.isEmpty { return .vulnerable }
            if warningCount > 0 { return .warnings }
            if !updatablePackages.isEmpty { return .updatesAvailable }
            return .healthy
        }

        /// One line describing everything that needs attention, or `nil` if nothing does.
        var summary: String? {
            var parts: [String] = []
            if buildFailed { parts.append("build failed") }
            if errorCount > 0 { parts.append(Self.count(errorCount, "error")) }
            if warningCount > 0 { parts.append(Self.count(warningCount, "warning")) }
            if advisoryCount > 0 { parts.append(Self.count(advisoryCount, "security advisory", "security advisories")) }
            if !updatablePackages.isEmpty { parts.append(Self.count(updatablePackages.count, "package update")) }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }

        private static func count(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
            "\(count) \(count == 1 ? singular : (plural ?? singular + "s"))"
        }
    }

    private struct CachedAdvisories: Codable {
        let date: Date
        let advisories: [PackageAdvisory]
    }

    // MARK: Settings

    static let automaticChecksKey = "templateHealth.checkPackagesAutomatically"
    static let advisoryCacheKey = "templateHealth.advisoryCache"

    /// How long a successful advisory lookup is reused.
    static let advisoryCacheLifetime: TimeInterval = 12 * 60 * 60

    var checksPackagesAutomatically: Bool {
        UserDefaults.standard.object(forKey: Self.automaticChecksKey) as? Bool ?? true
    }

    // MARK: State

    /// Generate-and-build checks, run when the user asks.
    let builds = TemplateBuildCheckModel()

    /// Whether the main window shows the overview sheet.
    var isShowingOverview = false

    private(set) var templates: [BootstrappTemplate] = []

    private(set) var isValidating = false
    private(set) var isCheckingPackages = false

    /// When packages were last checked in this session.
    private(set) var lastPackageCheck: Date?

    /// Why the last package check could not look up some advisories, if it couldn't.
    private(set) var advisoryProblem: String?

    private var issuesByTemplateID: [String: [BootstrappTemplateIssue]] = [:]
    private var updates: [PackageKey: PackageUpdate] = [:]
    private var advisoryFailures: [PackageKey: String] = [:]
    private var advisoryCache: [PackageKey: CachedAdvisories]

    private var validationTask: Task<Void, Never>?
    private var packageTask: Task<Void, Never>?

    init() {
        advisoryCache = Self.loadAdvisoryCache()
    }

    // MARK: Templates

    /// Call whenever the templates are loaded or reloaded.
    func templatesDidLoad(_ templates: [BootstrappTemplate]) {
        let isFirstLoad = self.templates.isEmpty
        self.templates = templates.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        let ids = Set(templates.map(\.id))
        issuesByTemplateID = issuesByTemplateID.filter { ids.contains($0.key) }
        validateAll()
        builds.templatesDidLoad(templates)

        if lastPackageCheck != nil {
            // Check package versions that are new since the last check, e.g.
            // after updating a template's packages.
            checkPackages(onlyUnchecked: true)
        } else if isFirstLoad, checksPackagesAutomatically, !templates.isEmpty {
            checkPackages()
        }
    }

    func templatesDidUnload() {
        validationTask?.cancel()
        packageTask?.cancel()
        builds.cancel()
        templates = []
        issuesByTemplateID = [:]
        isValidating = false
        isCheckingPackages = false
        lastPackageCheck = nil
    }

    // MARK: Reports

    var reports: [Report] {
        templates.map(report)
    }

    func report(for template: BootstrappTemplate) -> Report {
        Report(template: template,
               issues: issuesByTemplateID[template.id],
               packages: template.specification.packages.map(health),
               build: builds.result(for: template))
    }

    func status(ofTemplateWithID id: String) -> Status? {
        guard let template = templates.first(where: { $0.id == id }) else {
            return nil
        }
        return report(for: template).status
    }

    /// The known advisories for a package at its current version.
    func advisories(for package: BootstrappPackage) -> [PackageAdvisory] {
        advisoryCache[PackageKey(package)]?.advisories ?? []
    }

    private func health(of package: BootstrappPackage) -> PackageHealth {
        let key = PackageKey(package)
        return PackageHealth(package: package,
                             update: updates[key],
                             checkedAdvisories: advisoryCache[key]?.advisories,
                             advisoryFailure: advisoryCache[key] == nil ? advisoryFailures[key] : nil)
    }

    // MARK: Validation

    private func validateAll() {
        validationTask?.cancel()
        let templates = templates
        isValidating = !templates.isEmpty
        validationTask = Task {
            let results = await Task.detached(priority: .utility) {
                templates.map { ($0.id, BootstrappTemplateValidator(template: $0).validate()) }
            }.value
            guard !Task.isCancelled else { return }
            issuesByTemplateID = Dictionary(results, uniquingKeysWith: { _, last in last })
            isValidating = false
        }
    }

    // MARK: Packages

    /// Checks every package version the templates use for newer versions and
    /// advisories. Advisory results younger than ``advisoryCacheLifetime`` are reused.
    ///
    /// - Parameter onlyUnchecked: only check package versions that have not been
    ///   checked yet.
    func checkPackages(onlyUnchecked: Bool = false) {
        var packagesByKey: [PackageKey: BootstrappPackage] = [:]
        for template in templates {
            for package in template.specification.packages {
                packagesByKey[PackageKey(package)] = package
            }
        }
        let now = Date()
        let versionKeys = packagesByKey.keys.filter { !onlyUnchecked || updates[$0] == nil }
        let advisoryKeys = packagesByKey.keys.filter { key in
            guard let cached = advisoryCache[key] else { return true }
            return now.timeIntervalSince(cached.date) > Self.advisoryCacheLifetime
        }
        guard !versionKeys.isEmpty || !advisoryKeys.isEmpty else {
            return
        }

        packageTask?.cancel()
        isCheckingPackages = true
        advisoryProblem = nil
        let versionPackages = versionKeys.compactMap { packagesByKey[$0] }
        let advisoryPackages = advisoryKeys.compactMap { packagesByKey[$0] }

        packageTask = Task {
            async let versionResults = PackageVersionChecker().checkForUpdates(versionPackages)
            async let advisoryResults = PackageAdvisoryChecker().check(advisoryPackages)
            let (newUpdates, newAdvisories) = await (versionResults, advisoryResults)
            guard !Task.isCancelled else { return }

            for update in newUpdates {
                updates[PackageKey(update.package)] = update
            }
            var problems: [String] = []
            for check in newAdvisories {
                let key = PackageKey(check.package)
                switch check.result {
                case .advisories(let advisories):
                    advisoryCache[key] = CachedAdvisories(date: Date(), advisories: advisories)
                    advisoryFailures[key] = nil
                case .failed(let message):
                    advisoryFailures[key] = message
                    problems.append(message)
                }
            }
            if let first = problems.first {
                advisoryProblem = problems.count == 1
                    ? first
                    : "\(first) (\(problems.count) packages could not be checked.)"
            }
            saveAdvisoryCache()
            lastPackageCheck = Date()
            isCheckingPackages = false
        }
    }

    /// Waits for the validation and package check in progress, if any.
    func waitForChecks() async {
        await validationTask?.value
        await packageTask?.value
    }

    // MARK: Advisory Cache

    private static func loadAdvisoryCache() -> [PackageKey: CachedAdvisories] {
        guard let data = UserDefaults.standard.data(forKey: advisoryCacheKey),
              let entries = try? JSONDecoder().decode([CacheEntry].self, from: data) else {
            return [:]
        }
        return Dictionary(entries.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    private func saveAdvisoryCache() {
        let entries = advisoryCache.map { CacheEntry(key: $0.key, value: $0.value) }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.advisoryCacheKey)
        }
    }

    private struct CacheEntry: Codable {
        let key: PackageKey
        let value: CachedAdvisories
    }
}
