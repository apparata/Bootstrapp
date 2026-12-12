# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Bootstrapp is a macOS SwiftUI app that generates boilerplate code from templates. It supports three template types: General, Swift Package, and Xcode Project. Templates are defined by a `Bootstrapp.json` spec file and processed through a custom substitution engine with conditionals and loops.

## Build

Open `Bootstrapp.xcodeproj` in Xcode and build/run. No Makefile or build scripts exist — Xcode is the sole build system. There are no test targets.

## Dependencies (SPM, managed via Xcode)

- **BootstrappKit** (1.9.0) — Core template engine (`Bootstrapp.instantiateTemplate()`)
- **Splash** (0.16.0) — Swift syntax highlighting
- **SwiftUIToolbox** (1.4.0) — SwiftUI utilities
- **SystemKit** (1.6.0) — System-level operations (e.g. `FileEventStream`)
- **AttributionsUI** (1.1.0) — Open-source attribution display
- **Sparkle** (2.10.1+) — App updates
- **MCPHost** (local package, `Packages/MCPHost`) — Localhost MCP streamable-HTTP server on SwiftNIO; re-exports the MCP Swift SDK (`MCP`)

All from `github.com/apparata/` except Splash (`github.com/JohnSundell/Splash`).

## Architecture

MVVM pattern with clear Model / View Model / View separation:

- **Model layer**: `Templates` loads templates by finding `Bootstrapp.json` files recursively and monitors the folder via `FileEventStream`. `Bootstrapper` orchestrates template instantiation by calling into BootstrappKit.
- **View Model layer**: `TemplatesModel` manages the collection and persists the template root folder as a URL bookmark. `TemplateModel` wraps a single template with its `ParameterStore` and `PackageStore`.
- **View layer**: `MainView` → `MainSplitView` with sidebar (template list) and content (`TemplateView` showing parameters form, package form, preview images, and Markin documentation).

## Key Conventions

- The app is **not** sandboxed (it was until 1.7.0). The template root folder is stored as a plain URL bookmark (`URL+Bookmark.swift`); `SandboxContainerMigration` copies user defaults from the old sandbox container once on first launch.
- **Package updates:** the "Check for Updates…" button in a template's Packages section opens `PackageUpdatesSheet`, which uses BootstrappKit's `PackageVersionChecker` to find the latest version tags and `SpecificationPackageVersionWriter` to write chosen versions into the template's `Bootstrapp.json`, then calls `TemplatesModel.reloadTemplates()` (the file event stream ignores the app's own changes).
- **MCP server:** the app embeds an MCP server at `http://127.0.0.1:7631/mcp` (on by default; toggle and port in the Settings "MCP Server" tab, stored as `mcpServerEnabled`/`mcpServerPort`). `MCP Server/` holds `MCPServerManager` (lifecycle + `MCPSettings`), `BootstrappMCPServerFactory` (one SDK `Server` per session), `MCPToolCatalog` (tool schemas) and `BootstrappMCPService` (`@MainActor`, works on the shared `TemplatesModel`). Tools: `list_templates`, `get_template`, `generate_project`, `check_package_updates`, `update_package_versions`, `show_template`, `validate_template`, `preview_template`, `check_template_health`, `check_template_builds`. `generate_project` validates parameters the same way as the form in `TemplateView`.
- **Validation and output preview** (BootstrappKit 1.6.0+): `TemplateIssuesView` shows `BootstrappTemplateValidator` issues under a template's description; `OutputPreviewInspector` (toolbar button, `showOutputPreview`) lists what Generate would write with the form's values via `Bootstrapp.preview()`, and renders the selected file. Both rerun when the template is reloaded, and `TemplatesModel` carries form values over to reloaded templates (`ParameterStore.adoptValues`).
- **Template health** (`Template Health/`, BootstrappKit 1.7.0+): `TemplateHealthModel` (owned by `TemplatesModel` as `health`, told about every load) validates all templates on load and checks every distinct package version (url@version) for newer versions (`PackageVersionChecker`) and security advisories (`PackageAdvisoryChecker`, GitHub Advisory Database, 60 unauthenticated lookups an hour, so results are cached in user defaults for 12 hours). Packages are checked at launch unless turned off in General settings. `TemplateHealthView` is the overview sheet (toolbar stethoscope, Templates ▸ Template Health… ⇧⌘H); the sidebar shows a badge for warnings and worse; `TemplatePackagesForm` and `PackageUpdatesSheet` show advisories. MCP tool `check_template_health`; `check_package_updates` also lists advisories. **Check Builds** (BootstrappKit 1.8.0+): `TemplateBuildCheckModel` (owned by `TemplateHealthModel` as `builds`) generates a project from each Swift Package and Xcode Project template with BootstrappKit's `TemplateBuildChecker` and builds it for every supported platform, one template at a time, only when asked (overview's Check Builds button, MCP `check_template_builds`). Results are kept in user defaults (`templateHealth.buildChecks`) with a fingerprint of the template's files; a changed template's result is shown as outdated and doesn't count. A current failed build makes the template's status an error. Projects and logs go to `~/Library/Caches/<bundle id>/Build Checks/<template>/`.
- **Shared defaults** (`Shared Defaults/SharedDefaults.swift`, Settings "Defaults" tab `DefaultsSettingsTab`): string parameter defaults by parameter id (user defaults `sharedParameterDefaults`, `[String: String]`) that win over each template's own default; empty means "use the template's". `TemplatesModel` owns `sharedDefaults`, passes the values to every `ParameterStore` (so Reset returns to them) and, when they change, calls `applySharedDefaults`, which updates only fields still holding the old default. The form marks such fields with a gear. MCP `get_template` reports the effective default (`default_source: "settings"`), and `generate_project`/`preview_template` use it.
- **Parameter suggestions** (BootstrappKit 1.9.0+): a string parameter's `suggestions` (e.g. development teams with their names) appear as a `SuggestionMenu` beside its field in `TemplateParametersForm` and in the Defaults settings tab (merged across templates by `StringParameterUsage`); the field still takes any value, and the matching suggestion's name is shown next to it. MCP `get_template` lists them.
- `Templates` bumps `loadCount` on every load and `TemplatesModel` observes that, not `templates`: `BootstrappTemplate` equality is by id, so a reloaded set compares equal and Observation would skip it.
- `TemplateModel` equality includes the loaded instance (not just the template id), so reloaded templates are seen as changed by Observation and SwiftUI.
- Templates are dragged onto the main window to set the root folder.
- `SettingPresets/` contains XcodeGen build setting YAML files bundled with the app for Xcode Project template generation.
- Xcode Project templates use either XcodeGen (default) or, with `"projectFormat": "JSON"` in `Bootstrapp.json`, ship an Xcode 27.2 JSON-format `.xcodeproj` (`project.xcproj`) as content. BootstrappKit handles both; the app needs no format-specific code, since `instantiateTemplate()` returns the `.xcodeproj` path either way. JSON format support requires BootstrappKit 1.4.0+.
- Swift 5.0 target.
