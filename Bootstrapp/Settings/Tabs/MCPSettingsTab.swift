//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import AppKit
import SwiftUI

/// Turns the embedded MCP server on or off and sets its localhost port, so an agent such as
/// Claude Code can list templates, generate projects and update template package versions.
struct MCPSettingsTab: View {

    @Environment(MCPServerManager.self) private var serverManager
    @State private var copied = false

    var body: some View {
        @Bindable var settings = serverManager.settings
        Form {
            Section {
                Toggle("Enable MCP server", isOn: $settings.isEnabled)
                LabeledContent("Port:") {
                    TextField("Port", value: $settings.port, format: .number.grouping(.never))
                        .labelsHidden()
                        .frame(width: 80)
                }
                .disabled(!settings.isEnabled)
            } footer: {
                Text("Listens on 127.0.0.1 only. Agents can list templates, generate projects from them, and update a template's package versions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                status
                if let url = serverManager.url {
                    let command = "claude mcp add --transport http bootstrapp \(url.absoluteString)"
                    HStack(spacing: 8) {
                        Text(command)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(command, forType: .string)
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copied = false
                            }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy the command that adds Bootstrapp to Claude Code")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var status: some View {
        switch serverManager.status {
        case .stopped:
            Label("Stopped", systemImage: "circle.fill").foregroundStyle(.secondary)
        case .starting:
            Label("Starting…", systemImage: "circle.fill").foregroundStyle(.yellow)
        case .running(let port):
            Label("Running at http://127.0.0.1:\(String(port))/mcp", systemImage: "circle.fill")
                .foregroundStyle(.green)
                .textSelection(.enabled)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }
}
