//
//  Copyright © 2019 Apparata AB. All rights reserved.
//

import SwiftUI
import BootstrappKit
import SwiftUIToolbox

struct MainSplitView: View {
    
    @StateObject private var searchFilter = SearchFilter<TemplateModel>()
    
    @Environment(TemplatesModel.self) private var templatesViewModel

    @Environment(MainWindowState.self) var windowState
        
    init() {
        //
    }
    
    var body: some View {
        @Bindable var templatesViewModel = templatesViewModel
        NavigationSplitView {

            List(selection: $templatesViewModel.templateSelection) {
                
                ForEach(templatesViewModel.templatesByCategory.keys.sorted(), id: \.self) { category in
                    Section(header: Text(category)) {
                        ForEach(searchFilter.apply(to: templatesViewModel.templates(by: category))) { template in
                            NavigationLink(value: template) {
                                Image(template.icon)
                                    .shadow(radius: 1, x: 0, y: 1)
                                Text(template.id)
                                    .font(Font.system(size: 12))
                                    .fixedSize()
                                    .offset(x: -3, y: 0)
                                Spacer(minLength: 4)
                                sidebarBadge(for: template)
                            }
                        }
                    }
                }
                
            }
            .listStyle(SidebarListStyle())
            .safeAreaBar(edge: .bottom, spacing: 0) {
                WindowAlwaysOnTopSidebarToggle()
            }
            .frame(minWidth: 180, idealWidth: 250)
            .layoutPriority(2)
            .searchable(text: $searchFilter.searchText, placement: .sidebar) /*{
                // Suggestions go here
                Text("Banarne")
                    .searchCompletion("Banarne")
            }*/
            .navigationTitle("Bootstrapp")
            
        } detail: {
            if let template = templatesViewModel.templateSelection {
                ZStack {
                    TemplateView(templateModel: template)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // TemplateModel equality only compares the template id, so a
                // reloaded template (e.g. after its packages were updated)
                // would otherwise keep showing the old view.
                .id(ObjectIdentifier(template.packageStore))
            } else {
                NoTemplatesView()
            }
        }
        .toolbar {
            // In the window's main toolbar: the sidebar's is too narrow and
            // puts it in an overflow menu.
            ToolbarItem(placement: .primaryAction) {
                Button {
                    templatesViewModel.health.isShowingOverview = true
                } label: {
                    Label("Template Health", systemImage: "stethoscope")
                }
                .help("Show problems, security advisories and package updates for all templates")
                .disabled(!templatesViewModel.hasTemplates)
            }
        }
        .sheet(isPresented: Binding(
            get: { templatesViewModel.health.isShowingOverview },
            set: { templatesViewModel.health.isShowingOverview = $0 })) {
            TemplateHealthView()
                .environment(templatesViewModel)
        }
    }

    /// Shows problems and security advisories. Package updates alone are only
    /// listed in the overview, since most templates have some.
    @ViewBuilder private func sidebarBadge(for template: TemplateModel) -> some View {
        let health = templatesViewModel.health
        if let status = health.status(ofTemplateWithID: template.id), status >= .warnings {
            TemplateHealthBadge(status: status)
                .font(.system(size: 11))
                .help(health.report(for: template.template).summary ?? "")
        }
    }
}
