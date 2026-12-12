//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import MCPHost

/// The tools Bootstrapp offers over MCP: names, descriptions and argument schemas.
enum MCPToolCatalog {

    private static let template: Value = [
        "type": "string",
        "description": "Template id as listed by list_templates, e.g. \"macOS Sidebar App\". Case-insensitive; a unique prefix is enough."
    ]

    private static func schema(_ properties: [String: Value], required: [String] = []) -> Value {
        .object([
            "type": "object",
            "properties": .object(properties),
            "required": .array(required.map { .string($0) })
        ])
    }

    private static func tool(
        _ name: String,
        _ description: String,
        _ properties: [String: Value],
        required: [String] = [],
        readOnly: Bool = true,
        destructive: Bool = false
    ) -> Tool {
        Tool(
            name: name,
            description: description,
            inputSchema: schema(properties, required: required),
            annotations: .init(readOnlyHint: readOnly, destructiveHint: destructive)
        )
    }

    static let tools: [Tool] = [
        tool(
            "list_templates",
            "The templates in Bootstrapp's templates folder: id, category, type, description, and how many parameters and packages each has.",
            [:]
        ),
        tool(
            "get_template",
            "Everything needed to generate from one template: its parameters (id, type, default, options, validation regex, suggestions: known values such as development teams, each with an optional name, while any valid value is accepted; which bool parameter it depends on; default_source \"settings\" marks a default the user set in Bootstrapp's settings, which wins over the template's own), its Swift packages, and its documentation (Bootstrapp.md).",
            ["template": template],
            required: ["template"]
        ),
        tool(
            "generate_project",
            """
            Generate a project from a template. Parameters not given keep their defaults; string \
            parameters must match their validation regex (get_template lists them). Writes a new folder \
            named after the project into output_directory (it must not already exist there), or into \
            $TMPDIR/Results/<date>/ when output_directory is omitted, replacing an earlier result there. \
            Returns the path of the generated folder or .xcodeproj.
            """,
            [
                "template": template,
                "parameters": [
                    "type": "object",
                    "description": "Parameter values by parameter id, e.g. {\"APP_NAME\": \"MyApp\", \"INCLUDE_INSPECTOR\": false}. Option parameters take the option's text or its index.",
                    "additionalProperties": true
                ],
                "packages": [
                    "type": "array",
                    "description": "Swift packages to include instead of the template's own list. Omit to use the template's packages.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "name": ["type": "string"],
                            "url": ["type": "string"],
                            "version": ["type": "string"]
                        ],
                        "required": ["name", "url", "version"]
                    ]
                ],
                "output_directory": [
                    "type": "string",
                    "description": "Absolute path (or ~/...) of the folder to generate into. It is created if missing."
                ],
                "open_in": [
                    "type": "string",
                    "enum": ["none", "finder", "xcode"],
                    "description": "Open the result afterwards (default none). xcode opens the .xcodeproj of Xcode project templates."
                ]
            ],
            required: ["template"],
            readOnly: false
        ),
        tool(
            "validate_template",
            """
            Check a template for mistakes: tags that don't parse, unbalanced if/for, names that aren't \
            parameters or substitutions, include rules naming paths that don't exist, unused parameters, \
            files with tags that aren't rendered, and a trial render with the default values. Each issue \
            has a severity (error or warning), a file (Bootstrapp.json or a path relative to Content) and \
            usually a line. Use it after editing a template.
            """,
            ["template": template],
            required: ["template"]
        ),
        tool(
            "preview_template",
            """
            What generate_project would write with these parameter values, without writing anything. \
            Without file: every file in the template's Content, with its rendered output path, whether \
            an include rule leaves it out (excluded_by, the condition that is false), whether its content \
            is rendered, and any error rendering its name. With file: that file's content as it would be \
            written. Parameter values aren't checked against their validation regexes.
            """,
            [
                "template": template,
                "parameters": [
                    "type": "object",
                    "description": "Parameter values by parameter id, as for generate_project. Omitted ones keep their defaults.",
                    "additionalProperties": true
                ],
                "file": [
                    "type": "string",
                    "description": "A file's source path (relative to Content, with its tags) or its rendered output path, from the file list."
                ],
                "include_excluded": [
                    "type": "boolean",
                    "description": "List files that are left out too (default true)."
                ]
            ],
            required: ["template"]
        ),
        tool(
            "check_package_updates",
            """
            Look up the latest version of each Swift package in a template, from its git repository.             Status is up_to_date, minor_or_patch, major, or unknown. Also lists known security advisories             for the current version, from the GitHub Advisory Database.
            """,
            ["template": template],
            required: ["template"]
        ),
        tool(
            "check_template_health",
            """
            Check every template at once: validation errors and warnings, known security advisories for             the package versions they use (GitHub Advisory Database), and package updates. Templates             with no problems are left out unless include_healthy is true. Advisory results are reused             for 12 hours, since GitHub allows 60 lookups an hour.
            """,
            [
                "check_packages": [
                    "type": "boolean",
                    "description": "Look up package updates and advisories too (default true). False only validates."
                ],
                "include_healthy": [
                    "type": "boolean",
                    "description": "Also list templates without problems (default false)."
                ]
            ]
        ),
        tool(
            "check_template_builds",
            """
            Generate a project from each Swift Package and Xcode Project template and build it: swift \
            build for packages, xcodebuild for every platform an Xcode project supports. Text parameters \
            without a valid default get sample values. Reports each platform's result, the first errors \
            and the log path. A build takes 10 to 70 seconds per template and all of them several \
            minutes, so name templates to check fewer. Results are kept: pass run false to read the last \
            ones without building ("outdated" means the template changed since).
            """,
            [
                "templates": [
                    "type": "array",
                    "items": ["type": "string"],
                    "description": "Template ids to check. Omit to check every buildable template."
                ],
                "run": [
                    "type": "boolean",
                    "description": "Build now (default true). False returns the last results only."
                ]
            ]
        ),
        tool(
            "update_package_versions",
            """
            Write newer package versions into the template's own Bootstrapp.json (only the version values \
            change). By default updates every package with a minor or patch update; name packages to \
            update just those, including major updates. This changes the template on disk.
            """,
            [
                "template": template,
                "packages": [
                    "type": "array",
                    "items": ["type": "string"],
                    "description": "Package names to update to their latest version. Omit to update all minor and patch updates."
                ],
                "include_major": [
                    "type": "boolean",
                    "description": "When packages is omitted, also apply major updates (default false)."
                ]
            ],
            required: ["template"],
            readOnly: false,
            destructive: true
        ),
        tool(
            "show_template",
            "Select a template in Bootstrapp's window, so the user sees it.",
            ["template": template],
            required: ["template"],
            readOnly: false
        )
    ]
}
