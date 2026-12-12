//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import BootstrappKit

/// Checks a template's packages for newer versions, and updates the chosen
/// ones in the template's `Bootstrapp.json`.
struct PackageUpdatesSheet: View {

    let template: BootstrappTemplate

    @Environment(TemplatesModel.self) private var templatesModel
    @Environment(\.dismiss) private var dismiss

    @State private var updates: [PackageUpdate]?
    @State private var selection = Set<String>()
    @State private var errorMessage: String?
    @State private var isWriting = false

    private var availableUpdates: [PackageUpdate] {
        updates?.filter(\.isUpdateAvailable) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Package Updates")
                .font(.headline)
            Text("Updates the package versions in this template's Bootstrapp.json.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            content
                .frame(width: 520, height: 360)
                .padding(.top, 14)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .padding(.top, 10)
            }

            buttons
                .padding(.top, 14)
        }
        .padding(EdgeInsets(top: 22, leading: 22, bottom: 16, trailing: 22))
        .task {
            await checkForUpdates()
        }
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        if let updates {
            List {
                if availableUpdates.isEmpty {
                    Label("All packages are up to date.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .padding(.vertical, 4)
                }
                ForEach(updates) { update in
                    PackageUpdateRow(update: update,
                                     advisories: templatesModel.health.advisories(for: update.package),
                                     isSelected: binding(for: update))
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        } else {
            VStack(spacing: 10) {
                ProgressView()
                Text("Checking \(template.specification.packages.count) packages…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var buttons: some View {
        HStack {
            if !availableUpdates.isEmpty {
                Button("Select All") {
                    selection = Set(availableUpdates.map(\.id))
                }
                Button("Select None") {
                    selection = []
                }
                .disabled(selection.isEmpty)
            }
            Spacer()
            Button("Cancel", role: .cancel) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Button("Update All") {
                apply(availableUpdates)
            }
            .disabled(availableUpdates.isEmpty || isWriting)
            Button("Update Selected (\(selection.count))") {
                apply(availableUpdates.filter { selection.contains($0.id) })
            }
            .keyboardShortcut(.defaultAction)
            .disabled(selection.isEmpty || isWriting)
        }
    }

    private func binding(for update: PackageUpdate) -> Binding<Bool> {
        Binding {
            selection.contains(update.id)
        } set: { isSelected in
            if isSelected {
                selection.insert(update.id)
            } else {
                selection.remove(update.id)
            }
        }
    }

    // MARK: - Actions

    private func checkForUpdates() async {
        let health = templatesModel.health
        // Look up advisories for any of the template's package versions not yet checked.
        health.checkPackages(onlyUnchecked: true)
        let results = await PackageVersionChecker().checkForUpdates(template.specification.packages)
        await health.waitForChecks()
        // Breaking (major) updates are opt-in, unless the current version has
        // known security advisories.
        selection = Set(results.filter { update in
            update.status == .minorOrPatch
                || (update.isUpdateAvailable && !health.advisories(for: update.package).isEmpty)
        }.map(\.id))
        updates = results
    }

    private func apply(_ chosenUpdates: [PackageUpdate]) {
        var versions: [String: String] = [:]
        for update in chosenUpdates {
            if let latestVersion = update.latestVersion {
                versions[update.package.name] = latestVersion
            }
        }
        guard !versions.isEmpty else {
            return
        }
        isWriting = true
        errorMessage = nil
        do {
            let specificationURL = template.url.appendingPathComponent("Bootstrapp.json")
            try SpecificationPackageVersionWriter().updateVersions(versions, inSpecificationAt: specificationURL)
            try templatesModel.reloadTemplates()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            isWriting = false
        }
    }
}

// MARK: - Row

private struct PackageUpdateRow: View {

    let update: PackageUpdate

    /// Known security advisories for the current version.
    let advisories: [PackageAdvisory]

    @Binding var isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: $isSelected)
                .labelsHidden()
                .disabled(!update.isUpdateAvailable)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(update.package.name)
                        .fontWeight(.medium)
                    if let worst = advisories.map(\.severity).max() {
                        Label("\(advisories.count) \(advisories.count == 1 ? "advisory" : "advisories")",
                              systemImage: "exclamationmark.shield.fill")
                            .font(.caption.bold())
                            .foregroundStyle(worst.color)
                            .help(advisories.helpText)
                    }
                }
                if case .unknown(let reason) = update.status {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer()

            versions
            badge
                .frame(width: 74, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .opacity(update.isUpdateAvailable ? 1 : 0.6)
        .help(update.package.url)
    }

    @ViewBuilder private var versions: some View {
        HStack(spacing: 6) {
            Text(update.package.version)
                .foregroundStyle(.secondary)
            if update.isUpdateAvailable, let latestVersion = update.latestVersion {
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(latestVersion)
                    .fontWeight(.semibold)
            }
        }
        .monospacedDigit()
    }

    @ViewBuilder private var badge: some View {
        switch update.status {
        case .upToDate:
            Text("Up to date")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .minorOrPatch:
            EmptyView()
        case .major:
            Text("Major")
                .font(.caption.bold())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.orange.opacity(0.2), in: Capsule())
                .foregroundStyle(.orange)
                .help("A major version update may contain breaking changes.")
        case .unknown:
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
    }
}
