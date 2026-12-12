//
//  Copyright © 2023 Apparata AB. All rights reserved.
//

import Foundation
import BootstrappKit
import AppKit

enum OpenIn: Identifiable {
    case finder
    case Xcode
    
    var id: Self { self }
}

class Bootstrapper {
    
    func bootstrapp(
        template: BootstrappTemplate,
        parameterStore: ParameterStore,
        packageStore: PackageStore,
        openIn: OpenIn
    ) async throws {

        let bootstrapp = Bootstrapp(
            template: template,
            parameters: parameterStore.bootstrappParameters,
            packages: packageStore.bootstrappPackages)

        var outputPath = try bootstrapp.instantiateTemplate()
        if openIn == .finder, outputPath.url.pathExtension == "xcodeproj" {
            outputPath = outputPath.deletingLastComponent
        }

        let url = outputPath.url
        await MainActor.run {
            _ = NSWorkspace.shared.open(url)
        }
    }
}
