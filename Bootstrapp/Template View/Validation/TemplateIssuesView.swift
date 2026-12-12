//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import AppKit
import BootstrappKit

/// The mistakes ``BootstrappTemplateValidator`` finds in a template, shown only when there are
/// any. The view is recreated when the template is reloaded, so it rechecks after every edit.
struct TemplateIssuesView: View {

    let template: BootstrappTemplate

    @State private var issues: [BootstrappTemplateIssue] = []
    @State private var isExpanded = false

    private var errorCount: Int { issues.filter { $0.severity == .error }.count }
    private var warningCount: Int { issues.count - errorCount }

    var body: some View {
        // A container that always exists: a .task on an empty Group never runs.
        VStack(alignment: .leading, spacing: 0) {
            if !issues.isEmpty {
                DisclosureGroup(isExpanded: $isExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(issues) { issue in
                            TemplateIssueRow(issue: issue, template: template)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    summary
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation { isExpanded.toggle() } }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill((errorCount > 0 ? Color.red : Color.yellow).opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder((errorCount > 0 ? Color.red : Color.yellow).opacity(0.35), lineWidth: 0.5)
                )
            }
        }
        .task(id: template.url) {
            let template = template
            let found = await Task.detached(priority: .utility) {
                BootstrappTemplateValidator(template: template).validate()
            }.value
            issues = found
            isExpanded = found.contains { $0.severity == .error }
        }
    }

    private var summary: some View {
        let parts = [
            errorCount > 0 ? "\(errorCount) \(errorCount == 1 ? "error" : "errors")" : nil,
            warningCount > 0 ? "\(warningCount) \(warningCount == 1 ? "warning" : "warnings")" : nil
        ].compactMap { $0 }
        return HStack(spacing: 6) {
            Image(systemName: errorCount > 0 ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(errorCount > 0 ? .red : .yellow)
            Text("This template has \(parts.joined(separator: " and ")).")
                .font(.system(size: 13, weight: .medium))
        }
    }
}

/// One issue, with a link that opens the file it is in.
struct TemplateIssueRow: View {

    let issue: BootstrappTemplateIssue
    let template: BootstrappTemplate

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(issue.severity == .error ? .red : .yellow)
                .font(.system(size: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.message)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    NSWorkspace.shared.open(fileURL)
                } label: {
                    Text(location)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .underline()
                }
                .buttonStyle(.plain)
                .help("Open \(issue.file)")
                .contextMenu {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                }
            }
        }
    }

    private var location: String {
        issue.line.map { "\(issue.file):\($0)" } ?? issue.file
    }

    private var fileURL: URL {
        if issue.file == BootstrappTemplateValidator.specificationFile {
            return template.url.appending(path: issue.file)
        }
        return template.contentPath.url.appending(path: issue.file)
    }
}
