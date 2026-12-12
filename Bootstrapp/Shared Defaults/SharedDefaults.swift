//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Foundation
import Observation
import BootstrappKit

/// Default values for string parameters, by parameter id, that apply to every template, so
/// values like the bundle ID prefix or the copyright holder are set once in Settings instead
/// of in each template. A shared default wins over the template's own default. An empty value
/// means "use the template's default".
@MainActor
@Observable
final class SharedDefaults {

    struct Suggestion: Identifiable {
        let id: String
        let name: String
    }

    /// Parameters many templates have, always listed in Settings.
    static let suggestions: [Suggestion] = [
        Suggestion(id: "COPYRIGHT_HOLDER", name: "Copyright Holder"),
        Suggestion(id: "BUNDLE_ID_PREFIX", name: "Bundle ID Prefix"),
        Suggestion(id: "DEVELOPMENT_TEAM", name: "Development Team"),
        Suggestion(id: "GITHUB_USER", name: "GitHub User")
    ]

    static let storageKey = "sharedParameterDefaults"

    /// Every entry, by parameter id, including empty ones the user listed but hasn't filled in.
    private(set) var entries: [String: String]

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        entries = userDefaults.dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
    }

    /// The values in effect: entries that aren't empty.
    var values: [String: String] {
        entries.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The ids listed in Settings: the suggestions first, then the others in id order.
    var listedIDs: [String] {
        let suggested = Self.suggestions.map(\.id)
        return suggested + entries.keys.filter { !suggested.contains($0) }.sorted()
    }

    func value(for id: String) -> String {
        entries[id] ?? ""
    }

    func setValue(_ value: String, for id: String) {
        guard entries[id] != value else { return }
        entries[id] = value
        save()
    }

    /// Lists a parameter in Settings, with no value yet.
    func add(_ id: String) {
        guard entries[id] == nil else { return }
        entries[id] = ""
        save()
    }

    func remove(_ id: String) {
        guard entries[id] != nil else { return }
        entries[id] = nil
        save()
    }

    private func save() {
        userDefaults.set(entries, forKey: Self.storageKey)
    }
}

extension BootstrappParameter {

    /// The default for this parameter: the shared default for its id, if it is a string
    /// parameter and one is set, otherwise the template's own default.
    func effectiveDefaultStringValue(sharedDefaults: [String: String]) -> String {
        guard type == .string, let shared = sharedDefaults[id] else {
            return defaultStringValue
        }
        return shared
    }
}
