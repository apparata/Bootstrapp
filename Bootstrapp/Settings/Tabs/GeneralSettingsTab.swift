//
//  Copyright © 2021 Apparata AB. All rights reserved.
//

import SwiftUI

struct GeneralSettingsTab: View {

    @AppStorage(TemplateHealthModel.automaticChecksKey) private var checksPackagesAutomatically = true

    var body: some View {
        VStack {
            Form {
                Toggle("Check template packages when Bootstrapp opens", isOn: $checksPackagesAutomatically)
                Text("Looks for newer package versions and known security advisories (GitHub Advisory Database). The results are shown in Template Health.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 420)
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct GeneralSettingsTab_Previews: PreviewProvider {
    static var previews: some View {
        GeneralSettingsTab()
    }
}
