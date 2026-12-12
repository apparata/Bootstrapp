//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Foundation
import Observation
import BootstrappKit

/// Generates a project from each buildable template and builds it, with
/// BootstrappKit's ``TemplateBuildChecker``, one template at a time.
///
/// It only runs when the user asks: a check takes minutes. Results are kept
/// between launches together with a fingerprint of the template's files, so a
/// result for a template that has changed since is shown as outdated and does
/// not count toward the template's status.
@MainActor
@Observable
final class TemplateBuildCheckModel {

    struct Result {
        let check: TemplateBuildCheck
        /// The template's files changed after the check.
        let isOutdated: Bool
    }

    private struct StoredCheck: Codable {
        let check: TemplateBuildCheck
        let fingerprint: String
    }

    static let storageKey = "templateHealth.buildChecks"

    // MARK: State

    private(set) var isChecking = false
    /// The template being checked, and what it is doing.
    private(set) var currentTemplateID: String?
    private(set) var currentStage: TemplateBuildChecker.Stage?
    /// How many templates this run checks, and how many are done.
    private(set) var progress: (done: Int, total: Int) = (0, 0)

    private var stored: [String: StoredCheck]
    private var fingerprints: [String: String] = [:]
    private var task: Task<Void, Never>?

    init() {
        stored = Self.load()
    }

    /// Where checks generate and build projects, a folder per template.
    static var workingDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Bootstrapp", isDirectory: true)
            .appendingPathComponent("Build Checks", isDirectory: true)
    }

    // MARK: Templates

    /// Call whenever the templates are loaded or reloaded, to tell outdated results apart.
    func templatesDidLoad(_ templates: [BootstrappTemplate]) {
        let ids = Set(templates.map(\.id))
        let urls = templates.map { ($0.id, $0.url) }
        Task {
            let fingerprints = await Task.detached(priority: .utility) {
                Dictionary(urls.map { ($0.0, Self.fingerprint(of: $0.1)) }, uniquingKeysWith: { _, last in last })
            }.value
            self.fingerprints = fingerprints
            // Forget results for templates that no longer exist.
            let kept = stored.filter { ids.contains($0.key) }
            if kept.count != stored.count {
                stored = kept
                save()
            }
        }
    }

    /// The last result for the template, if it has been checked.
    func result(for template: BootstrappTemplate) -> Result? {
        guard let entry = stored[template.id] else { return nil }
        let isOutdated = fingerprints[template.id].map { $0 != entry.fingerprint } ?? false
        return Result(check: entry.check, isOutdated: isOutdated)
    }

    // MARK: Checking

    /// Checks the buildable templates among the given ones, one at a time, replacing a run
    /// in progress.
    func check(_ templates: [BootstrappTemplate]) {
        let buildable = templates.filter { TemplateBuildChecker.isBuildable($0.specification) }
        guard !buildable.isEmpty else { return }
        task?.cancel()
        isChecking = true
        progress = (0, buildable.count)

        task = Task {
            // Each check replaces only its own template's folder, so the logs of
            // other templates' kept results stay where those results point.
            let checker = TemplateBuildChecker(workingDirectory: Path(Self.workingDirectory.path))
            for template in buildable {
                if Task.isCancelled { break }
                currentTemplateID = template.id
                currentStage = nil
                let check = await checker.check(template) { stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.currentTemplateID == template.id else { return }
                        self.currentStage = stage
                    }
                }
                if Task.isCancelled { break }
                let fingerprint = await Task.detached(priority: .utility) {
                    Self.fingerprint(of: template.url)
                }.value
                fingerprints[template.id] = fingerprint
                stored[template.id] = StoredCheck(check: check, fingerprint: fingerprint)
                save()
                progress.done += 1
            }
            currentTemplateID = nil
            currentStage = nil
            isChecking = false
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        currentTemplateID = nil
        currentStage = nil
        isChecking = false
    }

    /// Waits for the run in progress, if any.
    func waitForCheck() async {
        await task?.value
    }

    // MARK: Fingerprints

    /// Changes when a file in the template is added, removed or modified.
    nonisolated static func fingerprint(of url: URL) -> String {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else {
            return ""
        }
        var count = 0
        var latest: TimeInterval = 0
        var size = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { continue }
            count += 1
            latest = max(latest, values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)
            size &+= values.fileSize ?? 0
        }
        return "\(count)|\(Int(latest))|\(size)"
    }

    // MARK: Storage

    private static func load() -> [String: StoredCheck] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let stored = try? JSONDecoder().decode([String: StoredCheck].self, from: data) else {
            return [:]
        }
        return stored
    }

    private func save() {
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

extension TemplateBuildChecker.Stage {

    var label: String {
        switch self {
        case .generating: return "Generating"
        case .findingSchemes: return "Finding scheme"
        case .building(let platform): return "Building \(platform)"
        }
    }
}
