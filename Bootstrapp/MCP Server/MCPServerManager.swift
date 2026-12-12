//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import Foundation
import Observation
import OSLog
import MCPHost

/// The embedded MCP server's settings, stored in user defaults.
@MainActor
@Observable
final class MCPSettings {

    static let defaultPort = 7631

    private static let enabledKey = "mcpServerEnabled"
    private static let portKey = "mcpServerPort"

    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    var port: Int {
        didSet { UserDefaults.standard.set(port, forKey: Self.portKey) }
    }

    init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        port = defaults.object(forKey: Self.portKey) as? Int ?? Self.defaultPort
    }
}

/// Owns the embedded MCP server's lifecycle, following ``MCPSettings`` so Settings never has to
/// restart it explicitly.
@MainActor
@Observable
final class MCPServerManager {

    enum Status: Equatable {
        case stopped
        case starting
        case running(port: Int)
        case failed(String)
    }

    private(set) var status: Status = .stopped

    /// The server's MCP endpoint while running.
    var url: URL? {
        if case .running(let port) = status { return URL(string: "http://127.0.0.1:\(port)/mcp") }
        return nil
    }

    let settings: MCPSettings

    @ObservationIgnored private let service: BootstrappMCPService
    @ObservationIgnored private var controller: MCPServerController?
    /// Bumped on every sync so a superseded start or stop is ignored when it completes.
    @ObservationIgnored private var generation = 0

    private static let log = Logger(subsystem: "se.apparata.Bootstrapp", category: "MCPServerManager")

    init(settings: MCPSettings, service: BootstrappMCPService) {
        self.settings = settings
        self.service = service
    }

    /// Starts observing settings and performs the first sync. Call once at launch.
    func applyAtLaunch() {
        observeSettings()
        Task { await syncWithSettings() }
    }

    private func observeSettings() {
        withObservationTracking {
            _ = settings.isEnabled
            _ = settings.port
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.syncWithSettings()
                self.observeSettings()
            }
        }
    }

    private func syncWithSettings() async {
        generation += 1
        let myGeneration = generation
        if let controller {
            self.controller = nil
            await controller.stop()
        }
        guard myGeneration == generation else { return }
        guard settings.isEnabled else {
            status = .stopped
            return
        }
        let port = settings.port
        guard (1024...65535).contains(port) else {
            status = .failed("Port must be between 1024 and 65535.")
            return
        }
        status = .starting
        let service = self.service
        let newController = MCPServerController(
            configuration: .init(port: port),
            serverFactory: { _, _ in await BootstrappMCPServerFactory.makeServer(service: service) }
        )
        do {
            try await newController.start()
            guard myGeneration == generation else {
                await newController.stop()
                return
            }
            controller = newController
            status = .running(port: port)
        } catch {
            guard myGeneration == generation else { return }
            Self.log.error("Failed to start MCP server on port \(port): \(error.localizedDescription)")
            status = .failed("Port \(port) is already in use, or could not be bound.")
        }
    }
}
