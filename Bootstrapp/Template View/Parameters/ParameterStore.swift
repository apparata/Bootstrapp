//
//  Copyright © 2023 Apparata AB. All rights reserved.
//

import SwiftUI
import BootstrappKit
import Observation

struct ParameterValue {
    var stringValue: String
    var boolValue: Bool
    var optionValue: Int
    init(stringValue: String = "", boolValue: Bool = false, optionValue: Int = 0) {
        self.stringValue = stringValue
        self.boolValue = boolValue
        self.optionValue = optionValue
    }
}

struct ParameterAndValue: Identifiable {
    var id: String { parameter.id }
    let parameter: BootstrappParameter
    var value: ParameterValue
}

@Observable
class ParameterStore {

    var parameters: [ParameterAndValue]

    private let originalParameters: [ParameterAndValue]

    init(specification: BootstrappSpecification) {
        var parameters: [ParameterAndValue] = []
        for parameter in specification.parameters {
            switch parameter.type {
            case .string:
                parameters.append(ParameterAndValue(parameter: parameter, value: ParameterValue(stringValue: parameter.defaultStringValue)))
            case .bool:
                parameters.append(ParameterAndValue(parameter: parameter, value: ParameterValue(boolValue: parameter.defaultBoolValue)))
            case .option:
                parameters.append(ParameterAndValue(parameter: parameter, value: ParameterValue(optionValue: parameter.defaultOptionValue)))
            }
        }
        self.parameters = parameters
        self.originalParameters = parameters
    }

    func reset() {
        parameters = originalParameters
    }

    /// The parameters with the form's values, as BootstrappKit takes them.
    var bootstrappParameters: [BootstrappParameter] {
        parameters.map { entry in
            switch entry.parameter.type {
            case .string: entry.parameter.withValue(value: entry.value.stringValue)
            case .bool: entry.parameter.withValue(value: entry.value.boolValue)
            case .option: entry.parameter.withValue(value: entry.value.optionValue)
            }
        }
    }

    /// Takes the values of another store's parameters that this store has too, with the same
    /// type, so the form keeps its values when its template is reloaded.
    func adoptValues(from other: ParameterStore) {
        for index in parameters.indices {
            let parameter = parameters[index].parameter
            guard let match = other.parameters.first(where: {
                $0.parameter.id == parameter.id && $0.parameter.type == parameter.type
            }) else { continue }
            if parameter.type == .option, !parameter.options.indices.contains(match.value.optionValue) {
                continue
            }
            parameters[index].value = match.value
        }
    }

    /// A value that changes whenever a parameter value does.
    var valuesKey: String {
        parameters.map { "\($0.id)=\($0.value.stringValue)|\($0.value.boolValue)|\($0.value.optionValue)" }
            .joined(separator: "\n")
    }
}
