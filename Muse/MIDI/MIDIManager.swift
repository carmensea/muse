import CoreMIDI
import Foundation
import Observation

struct MIDISource: Identifiable, Hashable, Sendable {
    let id: MIDIUniqueID
    let name: String
}

/// Somewhere we can send MIDI to, e.g. the RD-2000 for playback.
struct MIDIDestination: Identifiable, Hashable, Sendable {
    let id: MIDIUniqueID
    let name: String
}

/// Owns the CoreMIDI client, discovers sources, and connects to every available one.
///
/// Threading model:
/// - CoreMIDI calls the *receive* block on its own high-priority thread. That block only
///   decodes words and yields into an `AsyncStream`; it never touches UI or main-actor state,
///   and never blocks.
/// - CoreMIDI calls the *notify* block (device added/removed) on a thread of its choosing; we
///   immediately hop to the main actor.
/// - Consumers read `inputs` on the main actor. Because each event carries CoreMIDI's own
///   timestamp, main-thread latency never affects recorded timing.
@MainActor
@Observable
final class MIDIManager {
    enum Status: Equatable {
        case starting
        case ready
        case failed(String)
    }

    private(set) var status: Status = .starting
    /// Sources currently connected, sorted by name.
    private(set) var sources: [MIDISource] = []
    /// Destinations currently online, sorted by name.
    private(set) var destinations: [MIDIDestination] = []

    /// Every incoming MIDI event plus disconnect notices, in arrival order. Single consumer.
    let inputs: AsyncStream<MIDIInput>

    @ObservationIgnored private let continuation: AsyncStream<MIDIInput>.Continuation
    @ObservationIgnored private var client = MIDIClientRef()
    @ObservationIgnored private var inputPort = MIDIPortRef()
    @ObservationIgnored private var outputPort = MIDIPortRef()
    @ObservationIgnored private var destinationEndpoints: [MIDIUniqueID: MIDIEndpointRef] = [:]
    @ObservationIgnored private var connectedEndpoints: [MIDIUniqueID: MIDIEndpointRef] = [:]
    /// Names are remembered after disconnect so log entries can still be labelled.
    @ObservationIgnored private var knownNames: [MIDIUniqueID: String] = [:]

    init() {
        debugLog("MIDIManager init")
        let (stream, continuation) = AsyncStream.makeStream(of: MIDIInput.self, bufferingPolicy: .unbounded)
        self.inputs = stream
        self.continuation = continuation
        start()
    }

    // MARK: - Public

    /// Re-scans CoreMIDI sources. Called automatically on setup changes; also safe to call
    /// manually (e.g. when the app returns to the foreground).
    func refreshSources() {
        guard status == .ready else { return }

        var available: [MIDIUniqueID: MIDIEndpointRef] = [:]
        for index in 0..<MIDIGetNumberOfSources() {
            let endpoint = MIDIGetSource(index)
            guard endpoint != 0 else { continue }
            // A device that is present but offline (e.g. some USB devices while waking) can't
            // deliver events; treat it as disconnected until it comes back.
            guard Self.integerProperty(endpoint, kMIDIPropertyOffline) != 1 else {
                debugLog("refreshSources: skipping offline source \(Self.displayName(of: endpoint))")
                continue
            }
            guard let id = Self.integerProperty(endpoint, kMIDIPropertyUniqueID) else { continue }
            available[id] = endpoint
            knownNames[id] = Self.displayName(of: endpoint)
        }

        let now = HostClock.now()
        for (id, endpoint) in connectedEndpoints where available[id] == nil {
            // The endpoint may already be gone; failure here is expected and harmless.
            MIDIPortDisconnectSource(inputPort, endpoint)
            connectedEndpoints[id] = nil
            continuation.yield(.sourceRemoved(sourceID: id, hostTime: now))
        }

        for (id, endpoint) in available where connectedEndpoints[id] == nil {
            // The unique ID travels with each packet as the "connection refCon", which is how
            // the receive block knows which source an event came from.
            let refCon = UnsafeMutableRawPointer(bitPattern: UInt(UInt32(bitPattern: id)))
            if MIDIPortConnectSource(inputPort, endpoint, refCon) == noErr {
                connectedEndpoints[id] = endpoint
            }
        }

        debugLog("refreshSources: \(MIDIGetNumberOfSources()) CoreMIDI sources, \(available.count) online, connected \(connectedEndpoints.count): \(connectedEndpoints.keys.map { knownNames[$0] ?? "?" })")
        sources = connectedEndpoints.keys
            .map { MIDISource(id: $0, name: knownNames[$0] ?? "MIDI Source") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        destinationEndpoints = [:]
        for index in 0..<MIDIGetNumberOfDestinations() {
            let endpoint = MIDIGetDestination(index)
            guard endpoint != 0, Self.integerProperty(endpoint, kMIDIPropertyOffline) != 1,
                  let id = Self.integerProperty(endpoint, kMIDIPropertyUniqueID) else { continue }
            destinationEndpoints[id] = endpoint
            knownNames[id] = Self.displayName(of: endpoint)
        }
        destinations = destinationEndpoints.keys
            .map { MIDIDestination(id: $0, name: knownNames[$0] ?? "MIDI Output") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func displayName(for sourceID: MIDIUniqueID) -> String {
        if sourceID == MIDISimulator.sourceID { return "Simulator" }
        if sourceID == MicrophonePitchInput.sourceID { return "Microphone" }
        return knownNames[sourceID] ?? "Unknown source"
    }

    /// Sends one MIDI 1.0 UMP word to a destination, scheduled at `hostTime` (CoreMIDI holds
    /// it until then). Silently drops it if the destination is gone.
    func send(_ word: UInt32, to destinationID: MIDIUniqueID, at hostTime: HostTime) {
        guard let endpoint = destinationEndpoints[destinationID] else { return }
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        var word = word
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, hostTime, 1, &word)
        MIDISendEventList(outputPort, endpoint, &list)
    }

    /// Feeds events into the same stream as real hardware. Used by `MIDISimulator`.
    nonisolated func inject(_ input: MIDIInput) {
        continuation.yield(input)
    }

    // MARK: - Setup

    private func start() {
        let notifyBlock = Self.makeNotifyBlock { [weak self] messageID in
            Task { @MainActor in self?.handleNotification(messageID) }
        }
        var result = MIDIClientCreateWithBlock("Muse" as CFString, &client, notifyBlock)
        guard result == noErr else {
            status = .failed("Couldn't create the MIDI client (OSStatus \(result)).")
            return
        }

        result = MIDIInputPortCreateWithProtocol(
            client,
            "Muse Input" as CFString,
            ._1_0,
            &inputPort,
            Self.makeReceiveBlock(continuation: continuation)
        )
        guard result == noErr else {
            status = .failed("Couldn't create the MIDI input port (OSStatus \(result)).")
            return
        }

        result = MIDIOutputPortCreate(client, "Muse Output" as CFString, &outputPort)
        guard result == noErr else {
            status = .failed("Couldn't create the MIDI output port (OSStatus \(result)).")
            return
        }

        status = .ready
        debugLog("CoreMIDI client and port created")
        refreshSources()
    }

    private func handleNotification(_ messageID: MIDINotificationMessageID) {
        debugLog("CoreMIDI notification \(messageID.rawValue)")
        switch messageID {
        case .msgSetupChanged, .msgObjectAdded, .msgObjectRemoved, .msgPropertyChanged:
            refreshSources()
        default:
            break
        }
    }

    // MARK: - CoreMIDI callbacks
    //
    // These are `nonisolated static` on purpose. A closure written inside a @MainActor method
    // is itself main-actor isolated, and Swift 6 traps at runtime if CoreMIDI then calls it
    // from its own thread. Building the closures here keeps them free of actor isolation.

    nonisolated private static func makeNotifyBlock(
        _ handler: @escaping @Sendable (MIDINotificationMessageID) -> Void
    ) -> MIDINotifyBlock {
        { notification in
            handler(notification.pointee.messageID)
        }
    }

    nonisolated private static func makeReceiveBlock(
        continuation: AsyncStream<MIDIInput>.Continuation
    ) -> MIDIReceiveBlock {
        { eventList, refCon in
            let sourceID = MIDIUniqueID(bitPattern: UInt32(truncatingIfNeeded: UInt(bitPattern: refCon)))
            let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words)!

            for packet in eventList.unsafeSequence() {
                // A timestamp of 0 means "now" in CoreMIDI.
                let timestamp = packet.pointee.timeStamp
                let hostTime = timestamp == 0 ? HostClock.now() : timestamp

                // `words` is a fixed 64-element C array imported as a tuple; read it in place
                // rather than copying the tuple.
                let count = min(Int(packet.pointee.wordCount), 64)
                let base = (UnsafeRawPointer(packet) + wordsOffset).assumingMemoryBound(to: UInt32.self)
                let words = UnsafeBufferPointer(start: base, count: count)

                for event in UMPParser.parse(words, hostTime: hostTime, sourceID: sourceID) {
                    continuation.yield(.event(event))
                }
            }
        }
    }

    // MARK: - Property helpers

    nonisolated private static func integerProperty(_ object: MIDIObjectRef, _ property: CFString) -> Int32? {
        var value: Int32 = 0
        return MIDIObjectGetIntegerProperty(object, property, &value) == noErr ? value : nil
    }

    nonisolated private static func stringProperty(_ object: MIDIObjectRef, _ property: CFString) -> String? {
        var value: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(object, property, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    nonisolated private static func displayName(of endpoint: MIDIEndpointRef) -> String {
        stringProperty(endpoint, kMIDIPropertyDisplayName)
            ?? stringProperty(endpoint, kMIDIPropertyName)
            ?? "MIDI Source"
    }
}
