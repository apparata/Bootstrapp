//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import BootstrappKit

/// Edits the shared parameter defaults: values, by parameter id, that every template with
/// that string parameter starts with.
struct DefaultsSettingsTab: View {

    @Environment(TemplatesModel.self) private var templatesModel

    private var sharedDefaults: SharedDefaults { templatesModel.sharedDefaults }

    var body: some View {
        let usage = StringParameterUsage(templates: templatesModel.allTemplates)
        Form {
            Section {
                ForEach(sharedDefaults.listedIDs, id: \.self) { id in
                    DefaultRow(id: id, usage: usage, sharedDefaults: sharedDefaults)
                }
            } header: {
                HStack {
                    Text("Parameter defaults")
                    Spacer()
                    addMenu(usage: usage)
                }
            } footer: {
                Text("A value here replaces the default of every template that has a string parameter with that id. Leave it empty to use each template's own default. Values you type in a template's form are kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private func addMenu(usage: StringParameterUsage) -> some View {
        let listed = Set(sharedDefaults.listedIDs)
        let candidates = usage.ids.filter { !listed.contains($0) }
        return Menu {
            ForEach(candidates, id: \.self) { id in
                Button("\(usage.name(of: id) ?? id) (\(id))") {
                    sharedDefaults.add(id)
                }
            }
        } label: {
            Label("Add Parameter", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(candidates.isEmpty)
        .help(candidates.isEmpty ? "Every string parameter of the loaded templates is listed" : "Add a default for another parameter")
    }
}

private struct DefaultRow: View {

    let id: String
    let usage: StringParameterUsage
    let sharedDefaults: SharedDefaults

    private var isSuggested: Bool {
        SharedDefaults.suggestions.contains { $0.id == id }
    }

    private var name: String {
        SharedDefaults.suggestions.first { $0.id == id }?.name ?? usage.name(of: id) ?? id
    }

    var body: some View {
        let value = Binding(
            get: { sharedDefaults.value(for: id) },
            set: { sharedDefaults.setValue($0, for: id) })
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                HStack(spacing: 6) {
                    TextField(name, text: value, prompt: Text(usage.defaultSummary(of: id)))
                        .labelsHidden()
                    let suggestions = usage.suggestions(for: id)
                    if !suggestions.isEmpty {
                        SuggestionMenu(suggestions: suggestions, value: value)
                    }
                    if !isSuggested {
                        Button {
                            sharedDefaults.remove(id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this default")
                    }
                }
            } label: {
                Text(name)
            }
            Text(details(for: value.wrappedValue))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let mismatch = usage.templatesRejecting(value.wrappedValue, for: id), !mismatch.isEmpty {
                Label("Doesn't match the format \(mismatch.count == 1 ? "of" : "in") \(mismatch.joined(separator: ", ")).",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func details(for value: String) -> String {
        let count = usage.templates(using: id).count
        let templates = count == 1 ? "1 template" : "\(count) templates"
        let details = "\(id) · used by \(templates)"
        guard let name = usage.suggestions(for: id).name(for: value) else { return details }
        return "\(name) · \(details)"
    }
}

/// Which loaded templates have which string parameters.
struct StringParameterUsage {

    private var parametersByID: [String: [(template: String, parameter: BootstrappParameter)]] = [:]

    init(templates: [BootstrappTemplate]) {
        for template in templates {
            for parameter in template.specification.parameters where parameter.type == .string {
                parametersByID[parameter.id, default: []].append((template.id, parameter))
            }
        }
    }

    /// Ids of the string parameters, most used first.
    var ids: [String] {
        parametersByID.keys.sorted {
            let lhs = parametersByID[$0]?.count ?? 0
            let rhs = parametersByID[$1]?.count ?? 0
            return lhs != rhs ? lhs > rhs : $0 < $1
        }
    }

    func name(of id: String) -> String? {
        parametersByID[id]?.first?.parameter.name
    }

    /// The known values the templates suggest for the parameter.
    func suggestions(for id: String) -> [ParameterSuggestion] {
        .merging((parametersByID[id] ?? []).map(\.parameter.suggestions))
    }

    func templates(using id: String) -> [String] {
        (parametersByID[id] ?? []).map(\.template)
    }

    /// The templates' own default, or a note that they differ.
    func defaultSummary(of id: String) -> String {
        let defaults = Set((parametersByID[id] ?? []).map(\.parameter.defaultStringValue))
        switch defaults.count {
        case 0: return "No loaded template has this parameter"
        case 1: return defaults.first!.isEmpty ? "Template default (empty)" : defaults.first!
        default: return "Each template's own default"
        }
    }

    /// The templates whose validation the value fails, or nil for an empty value.
    func templatesRejecting(_ value: String, for id: String) -> [String]? {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return (parametersByID[id] ?? [])
            .filter { !($0.parameter.validationRegex?.isMatch(value) ?? true) }
            .map(\.template)
    }
}
