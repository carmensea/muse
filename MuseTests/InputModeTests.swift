import Testing
@testable import Muse

struct InputModeTests {
    @Test func labelsAndIconsAreDistinct() {
        #expect(Set(InputMode.allCases.map(\.label)).count == InputMode.allCases.count)
        #expect(Set(InputMode.allCases.map(\.systemImage)).count == InputMode.allCases.count)
    }

    @Test func rawValueRoundTrips() {
        for mode in InputMode.allCases {
            #expect(InputMode(rawValue: mode.rawValue) == mode)
        }
    }
}
