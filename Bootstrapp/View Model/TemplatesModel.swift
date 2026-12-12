//
//  Copyright © 2019 Apparata AB. All rights reserved.
//

import Foundation
import BootstrappKit
import SwiftUI
import Observation

@MainActor
@Observable
class TemplatesModel {

    typealias TemplateType = BootstrappSpecification.ProjectType

    private static let bookmarkID = "template_root_folder"

    var templateSelection: TemplateModel?

    var hasTemplates: Bool {
        guard let bootstrappTemplates = bootstrappTemplates else {
            return false
        }
        return bootstrappTemplates.templates.count > 0
    }

    var templatesByCategory: [String: [TemplateModel]]

    /// Validation, package updates and security advisories for all templates.
    let health = TemplateHealthModel()

    /// Parameter defaults from Settings that apply to every template.
    let sharedDefaults = SharedDefaults()

    private var bootstrappTemplates: Templates?

    init() {
        bootstrappTemplates = nil
        templatesByCategory = [:]

        SandboxContainerMigration.migrateUserDefaultsIfNeeded()

        if let templates = Templates(bookmarkID: Self.bookmarkID) {
            bootstrappTemplates = templates
            templatesByCategory = Self.organizeTemplatesByCategory(from: templates, sharedDefaults: sharedDefaults.values)
            observeTemplateChanges()
            health.templatesDidLoad(allTemplates)
        }
        observeSharedDefaults()
    }

    /// Gives every form the new shared defaults when they change in Settings.
    private func observeSharedDefaults() {
        withObservationTracking {
            _ = sharedDefaults.values
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let values = self.sharedDefaults.values
                for model in self.templatesByCategory.values.joined() {
                    model.parameterStore.applySharedDefaults(values)
                }
                self.observeSharedDefaults()
            }
        }
    }

    /// Every loaded template.
    var allTemplates: [BootstrappTemplate] {
        templatesByCategory.values.joined().map(\.template)
    }

    /// Selects the template with the given id, if it is loaded.
    func selectTemplate(withID id: String) {
        templateSelection = templatesByCategory.values.joined().first { $0.id == id }
    }

    private func observeTemplateChanges() {
        withObservationTracking {
            _ = bootstrappTemplates?.loadCount
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, let templates = self.bootstrappTemplates else {
                    return
                }
                self.applyReloadedTemplates(templates)
                self.observeTemplateChanges()
            }
        }
    }

    /// Replaces the templates with freshly loaded ones, keeping the same
    /// template selected if it still exists, and the values entered in the forms.
    private func applyReloadedTemplates(_ templates: Templates) {
        let selectedID = templateSelection?.id
        let previousModels = Dictionary(templatesByCategory.values.joined().map { ($0.id, $0) },
                                        uniquingKeysWith: { first, _ in first })
        templatesByCategory = Self.organizeTemplatesByCategory(from: templates, sharedDefaults: sharedDefaults.values)
        for model in templatesByCategory.values.joined() {
            if let previous = previousModels[model.id] {
                model.parameterStore.adoptValues(from: previous.parameterStore)
            }
        }
        templateSelection = selectedID.flatMap { id in
            templatesByCategory.values.joined().first { $0.id == id }
        }
        health.templatesDidLoad(allTemplates)
    }

    /// Reloads the templates from disk, e.g. after the app changed a template.
    func reloadTemplates() throws {
        guard let templates = bootstrappTemplates else {
            return
        }
        try templates.reload()
        // The change is also picked up by observeTemplateChanges(), but apply
        // it right away so callers see the reloaded templates immediately.
        applyReloadedTemplates(templates)
    }

    func setTemplateRootFolder(at url: URL) {
        if let templates = Templates(url: url) {
            let categorizedTemplates = Self.organizeTemplatesByCategory(from: templates, sharedDefaults: sharedDefaults.values)
            withAnimation {
                bootstrappTemplates = templates
                templatesByCategory = categorizedTemplates
                templateSelection = nil
            }
            health.templatesDidUnload()
            health.templatesDidLoad(allTemplates)
            do {
                try url.persistAsBookmark(id: Self.bookmarkID)
            } catch {
                dump(url)
            }
            observeTemplateChanges()
        }
    }

    func unsetTemplateRootFolder() {
        URL.deleteBookmark(id: Self.bookmarkID)
        bootstrappTemplates = nil
        templatesByCategory = [:]
        templateSelection = nil
        health.templatesDidUnload()
    }

    func templates(by category: String) -> [TemplateModel] {
        templatesByCategory[category] ?? []
    }

    private static func organizeTemplatesByCategory(
        from templates: Templates,
        sharedDefaults: [String: String]
    ) -> [String: [TemplateModel]] {

        var templatesByCategory: [String: [TemplateModel]] = [:]

        for template in templates.sortedTemplates {
            templatesByCategory[template.specification.type.category, default: []].append(TemplateModel(template: template, sharedDefaults: sharedDefaults))
        }

        return templatesByCategory
    }
}
