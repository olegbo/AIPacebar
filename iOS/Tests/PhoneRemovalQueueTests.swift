import Foundation

@main
struct PhoneRemovalQueueTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = PhoneRemovalQueue(directory: directory)
        let widget = PhoneRemovalQueue(directory: directory)
        try app.enqueue("existing")
        precondition(!widget.canSend("existing", active: ["existing"]))
        precondition(widget.pending() == ["existing"])
        precondition(widget.canSend("existing", active: []))
        try app.enqueue("second")
        widget.finish("existing")
        precondition(widget.pending() == ["second"])
        precondition(app.contains("second"))
        precondition(!app.canSend("existing", active: []))
        DispatchQueue.concurrentPerform(iterations: 12) { index in
            let handle = PhoneRemovalQueue(directory: directory)
            try! handle.enqueue("parallel-\(index)")
        }
        precondition(Set(app.pending()) == Set(["second"] + (0..<12).map { "parallel-\($0)" }))
    }
}
