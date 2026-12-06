import SwiftUI

/// Credits for the bundled piano sounds, which their licenses ask us to show.
struct AcknowledgementsView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Credit: Identifiable {
        var id: String { licenseFile }
        let title: String
        let summary: String
        let licenseFile: String
    }

    private let credits = [
        Credit(title: "YDP Grand Piano",
               summary: "Piano sound: “YDP Grand Piano” by the FreePats project (roberto@zenvoid.org), built from the Zenph Studios Yamaha Disklavier Pro Piano Multisamples for OLPC, donated by Dr. Richard Boulanger (cSounds.com). Licensed under CC BY 3.0 (creativecommons.org/licenses/by/3.0).",
               licenseFile: "YDP-GrandPiano-LICENSE"),
        Credit(title: "GeneralUser GS",
               summary: "Backup piano sound: GeneralUser GS SoundFont by S. Christian Collins.",
               licenseFile: "GeneralUser-GS-LICENSE"),
    ]

    var body: some View {
        NavigationStack {
            List(credits) { credit in
                Section(credit.title) {
                    Text(credit.summary)
                    NavigationLink("Full License") {
                        ScrollView {
                            Text(licenseText(credit.licenseFile))
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        .navigationTitle(credit.title)
                    }
                }
            }
            .navigationTitle("Acknowledgements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func licenseText(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "License file \(name).txt is missing from the app."
        }
        return text
    }
}
