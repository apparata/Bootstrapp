//
//  Copyright © 2023 Apparata AB. All rights reserved.
//

import SwiftUI

struct SettingsWindow: Scene {

    private enum Tabs: Hashable {
        case general
        case defaults
        case mcpServer
    }

    /// Settings is its own scene, so it needs the environment injected separately.
    let mcpServerManager: MCPServerManager
    let templatesModel: TemplatesModel

    var body: some Scene {
        Settings {
            tabs
                .environment(mcpServerManager)
                .environment(templatesModel)
        }
    }
    
    @ViewBuilder var tabs: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem {
                    Label("General", systemImage: "gear")
                }
                .tag(Tabs.general)
            DefaultsSettingsTab()
                .tabItem {
                    Label("Defaults", systemImage: "text.badge.checkmark")
                }
                .tag(Tabs.defaults)
            MCPSettingsTab()
                .tabItem {
                    Label("MCP Server", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .tag(Tabs.mcpServer)
        }
        .frame(width: 520, height: 420)
    }
    
    /// Show settings programmatically
    static func show() {
        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
    }
}
