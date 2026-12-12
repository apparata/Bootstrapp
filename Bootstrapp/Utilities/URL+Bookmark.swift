//
//  Copyright © 2021 Apparata AB. All rights reserved.
//

import Foundation

private func bookmarkKey(from id: String) -> String {
    "scopedbookmark_\(id)"
}

/// Bookmarks are used so that the template root folder is still found if it
/// is moved or renamed. The app is not sandboxed, so they are plain bookmarks
/// rather than security-scoped ones.
extension URL {

    static func deleteBookmark(id: String) {
        UserDefaults.standard.removeObject(forKey: bookmarkKey(from: id))
    }

    func persistAsBookmark(id: String) throws {
        let bookmarkData = try bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil)
        UserDefaults.standard.set(bookmarkData, forKey: bookmarkKey(from: id))
    }

    static func restoreFromBookmark(id: String) throws -> URL? {
        guard let bookmarkData = UserDefaults.standard.data(forKey: bookmarkKey(from: id)) else {
            return nil
        }

        // Also resolves security-scoped bookmarks saved by earlier, sandboxed
        // versions of the app.
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: bookmarkData,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale)
        if isStale {
            try url.persistAsBookmark(id: id)
        }
        return url
    }
}

// MARK: - Migration from the sandboxed app

/// Earlier versions of Bootstrapp were sandboxed, so their user defaults live
/// in the app's container. Copy them over once, so that e.g. the template root
/// folder is remembered after updating.
enum SandboxContainerMigration {

    private static let migratedKey = "migratedFromSandboxContainer"

    static func migrateUserDefaultsIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migratedKey) else {
            return
        }
        defer {
            defaults.set(true, forKey: migratedKey)
        }

        guard let bundleID = Bundle.main.bundleIdentifier else {
            return
        }
        let containerPreferencesURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)/Data/Library/Preferences/\(bundleID).plist")
        guard let data = try? Data(contentsOf: containerPreferencesURL),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return
        }

        // App and Sparkle settings; skip keys managed by the system.
        let systemPrefixes = ["NS", "Apple", "com.apple."]
        for (key, value) in values where defaults.object(forKey: key) == nil {
            if systemPrefixes.contains(where: { key.hasPrefix($0) }) {
                continue
            }
            defaults.set(value, forKey: key)
        }
    }
}
