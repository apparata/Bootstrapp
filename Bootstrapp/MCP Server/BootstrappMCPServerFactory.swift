//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Foundation
import MCPHost

/// Builds an MCP `Server` wired to the ``BootstrappMCPService``; one per HTTP session.
enum BootstrappMCPServerFactory {

    static func makeServer(service: BootstrappMCPService) async -> Server {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let server = Server(
            name: "Bootstrapp",
            version: version,
            instructions: """
            Bootstrapp generates projects (Xcode projects, Swift packages and general boilerplate) from \
            templates in the user's templates folder. Call list_templates to see them, and get_template \
            for a template's parameters, packages and documentation before generating.

            generate_project fills in parameters (by id, e.g. APP_NAME) and writes the result to a new \
            folder; give output_directory to put it somewhere specific, otherwise it goes to a dated \
            folder under $TMPDIR/Results. String parameters must match the validation regex that \
            get_template shows.

            check_package_updates and update_package_versions keep a template's Swift package versions \
            current. update_package_versions edits the template's Bootstrapp.json and only applies minor \
            and patch updates unless told otherwise.
            """,
            capabilities: .init(tools: .init(listChanged: false))
        )

        await server.withMethodHandler(ListTools.self) { _ in
            .init(tools: MCPToolCatalog.tools)
        }

        await server.withMethodHandler(CallTool.self) { params in
            do {
                let text = try await service.call(params.name, params.arguments ?? [:])
                return .init(content: [.text(text: text, annotations: nil, _meta: nil)], isError: false)
            } catch let error as MCPToolError {
                return .init(content: [.text(text: error.message, annotations: nil, _meta: nil)], isError: true)
            } catch {
                return .init(content: [.text(text: "Failed: \(error.localizedDescription)", annotations: nil, _meta: nil)], isError: true)
            }
        }

        return server
    }
}
