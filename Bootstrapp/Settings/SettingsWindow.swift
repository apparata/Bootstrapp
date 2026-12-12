//
//  Copyright © 2023 Apparata AB. All rights reserved.
//

import SwiftUI

struct SettingsWindow: Scene {

    private enum Tabs: Hashable {
        case general
        case mcpServer
    }

    /// Settings is its own scene, so it needs the environment injected separately.
    let mcpServerManager: MCPServerManager

    var body: some Scene {
        Settings {
            tabs
                .environment(mcpServerManager)
        }
    }
    
    @ViewBuilder var tabs: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem {
                    Label("General", systemImage: "gear")
                }
                .tag(Tabs.general)
            MCPSettingsTab()
                .tabItem {
                    Label("MCP Server", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .tag(Tabs.mcpServer)
        }
        .frame(width: 480, height: 300)
    }
    
    /// Show settings programmatically
    static func show() {
        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
    }
}
