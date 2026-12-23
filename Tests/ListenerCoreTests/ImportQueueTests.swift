import Foundation
import Testing

@testable import ListenerCore

struct ImportQueueTests {
    private let talk = ImportSource.link(URL(string: "https://example.com/watch?v=talk")!)
    private let memo = ImportSource.file(URL(fileURLWithPath: "/recordings/Board memo.m4a"))

    @Test func importsRunOneAtATimeOldestFirst() {
        var queue = ImportQueue()
        let first = queue.add(talk)
        let second = queue.add(memo)
        #expect(queue.rows.map(\.state) == [.waiting, .waiting])
        #expect(queue.rows.map(\.title) == ["example.com/watch?v=talk", "Board memo"])

        #expect(queue.startNext()?.id == first)
        #expect(queue.startNext() == nil)
        #expect(queue.running?.id == first)

        queue.remove(first)
        #expect(queue.startNext()?.id == second)
        queue.remove(second)
        #expect(queue.isEmpty)
        #expect(queue.startNext() == nil)
    }

    @Test func nothingStartsWhileImportsAreOnHold() {
        var queue = ImportQueue()
        let id = queue.add(memo)

        #expect(queue.startNext(onHold: true) == nil)
        #expect(queue.rows.map(\.state) == [.waiting])
        #expect(queue.startNext()?.id == id)
    }

    @Test func aRunningImportShowsItsTitleAndStage() {
        var queue = ImportQueue()
        let id = queue.add(talk)
        _ = queue.startNext()

        queue.apply(.title("A talk about tides"), to: id)
        queue.apply(.stage(.downloading(0.4)), to: id)
        #expect(queue.rows.map(\.title) == ["A talk about tides"])
        #expect(queue.rows.map(\.state) == [.running(.downloading(0.4))])

        queue.apply(.stage(.transcribing(0.9)), to: id)
        #expect(queue.rows.map(\.state) == [.running(.transcribing(0.9))])
    }

    @Test func aSavedImportLeavesTheRowsButHoldsItsPlace() {
        var queue = ImportQueue()
        let first = queue.add(talk)
        queue.add(memo)
        _ = queue.startNext()

        // Its transcript is saved, so the list of recordings shows it.
        queue.apply(.saved(URL(fileURLWithPath: "/recordings/2026-11-24 10.00.00")), to: first)
        queue.apply(.stage(.summarising), to: first)

        #expect(queue.rows.map(\.title) == ["Board memo"])
        #expect(queue.running?.isSaved == true)
        #expect(queue.startNext() == nil)
    }

    @Test func aFailedImportKeepsItsReasonAndLetsTheNextRun() {
        var queue = ImportQueue()
        let first = queue.add(talk)
        let second = queue.add(memo)
        _ = queue.startNext()

        queue.fail(first, reason: "Private video.")

        #expect(queue.rows.first?.state == .failed("Private video."))
        #expect(queue.startNext()?.id == second)
        // Progress still arriving from the failed import changes nothing.
        queue.apply(.stage(.transcribing(0.5)), to: first)
        #expect(queue.rows.first?.state == .failed("Private video."))
        queue.remove(first)
        #expect(queue.rows.map(\.id) == [second])
    }

    @Test func aHeldImportStartsAgainFromTheBeginning() {
        var queue = ImportQueue()
        let id = queue.add(talk)
        _ = queue.startNext()
        queue.apply(.stage(.transcribing(0.5)), to: id)

        queue.requeue(id)

        #expect(queue.rows.map(\.state) == [.waiting])
        #expect(queue.startNext(onHold: true) == nil)
        #expect(queue.startNext()?.id == id)
    }

    @Test func anImportHeldAfterItsTranscriptWasSavedDoesNotRunAgain() {
        var queue = ImportQueue()
        let id = queue.add(talk)
        _ = queue.startNext()
        queue.apply(.saved(URL(fileURLWithPath: "/recordings/talk")), to: id)

        queue.requeue(id)

        #expect(queue.isEmpty)
    }
}
