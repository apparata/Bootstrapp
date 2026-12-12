//
//  Copyright © 2026 Apparata AB. All rights reserved.
//

import SwiftUI
import BootstrappKit

/// A pop-up button beside a text field that fills in one of a parameter's known values.
/// Any other value can still be typed into the field.
struct SuggestionMenu: View {

    let suggestions: [ParameterSuggestion]

    @Binding var value: String

    var body: some View {
        Menu {
            ForEach(suggestions, id: \.value) { suggestion in
                Toggle(suggestion.label, isOn: Binding(
                    get: { value == suggestion.value },
                    set: { if $0 { value = suggestion.value } }))
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose a known value, or type another one")
    }
}

extension Array where Element == ParameterSuggestion {

    /// The name of the suggestion with this value, if it has one.
    func name(for value: String) -> String? {
        first { $0.value == value }?.name
    }

    /// The suggestions of several parameters together, each value once (the first name wins).
    static func merging(_ lists: [[ParameterSuggestion]]) -> [ParameterSuggestion] {
        var seen: Set<String> = []
        return lists.joined().filter { seen.insert($0.value).inserted }
    }
}
