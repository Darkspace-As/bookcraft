import Foundation
import Glibc
import BookCore

// Two independent processes, in a testing directory created by the shell driver.
// Only the fixture process exits abruptly; no PID lookup or external signal.
@main struct InterruptionCheck {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let store = ProjectStore(root: root.appendingPathComponent("projects"))
        let queue = AutomationQueue(root: root.appendingPathComponent("queue"), projects: store)
        let url = root.appendingPathComponent("original.txt")
        let copy = root.appendingPathComponent("committed.epub")
        let raw = Data("第一章\n原文\n末行".utf8)
        if CommandLine.arguments[1] == "interrupt" {
            try raw.write(to: url)
            let d = try store.importFile(url)
            let page = try store.visualChapterPage(d, chapter: 0)
            try store.storeVisualInput(d, page: page, block: 1, text: "尚未确认", session: UUID())
            let large = root.appendingPathComponent("large.txt")
            try Data(String(repeating: String(repeating: "山下的小路通往渡口。", count: 8) + "\n", count: 6000).utf8).write(to: large)
            let batch = try await queue.enqueue([.file(url, nil), .file(large, nil)])
            try await queue.resume(batch.id)
            _ = try await queue.runNext(batch.id)
            let outputs = try await queue.outputs(batch.id)
            precondition(outputs.count == 1)
            try FileManager.default.copyItem(at: outputs[0], to: copy)
            let running = Task { try await queue.runNext(batch.id) }
            for _ in 0..<5000 {
                let current = try await queue.read(batch.id)
                if current.jobs[1].status == .running {
                    // No defer, cancellation handler, or application cleanup can run.
                    _exit(86)
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            _ = try await running.value
            fatalError("Did not observe a running job")
        }
        precondition(CommandLine.arguments[1] == "recover")
        let report = try await queue.recover()
        let batches = try await queue.list()
        precondition(report.unavailable.isEmpty && batches.count == 1)
        let batch = batches[0]
        precondition(report.resumedAsPaused[batch.id] == 1 && batch.paused)
        precondition(batch.jobs.map(\.status) == [.completed, .queued])
        let repeated = try await queue.recover()
        precondition(repeated.resumedAsPaused.isEmpty)
        let projects = try store.list()
        precondition(projects.count == 1)
        let d = projects[0]
        let input = try store.visualInput(d.id)
        let page = try store.visualChapterPage(d, chapter: 0)
        let notApplied = try Data(contentsOf: store.export(d, format: .txt))
        precondition(input?.matches(page) == true && input?.text == "尚未确认" && raw == notApplied)
        try await queue.resume(batch.id)
        while try await queue.runNext(batch.id) {}
        let jobs = try await queue.read(batch.id).jobs
        let outputs = try await queue.outputs(batch.id)
        precondition(jobs.map(\.attempts) == [1,2] && outputs.count == 2)
        let first = try Data(contentsOf: outputs[0]), original = try Data(contentsOf: copy)
        let untouched = try Data(contentsOf: url)
        precondition(first == original && raw == untouched)
        print("PASS: abrupt worker exit, paused recovery, one retry, unchanged committed EPUB, isolated editor input and unchanged source.")
    }
}
