@testable import AppModel
import Foundation
import Testing

@MainActor struct AppMemoryTests {
    @Test func rememberAcrossRequests() throws {
        let suite = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let memory = AppMemory(defaults: store)
        memory.remember("Notes")
        #expect(memory.last == nil)
        memory.enabled = true
        memory.remember("Notes")
        let next = AppMemory(defaults: store)
        #expect(next.resolve("Open it again.", apps: ["Notes"]) == "Notes")
        #expect(next.resolve("Open it again and lock", apps: ["Notes"]) == nil)
        #expect(next.resolve("Open it again", apps: []) == nil)
        next.forget()
        #expect(memory.last == nil)
    }
}
