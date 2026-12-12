//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import BootstrappKit

/// An overview of every template's health: validation issues, security
/// advisories for its packages, and package updates.
struct TemplateHealthView: View {

    @Environment(TemplatesModel.self) private var templatesModel
    @Environment(\.dismiss) private var dismiss

    @AppStorage("templateHealth.showHealthyTemplates") private var showsHealthyTemplates = false

    private var health: TemplateHealthModel { templatesModel.health }

    var body: some View {
        // Worst first, then by name.
        let reports = health.reports.sorted {
            $0.status != $1.status
                ? $0.status > $1.status
                : $0.template.id.localizedStandardCompare($1.template.id) == .orderedAscending
        }
        let needingAttention = reports.filter { $0.status != .healthy }
        let shown = showsHealthyTemplates ? reports : needingAttention

        VStack(alignment: .leading, spacing: 0) {
            header(templateCount: reports.count, needingAttention: needingAttention.count)
                .padding(.bottom, 12)

            if let problem = health.advisoryProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.bottom, 10)
            }

            Group {
                if shown.isEmpty {
                    allHealthy
                } else {
                    List {
                        ForEach(shown, id: \.template.id) { report in
                            TemplateHealthSection(report: report) {
                                templatesModel.selectTemplate(withID: report.template.id)
                                dismiss()
                            }
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: false))
                }
            }
            .frame(minWidth: 720, minHeight: 520)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))

            footer
                .padding(.top, 14)
        }
        .padding(EdgeInsets(top: 22, leading: 22, bottom: 16, trailing: 22))
        .frame(idealWidth: 760, idealHeight: 620)
    }

    // MARK: - Header and Footer

    private func header(templateCount: Int, needingAttention: Int) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Template Health")
                    .font(.headline)
                Group {
                    if health.isValidating {
                        Text("Checking \(templateCount) templates…")
                    } else if needingAttention == 0 {
                        Text("All \(templateCount) templates are fine.")
                    } else {
                        Text("\(needingAttention) of \(templateCount) templates need attention.")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Button {
                    health.checkPackages()
                } label: {
                    if health.isCheckingPackages {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Checking Packages…")
                        }
                    } else {
                        Label("Check Packages", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(health.isCheckingPackages)
                .help("Look for newer package versions and known security advisories. Advisory results are reused for 12 hours.")
                Text(lastCheckDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var lastCheckDescription: String {
        guard let date = health.lastPackageCheck else {
            return "Packages not checked yet"
        }
        return "Packages checked \(date.formatted(date: .omitted, time: .shortened))"
    }

    private var footer: some View {
        HStack {
            Toggle("Show templates without problems", isOn: $showsHealthyTemplates)
            Spacer()
            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private var allHealthy: some View {
        VStack(spacing: 10) {
            if health.isValidating {
                ProgressView()
            } else {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.green)
                Text("No problems found.")
                    .font(.title3)
                if health.lastPackageCheck == nil {
                    Text("Check Packages to look for updates and security advisories too.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Template Section

private struct TemplateHealthSection: View {

    let report: TemplateHealthModel.Report
    let showTemplate: () -> Void

    /// Templates with only package updates start collapsed: most templates have some.
    @State private var isExpanded: Bool

    init(report: TemplateHealthModel.Report, showTemplate: @escaping () -> Void) {
        self.report = report
        self.showTemplate = showTemplate
        _isExpanded = State(initialValue: report.status > .updatesAvailable)
    }

    var body: some View {
        // Not a DisclosureGroup: its label takes every click, so the Show
        // button in it could not be pressed.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 10)
                        TemplateHealthBadge(status: report.status)
                            .frame(width: 16)
                        Text(report.template.id)
                            .font(.system(size: 13, weight: .semibold))
                        Text(report.summary ?? "No problems")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(report.template.id): \(report.summary ?? "No problems")")
                .accessibilityHint(isExpanded ? "Collapse" : "Expand")

                Button("Show", action: showTemplate)
                    .controlSize(.small)
                    .help("Select \(report.template.id)")
            }
            .padding(.vertical, 4)

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.vulnerablePackages) { package in
                        ForEach(package.advisories) { advisory in
                            AdvisoryRow(package: package.package, advisory: advisory)
                        }
                    }
                    ForEach(report.issues ?? []) { issue in
                        TemplateIssueRow(issue: issue, template: report.template)
                    }
                    ForEach(report.updatablePackages) { package in
                        if let update = package.update {
                            UpdateRow(package: package.package, update: update)
                        }
                    }
                    ForEach(report.packages.filter { $0.advisoryFailure != nil }) { package in
                        Label("\(package.package.name): advisories could not be checked.",
                              systemImage: "questionmark.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .help(package.advisoryFailure ?? "")
                    }
                }
                .padding(.leading, 24)
                .padding(.vertical, 6)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct AdvisoryRow: View {

    let package: BootstrappPackage
    let advisory: PackageAdvisory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(advisory.severity.color)
                .font(.system(size: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(package.name) \(package.version): \(advisory.summary)")
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if let url = advisory.url {
                        Link(advisory.identifier, destination: url)
                    } else {
                        Text(advisory.identifier)
                    }
                    Text("·")
                    Text(advisory.severity.label)
                        .foregroundStyle(advisory.severity.color)
                    if let range = advisory.vulnerableVersionRange {
                        Text("· affects \(range)")
                    }
                    Text(advisory.firstPatchedVersion.map { "· fixed in \($0)" } ?? "· no fixed version named")
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct UpdateRow: View {

    let package: BootstrappPackage
    let update: PackageUpdate

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.circle.fill")
                .foregroundStyle(.blue)
                .font(.system(size: 11))
            Text("\(package.name) \(package.version) → \(update.latestVersion ?? "?")")
                .font(.system(size: 12))
                .monospacedDigit()
            if update.status == .major {
                Text("Major")
                    .font(.caption.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.orange.opacity(0.2), in: Capsule())
                    .foregroundStyle(.orange)
                    .help("A major version update may contain breaking changes.")
            }
        }
    }
}

// MARK: - Badge

/// The status icon shown next to a template in the sidebar and the overview.
struct TemplateHealthBadge: View {

    let status: TemplateHealthModel.Status

    var body: some View {
        switch status {
        case .healthy:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .updatesAvailable:
            Image(systemName: "arrow.up.circle.fill")
                .foregroundStyle(.blue)
        case .warnings:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        case .vulnerable:
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(.red)
        case .errors:
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
        }
    }
}

extension PackageAdvisory.Severity {

    var label: String {
        switch self {
        case .unknown: return "Unknown severity"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .critical: return "Critical"
        }
    }

    var color: Color {
        switch self {
        case .unknown, .low: return .secondary
        case .medium: return .orange
        case .high, .critical: return .red
        }
    }
}

extension Array where Element == PackageAdvisory {

    /// One line per advisory, for tooltips.
    var helpText: String {
        map { advisory in
            var line = "\(advisory.identifier) (\(advisory.severity.label)): \(advisory.summary)"
            if let fixed = advisory.firstPatchedVersion {
                line += " Fixed in \(fixed)."
            }
            return line
        }.joined(separator: "\n")
    }
}
