import CoreMIDI
import Testing
@testable import Muse

/// End-to-end test through real CoreMIDI: a virtual source stands in for the keyboard.
@MainActor
struct CoreMIDIIntegrationTests {
    @Test func virtualSourceRoundTrip() async throws {
        let manager = MIDIManager()
        #expect(manager.status == .ready)

        var client = MIDIClientRef()
        #expect(MIDIClientCreateWithBlock("TestSender" as CFString, &client, nil) == noErr)
        var source = MIDIEndpointRef()
        let created = MIDISourceCreateWithProtocol(client, "Fake RD-2000" as CFString, ._1_0, &source)
        // iOS only allows virtual sources for apps with the "audio" background mode.
        if created == OSStatus(kMIDINotPermitted) { return }
        #expect(created == noErr)
        var uid: Int32 = 0
        MIDIObjectGetIntegerProperty(source, kMIDIPropertyUniqueID, &uid)

        for _ in 0..<100 where !manager.sources.contains(where: { $0.id == uid }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(manager.sources.contains { $0.id == uid && $0.name.contains("Fake RD-2000") })

        // Chord + vel-0 note on + sustain, all in one event list; plus an Active Sensing word.
        var list = MIDIEventList()
        let pkt = MIDIEventListInit(&list, ._1_0)
        var words: [UInt32] = [0x10FE_0000, 0x2090_3C64, 0x2090_4050, 0x20B0_407F, 0x2090_3C00]
        let stamp: MIDITimeStamp = mach_absolute_time()
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, pkt, stamp, words.count, &words)
        #expect(MIDIReceivedEventList(source, &list) == noErr)

        var iterator = manager.inputs.makeAsyncIterator()
        var received: [MIDIEvent] = []
        while received.count < 4, let input = await iterator.next() {
            if case .event(let e) = input { received.append(e) }
        }
        #expect(received.map(\.message) == [
            .noteOn(note: 60, velocity: 100), .noteOn(note: 64, velocity: 80),
            .controlChange(controller: 64, value: 127), .noteOff(note: 60, velocity: 0),
        ])
        #expect(received.allSatisfy { $0.sourceID == uid && $0.hostTime == stamp })

        MIDIEndpointDispose(source)
        let removal = await iterator.next()
        guard case .sourceRemoved(let removedID, _) = removal else { Issue.record("expected removal, got \(String(describing: removal))"); return }
        #expect(removedID == uid)
        #expect(!manager.sources.contains { $0.id == uid })
    }
}
