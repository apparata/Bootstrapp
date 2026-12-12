//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import AppKit
import BootstrappKit
import MCPHost

/// An error a tool reports to the agent. The message says what to do next.
struct MCPToolError: Error, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
}

/// What the MCP tools do, on the templates loaded in the app. Main-actor isolated, so it works
/// on the same ``TemplatesModel`` as the window: package updates and `show_template` appear
/// there at once. Every tool returns compact JSON text.
@MainActor
final class BootstrappMCPService {

    private let templatesModel: TemplatesModel

    init(templatesModel: TemplatesModel) {
        self.templatesModel = templatesModel
    }

    func call(_ tool: String, _ arguments: [String: Value]) async throws -> String {
        let args = Arguments(arguments)
        switch tool {
        case "list_templates": return json(try listTemplates())
        case "get_template": return json(try getTemplate(args))
        case "generate_project": return json(try await generateProject(args))
        case "check_package_updates": return json(try await checkPackageUpdates(args))
        case "check_template_health": return json(try await checkTemplateHealth(args))
        case "check_template_builds": return json(try await checkTemplateBuilds(args))
        case "update_package_versions": return json(try await updatePackageVersions(args))
        case "show_template": return json(try showTemplate(args))
        case "validate_template": return json(try await validateTemplate(args))
        case "preview_template": return json(try await previewTemplate(args))
        default: throw MCPToolError("Unknown tool \"\(tool)\". Use tools/list for the available tools.")
        }
    }

    // MARK: - Templates

    private var allTemplates: [BootstrappTemplate] {
        templatesModel.templatesByCategory.values
            .joined()
            .map(\.template)
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private func listTemplates() throws -> [[String: Any]] {
        let templates = allTemplates
        guard !templates.isEmpty else {
            throw MCPToolError("No templates are loaded. Ask the user to drag their templates folder onto Bootstrapp's window.")
        }
        return templates.map { template in
            let specification = template.specification
            return [
                "id": template.id,
                "category": specification.type.category,
                "type": typeName(specification.type),
                "description": specification.description,
                "parameters": specification.parameters.count,
                "packages": specification.packages.count
            ]
        }
    }

    private func getTemplate(_ args: Arguments) throws -> [String: Any] {
        let template = try resolveTemplate(args)
        let specification = template.specification
        var result: [String: Any] = [
            "id": template.id,
            "category": specification.type.category,
            "type": typeName(specification.type),
            "description": specification.description,
            "path": template.url.filePath,
            "parameters": specification.parameters.map(describe),
            "packages": specification.packages.map { ["name": $0.name, "url": $0.url, "version": $0.version] }
        ]
        if case .xcodeProject = specification.type {
            result["project_format"] = specification.projectFormat.rawValue
        }
        let documentationURL = template.url.appending(path: "Bootstrapp.md")
        if let documentation = try? String(contentsOf: documentationURL, encoding: .utf8) {
            result["documentation"] = documentation
        }
        return result
    }

    private func describe(_ parameter: BootstrappParameter) -> [String: Any] {
        var result: [String: Any] = [
            "id": parameter.id,
            "name": parameter.name,
            "type": parameter.type.rawValue
        ]
        switch parameter.type {
        case .string:
            let sharedDefaults = templatesModel.sharedDefaults.values
            result["default"] = parameter.effectiveDefaultStringValue(sharedDefaults: sharedDefaults)
            if sharedDefaults[parameter.id] != nil {
                result["default_source"] = "settings"
            }
            if let regex = parameter.validationRegex {
                result["validation"] = regex.pattern
            }
            if !parameter.suggestions.isEmpty {
                result["suggestions"] = parameter.suggestions.map { suggestion -> [String: Any] in
                    var entry: [String: Any] = ["value": suggestion.value]
                    if let name = suggestion.name { entry["name"] = name }
                    return entry
                }
            }
        case .bool:
            result["default"] = parameter.defaultBoolValue
        case .option:
            result["options"] = parameter.options
            result["default"] = parameter.options.indices.contains(parameter.defaultOptionValue)
                ? parameter.options[parameter.defaultOptionValue]
                : parameter.defaultOptionValue
        }
        if let dependsOn = parameter.dependsOnParameter {
            result["depends_on"] = dependsOn
        }
        return result
    }

    private func typeName(_ type: BootstrappSpecification.ProjectType) -> String {
        switch type {
        case .general: return "General"
        case .swiftPackage: return "Swift Package"
        case .xcodeProject: return "Xcode Project"
        case .generalMetaTemplate: return "General Meta Template"
        case .swiftMetaTemplate: return "Swift Meta Template"
        case .xcodeMetaTemplate: return "Xcode Meta Template"
        }
    }

    // MARK: - Generating

    private func generateProject(_ args: Arguments) async throws -> [String: Any] {
        let template = try resolveTemplate(args)
        let parameters = try parameterValues(for: template, from: args.object("parameters") ?? [:])
        let packages = try packageList(for: template, from: args)
        let outputDirectory = try args.string("output_directory").map(resolveDirectory)
        let openIn = args.string("open_in") ?? "none"
        guard ["none", "finder", "xcode"].contains(openIn) else {
            throw MCPToolError("open_in must be none, finder or xcode.")
        }

        // Instantiating runs XcodeGen and copies files: keep it off the main actor.
        let outputPath = try await Task.detached {
            try Bootstrapp(
                template: template,
                parameters: parameters,
                packages: packages,
                outputDirectory: outputDirectory.map { Path($0.filePath) }
            ).instantiateTemplate()
        }.value

        let isXcodeProject = outputPath.url.pathExtension == "xcodeproj"
        let folder = isXcodeProject ? outputPath.deletingLastComponent.url : outputPath.url
        switch openIn {
        case "finder": NSWorkspace.shared.open(folder)
        case "xcode": NSWorkspace.shared.open(outputPath.url)
        default: break
        }

        var result: [String: Any] = [
            "template": template.id,
            "output_folder": folder.filePath
        ]
        if isXcodeProject {
            result["xcode_project"] = outputPath.url.filePath
        }
        return result
    }

    /// The template's parameters with the given values applied, validated as the app's form does.
    private func parameterValues(
        for template: BootstrappTemplate,
        from given: [String: Value],
        validating: Bool = true
    ) throws -> [BootstrappParameter] {
        let specification = template.specification
        let known = Set(specification.parameters.map(\.id))
        let unknown = given.keys.filter { !known.contains($0) }.sorted()
        guard unknown.isEmpty else {
            throw MCPToolError("Unknown parameter(s) \(unknown.joined(separator: ", ")) for \(template.id). Its parameters are: \(known.sorted().joined(separator: ", ")).")
        }

        let sharedDefaults = templatesModel.sharedDefaults.values
        var parameters: [BootstrappParameter] = []
        for parameter in specification.parameters {
            let value = given[parameter.id]
            switch parameter.type {
            case .string:
                let text = value.flatMap { $0.stringValue ?? $0.intValue.map(String.init) }
                    ?? parameter.effectiveDefaultStringValue(sharedDefaults: sharedDefaults)
                parameters.append(parameter.withValue(value: text))
            case .bool:
                var flag = parameter.defaultBoolValue
                if let value {
                    guard let parsed = value.boolValue ?? value.stringValue.flatMap({ Bool($0.lowercased()) }) else {
                        throw MCPToolError("\(parameter.id) is a bool parameter: give true or false.")
                    }
                    flag = parsed
                }
                parameters.append(parameter.withValue(value: flag))
            case .option:
                var index = parameter.defaultOptionValue
                if let value {
                    if let number = value.intValue, parameter.options.indices.contains(number) {
                        index = number
                    } else if let text = value.stringValue,
                              let match = parameter.options.firstIndex(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) {
                        index = match
                    } else {
                        throw MCPToolError("\(parameter.id) must be one of: \(parameter.options.joined(separator: ", ")) (or its index).")
                    }
                }
                parameters.append(parameter.withValue(value: index))
            }
        }

        guard validating else { return parameters }

        // String parameters must match their regex, unless the parameter they depend on is off
        // (a bool) or empty (a string), as in the app's form.
        let invalid = parameters.filter { parameter in
            guard parameter.type == .string else { return false }
            if let dependsOn = parameter.dependsOnParameter,
               let other = parameters.first(where: { $0.id == dependsOn }) {
                if other.type == .bool, !other.boolValue { return false }
                if other.type == .string, other.stringValue.isEmpty { return false }
            }
            return !(parameter.validationRegex?.isMatch(parameter.stringValue) ?? true)
        }
        guard invalid.isEmpty else {
            let details = invalid.map { "\($0.id) = \"\($0.stringValue)\" (must match \($0.validationRegex?.pattern ?? ""))" }
            throw MCPToolError("Invalid parameter value(s): \(details.joined(separator: "; ")). Pass them in parameters.")
        }
        return parameters
    }

    private func packageList(for template: BootstrappTemplate, from args: Arguments) throws -> [BootstrappPackage] {
        guard let given = args.array("packages") else {
            return template.specification.packages
        }
        return try given.map { item in
            guard let object = item.objectValue,
                  let name = object["name"]?.stringValue,
                  let url = object["url"]?.stringValue,
                  let version = object["version"]?.stringValue else {
                throw MCPToolError("Each package needs name, url and version strings.")
            }
            return BootstrappPackage(name: name, url: url, version: version)
        }
    }

    private func resolveDirectory(_ text: String) throws -> URL {
        let expanded = (text as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            throw MCPToolError("output_directory must be an absolute path or start with ~/.")
        }
        return URL(filePath: expanded, directoryHint: .isDirectory).standardizedFileURL
    }

    // MARK: - Packages

    private func checkPackageUpdates(_ args: Arguments) async throws -> [[String: Any]] {
        let template = try resolveTemplate(args)
        let health = templatesModel.health
        health.checkPackages(onlyUnchecked: true)
        let updates = await PackageVersionChecker().checkForUpdates(template.specification.packages)
        await health.waitForChecks()
        return updates.map { update in
            var result = describe(update)
            let advisories = health.advisories(for: update.package)
            if !advisories.isEmpty {
                result["advisories"] = advisories.map(describe)
            }
            return result
        }
    }

    private func checkTemplateHealth(_ args: Arguments) async throws -> [String: Any] {
        guard !allTemplates.isEmpty else {
            throw MCPToolError("No templates are loaded. Ask the user to drag their templates folder onto Bootstrapp's window.")
        }
        let health = templatesModel.health
        if args.bool("check_packages", default: true) {
            health.checkPackages()
        }
        await health.waitForChecks()
        let includeHealthy = args.bool("include_healthy")
        let reports = health.reports.filter { includeHealthy || $0.status != .healthy }

        var result: [String: Any] = [
            "templates_checked": health.templates.count,
            "templates": reports.map { report -> [String: Any] in
                var entry: [String: Any] = [
                    "template": report.template.id,
                    "status": statusName(report.status),
                    "errors": report.errorCount,
                    "warnings": report.warningCount
                ]
                let advisories = report.vulnerablePackages.flatMap { package in
                    package.advisories.map { advisory -> [String: Any] in
                        var item = describe(advisory)
                        item["package"] = package.package.name
                        item["version"] = package.package.version
                        return item
                    }
                }
                if !advisories.isEmpty {
                    entry["advisories"] = advisories
                }
                let updates = report.updatablePackages.compactMap { package -> [String: Any]? in
                    guard let update = package.update else { return nil }
                    return [
                        "name": package.package.name,
                        "current": package.package.version,
                        "latest": update.latestVersion ?? "",
                        "major": update.status == .major
                    ]
                }
                if !updates.isEmpty {
                    entry["updates"] = updates
                }
                if let build = report.build, !build.check.isSkipped {
                    entry["build"] = describe(build)
                }
                return entry
            }
        ]
        if let date = health.lastPackageCheck {
            result["packages_checked_at"] = ISO8601DateFormatter().string(from: date)
        } else {
            result["packages_checked"] = false
        }
        if let problem = health.advisoryProblem {
            result["advisory_problem"] = problem
        }
        return result
    }

    // MARK: - Build checks

    private func checkTemplateBuilds(_ args: Arguments) async throws -> [String: Any] {
        guard !allTemplates.isEmpty else {
            throw MCPToolError("No templates are loaded. Ask the user to drag their templates folder onto Bootstrapp's window.")
        }
        let names = args.strings("templates") ?? []
        let templates = try names.isEmpty ? allTemplates : names.map { try resolveTemplate(named: $0) }
        let buildable = templates.filter { TemplateBuildChecker.isBuildable($0.specification) }
        let skipped = templates.filter { !TemplateBuildChecker.isBuildable($0.specification) }.map(\.id)
        if !names.isEmpty, buildable.isEmpty {
            throw MCPToolError("Nothing to build in \(skipped.joined(separator: ", ")). Only Swift Package and Xcode Project templates are built.")
        }

        let builds = templatesModel.health.builds
        if args.bool("run", default: true) {
            if builds.isChecking {
                throw MCPToolError("A build check is already running in Bootstrapp. Try again when it has finished, or pass run: false to read the last results.")
            }
            builds.check(buildable)
            await builds.waitForCheck()
        }

        var result: [String: Any] = [
            "templates": buildable.map { template -> [String: Any] in
                guard let build = builds.result(for: template) else {
                    return ["template": template.id, "checked": false]
                }
                var entry = describe(build)
                entry["template"] = template.id
                return entry
            }
        ]
        if !skipped.isEmpty {
            result["not_buildable"] = skipped
        }
        return result
    }

    private func describe(_ result: TemplateBuildCheckModel.Result) -> [String: Any] {
        let check = result.check
        var entry: [String: Any] = [
            "status": check.isSkipped ? "skipped" : (check.succeeded ? "succeeded" : "failed"),
            "checked_at": ISO8601DateFormatter().string(from: check.date),
            "seconds": Int(check.duration.rounded()),
            "outdated": result.isOutdated,
            "parameters": check.parameterValues
        ]
        if let failure = check.failure {
            entry["failure"] = failure
        }
        if let reason = check.skippedReason {
            entry["skipped_reason"] = reason
        }
        if !check.builds.isEmpty {
            entry["builds"] = check.builds.map { build -> [String: Any] in
                var item: [String: Any] = [
                    "platform": build.platform,
                    "succeeded": build.succeeded,
                    "log": build.logPath
                ]
                if !build.errors.isEmpty {
                    item["errors"] = build.errors
                }
                return item
            }
        }
        return entry
    }

    private func statusName(_ status: TemplateHealthModel.Status) -> String {
        switch status {
        case .healthy: return "healthy"
        case .updatesAvailable: return "updates_available"
        case .warnings: return "warnings"
        case .vulnerable: return "vulnerable"
        case .errors: return "errors"
        }
    }

    private func describe(_ advisory: PackageAdvisory) -> [String: Any] {
        var result: [String: Any] = [
            "id": advisory.identifier,
            "severity": advisory.severity.rawValue,
            "summary": advisory.summary
        ]
        if let cve = advisory.cve { result["cve"] = cve }
        if let range = advisory.vulnerableVersionRange { result["affected_versions"] = range }
        if let fixed = advisory.firstPatchedVersion { result["fixed_in"] = fixed }
        if let url = advisory.url { result["url"] = url.absoluteString }
        return result
    }

    private func updatePackageVersions(_ args: Arguments) async throws -> [String: Any] {
        let template = try resolveTemplate(args)
        let packages = template.specification.packages
        let names = args.strings("packages")
        if let names {
            let known = Set(packages.map(\.name))
            let unknown = names.filter { !known.contains($0) }
            guard unknown.isEmpty else {
                throw MCPToolError("\(template.id) has no package(s) named \(unknown.joined(separator: ", ")). Its packages are: \(packages.map(\.name).joined(separator: ", ")).")
            }
        }
        let includeMajor = args.bool("include_major")

        let updates = await PackageVersionChecker().checkForUpdates(packages)
        let chosen = updates.filter { update in
            guard update.isUpdateAvailable else { return false }
            if let names { return names.contains(update.package.name) }
            return update.status == .minorOrPatch || (includeMajor && update.status == .major)
        }

        var versions: [String: String] = [:]
        for update in chosen {
            if let latest = update.latestVersion {
                versions[update.package.name] = latest
            }
        }
        if !versions.isEmpty {
            try SpecificationPackageVersionWriter().updateVersions(
                versions,
                inSpecificationAt: template.url.appending(path: "Bootstrapp.json"))
            try templatesModel.reloadTemplates()
        }

        let skipped = updates.filter { $0.isUpdateAvailable && versions[$0.package.name] == nil }
        return [
            "template": template.id,
            "updated": chosen.map { ["name": $0.package.name, "from": $0.package.version, "to": $0.latestVersion ?? ""] },
            "not_updated": skipped.map(describe)
        ]
    }

    private func describe(_ update: PackageUpdate) -> [String: Any] {
        var result: [String: Any] = ["name": update.package.name, "current": update.package.version]
        if let latest = update.latestVersion {
            result["latest"] = latest
        }
        switch update.status {
        case .upToDate: result["status"] = "up_to_date"
        case .minorOrPatch: result["status"] = "minor_or_patch"
        case .major: result["status"] = "major"
        case .unknown(let reason):
            result["status"] = "unknown"
            result["reason"] = reason
        }
        return result
    }

    // MARK: - Validating and previewing

    private func validateTemplate(_ args: Arguments) async throws -> [String: Any] {
        let template = try resolveTemplate(args)
        // Reads and renders every file: keep it off the main actor.
        let issues = await Task.detached {
            BootstrappTemplateValidator(template: template).validate()
        }.value
        return [
            "template": template.id,
            "path": template.url.filePath,
            "errors": issues.filter { $0.severity == .error }.count,
            "warnings": issues.filter { $0.severity == .warning }.count,
            "issues": issues.map { issue -> [String: Any] in
                var result: [String: Any] = [
                    "severity": issue.severity.rawValue,
                    "file": issue.file,
                    "message": issue.message
                ]
                if let line = issue.line {
                    result["line"] = line
                }
                return result
            }
        ]
    }

    private func previewTemplate(_ args: Arguments) async throws -> [String: Any] {
        let template = try resolveTemplate(args)
        let parameters = try parameterValues(for: template, from: args.object("parameters") ?? [:], validating: false)
        let bootstrapp = Bootstrapp(template: template, parameters: parameters, packages: template.specification.packages)
        let file = args.string("file")
        let includeExcluded = args.values["include_excluded"]?.boolValue ?? true

        return try await Task.detached { () throws -> [String: Any] in
            let preview = try bootstrapp.preview()
            let files = preview.entries.filter { !$0.isDirectory }

            if let file {
                guard let entry = files.first(where: { $0.sourcePath == file || $0.renderedPath == file }) else {
                    throw MCPToolError("No file \"\(file)\" in \(template.id). Call preview_template without file for the list.")
                }
                var result: [String: Any] = ["source": entry.sourcePath, "path": entry.renderedPath]
                if let reason = entry.exclusionReason {
                    result["excluded_by"] = reason
                }
                do {
                    switch try bootstrapp.previewContent(ofSourcePath: entry.sourcePath) {
                    case .text(let text): result["content"] = text
                    case .binary(let count): result["binary_bytes"] = count
                    }
                } catch {
                    result["error"] = error.localizedDescription
                }
                return result
            }

            let listed = includeExcluded ? files : files.filter(\.isIncluded)
            return [
                "template": template.id,
                "output_folder_name": preview.outputDirectoryName,
                "included_files": files.filter(\.isIncluded).count,
                "excluded_files": files.count - files.filter(\.isIncluded).count,
                "files": listed.map { entry -> [String: Any] in
                    var result: [String: Any] = ["path": entry.renderedPath, "rendered": entry.isParametrized]
                    if entry.sourcePath != entry.renderedPath {
                        result["source"] = entry.sourcePath
                    }
                    if let reason = entry.exclusionReason {
                        result["excluded_by"] = reason
                    }
                    if let error = entry.error {
                        result["error"] = error
                    }
                    return result
                }
            ]
        }.value
    }

    // MARK: - Window

    private func showTemplate(_ args: Arguments) throws -> [String: Any] {
        let template = try resolveTemplate(args)
        templatesModel.templateSelection = templatesModel.templatesByCategory.values
            .joined()
            .first { $0.id == template.id }
        NSApp.activate()
        return ["shown": template.id]
    }

    // MARK: - Helpers

    /// Finds a template by id: an exact (case-insensitive) match, else a unique prefix, else a unique substring.
    private func resolveTemplate(_ args: Arguments) throws -> BootstrappTemplate {
        try resolveTemplate(named: try args.require("template"))
    }

    private func resolveTemplate(named query: String) throws -> BootstrappTemplate {
        let templates = allTemplates
        guard !templates.isEmpty else {
            throw MCPToolError("No templates are loaded. Ask the user to drag their templates folder onto Bootstrapp's window.")
        }
        if let exact = templates.first(where: { $0.id.caseInsensitiveCompare(query) == .orderedSame }) {
            return exact
        }
        for matches in [
            templates.filter { $0.id.lowercased().hasPrefix(query.lowercased()) },
            templates.filter { $0.id.localizedCaseInsensitiveContains(query) }
        ] {
            if matches.count == 1 {
                return matches[0]
            }
            if matches.count > 1 {
                throw MCPToolError("\"\(query)\" matches several templates: \(matches.map(\.id).joined(separator: ", ")). Give the full id.")
            }
        }
        throw MCPToolError("No template \"\(query)\". Templates: \(templates.map(\.id).joined(separator: ", ")).")
    }

    private func json(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "\(object)"
        }
        return String(decoding: data, as: UTF8.self)
    }
}

private extension URL {
    /// The file path without percent encoding or a trailing slash.
    var filePath: String {
        let path = path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

/// Tool arguments, with the conversions the tools need.
private struct Arguments {
    let values: [String: Value]
    init(_ values: [String: Value]) { self.values = values }

    func string(_ key: String) -> String? {
        guard let value = values[key], let text = value.stringValue, !text.isEmpty else { return nil }
        return text
    }

    func require(_ key: String) throws -> String {
        guard let value = string(key) else { throw MCPToolError("Missing required argument \"\(key)\".") }
        return value
    }

    func bool(_ key: String, default defaultValue: Bool = false) -> Bool {
        values[key]?.boolValue ?? defaultValue
    }

    func array(_ key: String) -> [Value]? {
        values[key]?.arrayValue
    }

    func strings(_ key: String) -> [String]? {
        values[key]?.arrayValue?.compactMap(\.stringValue)
    }

    func object(_ key: String) -> [String: Value]? {
        values[key]?.objectValue
    }
}
