import Testing
import TabModel

struct TabModelInfoTests {
    @Test func schemaVersionIsPositive() {
        #expect(TabModelInfo.schemaVersion >= 1)
    }
}
