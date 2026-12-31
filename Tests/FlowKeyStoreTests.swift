#if TESTING
import Foundation

enum FlowKeyStoreTests {
    static func run() throws {
        func expect(_ condition: Bool, line: UInt = #line) {
            precondition(condition, "FlowKeyStore test failed", line: line)
        }
        func rejects(_ body: () throws -> Void) {
            do {
                try body()
                preconditionFailure("Invalid input accepted")
            } catch {
                expect(!error.localizedDescription.contains("test-value"))
            }
        }

        let open = "openAI", deep = "deepSeek"
        try FlowKeyStore.remove(open)
        try FlowKeyStore.remove(deep)
        expect(try FlowKeyStore.read(open) == nil)
        try FlowKeyStore.save(" test-value-A\n", for: open)
        expect(try FlowKeyStore.read(open) == "test-value-A")
        expect(try FlowKeyStore.read(deep) == nil)
        try FlowKeyStore.save("test-value-B", for: deep)
        try FlowKeyStore.save("test-value-C", for: open)
        rejects { try FlowKeyStore.save("  \n", for: open) }
        rejects { try FlowKeyStore.save("test-value\r\ninjected", for: open) }
        rejects { try FlowKeyStore.save("test-value", for: "unknown") }
        rejects { _ = try FlowKeyStore.read("") }
        rejects { try FlowKeyStore.remove("unknown") }
        expect(try FlowKeyStore.read(open) == "test-value-C")
        try FlowKeyStore.remove(open)
        try FlowKeyStore.remove(open)
        expect(try FlowKeyStore.read(open) == nil)
        expect(try FlowKeyStore.read(deep) == "test-value-B")
        try FlowKeyStore.remove(deep)
        expect(try FlowKeyStore.read(deep) == nil)
    }
}
#endif
