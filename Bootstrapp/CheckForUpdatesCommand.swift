//
//  Copyright © 2024 Apparata AB. All rights reserved.
//

import SwiftUI
import SwiftUIToolbox
import Sparkle

struct AppInfoCommands: Commands {

    @Environment(\.openWindow) private var openWindow

    let updater: SPUUpdater

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button {
                openWindow(id: AboutWindow.windowID)
            } label: {
                Text("About \(Bundle.main.name)")
            }

            CheckForUpdatesButton(updater: updater)
        }
    }
}

/// Publishes the updater's `canCheckForUpdates`. SwiftUI doesn't observe
/// KVO properties, so reading `updater.canCheckForUpdates` directly in the
/// menu freezes the button in whatever state it had when the menu was built.
private final class CheckForUpdatesViewModel: ObservableObject {

    @Published var canCheckForUpdates = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)
    }
}

private struct CheckForUpdatesButton: View {

    @StateObject private var viewModel: CheckForUpdatesViewModel

    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _viewModel = StateObject(wrappedValue: CheckForUpdatesViewModel(updater: updater))
    }

    var body: some View {
        Button("Check for Updates…") {
            updater.checkForUpdates()
        }
        .disabled(!viewModel.canCheckForUpdates)
    }
}
