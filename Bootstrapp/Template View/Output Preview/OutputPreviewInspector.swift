//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import BootstrappKit

/// What generating would write with the form's current values: the files, under their
/// rendered names, and the selected file's rendered content. Nothing is written. Updates as
/// the values change, and when the template is edited (the view is recreated on reload).
struct OutputPreviewInspector: View {

    let template: BootstrappTemplate
    let parameterStore: ParameterStore
    let packageStore: PackageStore

    @SceneStorage("outputPreview.selection") private var selection: String?
    @AppStorage("outputPreview.showExcluded") private var showExcluded = false

    @State private var preview: BootstrappPreview?
    @State private var previewError: String?
    @State private var content: LoadedContent?

    private struct LoadedContent {
        let sourcePath: String
        /// The content, or why it can't be rendered.
        let result: Result<BootstrappPreview.Content, ContentError>
    }

    private struct ContentError: Error {
        let message: String
    }

    /// Changes whenever anything the output depends on does.
    private var inputsKey: String {
        parameterStore.valuesKey + "\n" + packageStore.packages.map { "\($0.name) \($0.url) \($0.version)" }.joined(separator: "\n")
    }

    private var files: [BootstrappPreview.Entry] {
        (preview?.entries ?? []).filter { !$0.isDirectory && (showExcluded || $0.isIncluded) }
    }

    private var selectedEntry: BootstrappPreview.Entry? {
        preview?.entries.first { $0.sourcePath == selection }
    }

    var body: some View {
        VSplitView {
            fileList
                .frame(minHeight: 160, idealHeight: 280)
            contentView
                .frame(minHeight: 160, maxHeight: .infinity)
        }
        .task(id: inputsKey) {
            // Typing changes the values on every key press: wait for a pause.
            if preview != nil {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            let bootstrapp = makeBootstrapp()
            let result = await Task.detached(priority: .userInitiated) {
                Result { try bootstrapp.preview() }
            }.value
            switch result {
            case .success(let preview):
                self.preview = preview
                previewError = nil
            case .failure(let error):
                previewError = error.localizedDescription
            }
        }
        .task(id: "\(selection ?? "")\n\(inputsKey)") {
            guard let selection else {
                content = nil
                return
            }
            let bootstrapp = makeBootstrapp()
            let result = await Task.detached(priority: .userInitiated) { () -> Result<BootstrappPreview.Content, ContentError> in
                do {
                    return .success(try bootstrapp.previewContent(ofSourcePath: selection))
                } catch {
                    return .failure(ContentError(message: error.localizedDescription))
                }
            }.value
            content = LoadedContent(sourcePath: selection, result: result)
        }
    }

    private func makeBootstrapp() -> Bootstrapp {
        Bootstrapp(template: template,
                   parameters: parameterStore.bootstrappParameters,
                   packages: packageStore.bootstrappPackages)
    }

    // MARK: - File list

    private var fileList: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(preview.map { "\($0.outputDirectoryName)/" } ?? "Output")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let preview {
                        let included = preview.entries.filter { !$0.isDirectory && $0.isIncluded }.count
                        let excluded = preview.entries.filter { !$0.isDirectory && !$0.isIncluded }.count
                        Text("\(included) files\(excluded > 0 ? ", \(excluded) left out" : "")")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("Show Left Out", isOn: $showExcluded)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            if let previewError {
                ContentUnavailableView("No Preview", systemImage: "exclamationmark.triangle",
                                       description: Text(previewError))
            } else {
                List(files, selection: $selection) { entry in
                    FileRow(entry: entry)
                        .tag(entry.sourcePath)
                }
                .listStyle(.inset)
            }
        }
    }

    // MARK: - Content

    @ViewBuilder private var contentView: some View {
        if let entry = selectedEntry {
            VStack(spacing: 0) {
                contentHeader(entry)
                Divider()
                if let content, content.sourcePath == entry.sourcePath {
                    switch content.result {
                    case .success(.text(let text)):
                        textView(text, isSwift: entry.renderedPath.hasSuffix(".swift"))
                    case .success(.binary(let byteCount)):
                        ContentUnavailableView("Binary File", systemImage: "doc",
                                               description: Text("\(byteCount.formatted(.byteCount(style: .file))), copied as it is."))
                    case .failure(let error):
                        ContentUnavailableView("Can't Render", systemImage: "exclamationmark.triangle",
                                               description: Text(error.message))
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ContentUnavailableView("No File Selected", systemImage: "doc.text",
                                   description: Text("Select a file to see it as it would be generated."))
        }
    }

    private func contentHeader(_ entry: BootstrappPreview.Entry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.renderedPath)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .lineLimit(2)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                Text(entry.isParametrized ? "Rendered" : "Copied as it is")
                if let reason = entry.exclusionReason {
                    Text("Left out (\(reason))")
                        .foregroundStyle(.orange)
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder private func textView(_ text: String, isSwift: Bool) -> some View {
        // Highlighting is slow for big files.
        if isSwift, text.utf8.count < 60_000 {
            ScrollView {
                SwiftText(text, lightTheme: .sundellsColors(withFont: .init(size: 11)),
                          darkTheme: .midnight(withFont: .init(size: 11)))
                    .textSelection(.enabled)
                    .padding(8)
            }
        } else {
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(12)
            }
        }
    }
}

private struct FileRow: View {

    let entry: BootstrappPreview.Entry

    var body: some View {
        let name = (entry.renderedPath as NSString).lastPathComponent
        let folder = (entry.renderedPath as NSString).deletingLastPathComponent
        HStack(spacing: 6) {
            Image(systemName: entry.error != nil ? "exclamationmark.triangle.fill"
                  : entry.isParametrized ? "doc.text" : "doc")
                .foregroundStyle(entry.error != nil ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(.system(size: 12))
                    .strikethrough(!entry.isIncluded)
                if !folder.isEmpty {
                    Text(folder)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
        }
        .opacity(entry.isIncluded ? 1 : 0.5)
        .help(entry.error ?? entry.exclusionReason.map { "Left out: \($0)" } ?? entry.sourcePath)
    }
}
