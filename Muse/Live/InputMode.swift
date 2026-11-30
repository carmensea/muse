/// Where notes on the live screen come from. Persisted via `@AppStorage("inputMode")`.
enum InputMode: String, CaseIterable, Identifiable, Sendable {
    case midi, touch, microphone

    var id: String { rawValue }

    var label: String {
        switch self {
        case .midi: "MIDI"
        case .touch: "On-screen Piano"
        case .microphone: "Microphone"
        }
    }

    var systemImage: String {
        switch self {
        case .midi: "cable.connector"
        case .touch: "pianokeys"
        case .microphone: "mic"
        }
    }
}
