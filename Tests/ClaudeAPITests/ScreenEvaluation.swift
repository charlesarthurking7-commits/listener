import ClaudeAPI
import Foundation
import Synchronization
import Testing

@testable import ListenerCore

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let environment = ProcessInfo.processInfo.environment

/// Asks Claude about the screens in Fixtures/screens through a real session, and checks
/// what comes back: Python is run, not read. It spends money, so it is left out unless
/// asked for. See Fixtures/README.md.
@Suite(.serialized, .enabled(if: environment["SCREEN_EVALUATION"] != nil && environment["ANTHROPIC_API_KEY"] != nil))
struct ScreenEvaluation {
    @Test func aCodingTaskIsPlannedThenSolved() async throws {
        let answers = try await ask(.plan, about: "code", answers: 2)
        let plan = try #require(answers.first?.text)
        #expect(!plan.contains("```"))
        #expect(!Self.saysCutOff(plan))
        try python(
            answers.last,
            check: """
                example = [("BRNT", 100, 160), ("KELO", 50, 80), ("BRNT", 165, 200), ("KELO", 84, 90),
                           ("BRNT", 150, 170), ("KELO", 400, 430)]
                same([tuple(row) for row in merge_halts(example, 5)], [("BRNT", 100, 1), ("KELO", 66, 2)])
                # Gaps of exactly the limit and one more, a halt inside another, an empty one, and a tie.
                edges = [("ZETA", 26, 30), ("ZETA", 0, 10), ("ZETA", 15, 20), ("ALFA", 0, 19), ("ALFA", 5, 10),
                         ("ALFA", 7, 7), ("NONE", 9, 9)]
                same([tuple(row) for row in merge_halts(edges, 5)], [("ALFA", 19, 1), ("ZETA", 19, 2)])
                """)
    }

    @Test func aBugInTheCodeOnTheScreenIsFound() async throws {
        let answer = try #require(try await ask(.question, about: "code-with-bug", answers: 1).first?.text)
        // Line 18 has >= where the task says "max_gap_s seconds or less".
        #expect(answer.contains("> max_gap_s"))
    }

    @Test func aSpreadsheetTaskIsSolvedWithFormulas() async throws {
        let solution = try #require(try await ask(.plan, about: "spreadsheet", answers: 2).last?.text)
        #expect(solution.contains("J6") && solution.contains("J7"))
        let formulas = AnswerMarkup(solution).code
        #expect(formulas.contains("E2:E13") && formulas.contains("G2:G13"))
        #expect(formulas.contains("\"EMEA\"") && formulas.contains("\"Filled\""))
        // Copy puts the code on the clipboard, so it has to go into a cell as it is.
        #expect(formulas.hasPrefix("=") && !formulas.contains("J6:"))
    }

    @Test func aTaskOverTwoPagesFollowsTheRulesOnTheFirst() async throws {
        let answers = try await ask(.plan, about: "dropouts", keeping: ["readme"], answers: 2)
        try python(
            answers.last,
            check: """
                rows = [("09:00:05", "VELA", "DN"), ("09:00:40", "VELA", "UP"), ("09:14:10", "CORV", "DN"),
                        ("09:14:55", "CORV", "TST"), ("09:16:20", "CORV", "DN"), ("09:19:10", "CORV", "UP"),
                        ("11:02:00", "VELA", "DN"), ("11:03:30", "VELA", "UP"), ("15:48:12", "LYNX", "UP"),
                        ("16:21:00", "CORV", "DN")]
                found = {symbol: tuple(row) for symbol, row in dropouts(rows).items()}
                same(found, {"CORV": (2, 540), "VELA": (1, 90)})
                """)
    }

    @Test func aTaskCutOffByTheWindowSaysSo() async throws {
        let plan = try #require(try await ask(.plan, about: "readme-cut-off", answers: 1).first?.text)
        #expect(Self.saysCutOff(plan))
    }

    private static func saysCutOff(_ plan: String) -> Bool {
        plan.contains(/cut off|cuts off|out of view|scroll|rest of the (rules|task|page|list|README)/.ignoresCase())
    }

    /// Keeps `pages`, asks with `screen` on the display, and waits for `count` answers: a
    /// plan's solution follows on its own.
    private func ask(_ ask: ScreenAsk, about screen: String, keeping pages: [String] = [], answers count: Int)
        async throws -> [AnswerRecord]
    {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var settings = Settings()
        settings.storage.directory = directory.path
        let session = CallSession(
            settings: settings,
            components: SessionComponents(
                sources: [:], speech: ScriptedSpeechToText(script: ConversationScript(title: "", lines: [])),
                languageModel: ClaudeClient(
                    apiKey: environment["ANTHROPIC_API_KEY"] ?? "", transport: URLSessionTransport()),
                screen: try FixtureCamera(screens: pages + [screen])))
        try await session.start()
        for _ in pages {
            await session.keepPage()
        }
        await session.requestScreenAnswer(ask)

        var ended = 0
        for await event in session.events where ended < count {
            switch event {
            case .answerFinished, .answerFailed: ended += 1
            default: continue
            }
            if ended == count {
                break
            }
        }
        let answers = await session.answers
        await session.stop()
        for answer in answers {
            let latency = answer.latency
            print(
                """

                == \(screen), \(answer.screenAsk?.hotkeyAction.title ?? ""): \
                first word \(DisplayFormat.latency(milliseconds: latency.hotkeyToFirstToken)), \
                done \(DisplayFormat.latency(milliseconds: latency.hotkeyToDone)), \
                \(DisplayFormat.preciseCost(answer.cost))
                \(answer.error ?? answer.text)
                """)
            #expect(answer.error == nil)
        }
        return answers
    }

    /// Runs the code in `solution` with `check` after it.
    private func python(_ solution: AnswerRecord?, check: String) throws {
        let code = AnswerMarkup(try #require(solution).text).code
        let script = """
            \(code)

            def same(got, wanted):
                assert got == wanted, f"got {got}, wanted {wanted}"

            \(check)
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", "-c", script]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(output)")
    }
}

/// Shows one of Fixtures/screens after another.
private final class FixtureCamera: ScreenCamera {
    private let pictures: Mutex<[PromptImage]>

    init(screens: [String]) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Fixtures/screens")
        pictures = Mutex(
            try screens.map {
                PromptImage(
                    data: try Data(contentsOf: folder.appendingPathComponent("\($0).jpg")), mediaType: "image/jpeg")
            })
    }

    func picture() async throws -> PromptImage {
        pictures.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
    }
}

/// The app's own transport is Mac only. This one streams on Linux too, where URLSession
/// has no `bytes(for:)`.
private struct URLSessionTransport: HTTPStreamingTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPStreamingResponse {
        var urlRequest = URLRequest(url: request.url, timeoutInterval: 120)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.allHTTPHeaderFields = request.headers
        let reader = Reader()
        let session = URLSession(configuration: .ephemeral, delegate: reader, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: urlRequest)
        reader.continuation.onTermination = { _ in task.cancel() }
        task.resume()

        var responses = reader.responses.makeAsyncIterator()
        guard let response = try await responses.next() else {
            throw CancellationError()
        }
        let headers = response.allHeaderFields.map { ("\($0)".lowercased(), "\($1)") }
        return HTTPStreamingResponse(
            statusCode: response.statusCode, headers: Dictionary(headers) { $1 }, lines: reader.lines)
    }

    private final class Reader: NSObject, URLSessionDataDelegate, Sendable {
        let responses: AsyncThrowingStream<HTTPURLResponse, any Error>
        let lines: AsyncThrowingStream<String, any Error>
        let continuation: AsyncThrowingStream<String, any Error>.Continuation
        private let responded: AsyncThrowingStream<HTTPURLResponse, any Error>.Continuation
        private let unfinished = Mutex(Data())

        override init() {
            (responses, responded) = AsyncThrowingStream.makeStream()
            (lines, continuation) = AsyncThrowingStream.makeStream()
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            if let response = response as? HTTPURLResponse {
                responded.yield(response)
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            unfinished.withLock { unfinished in
                unfinished.append(data)
                while let end = unfinished.firstIndex(of: UInt8(ascii: "\n")) {
                    continuation.yield(String(decoding: unfinished[..<end], as: UTF8.self))
                    unfinished = Data(unfinished[(end + 1)...])
                }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let rest = unfinished.withLock { String(decoding: $0, as: UTF8.self) }
            if !rest.isEmpty {
                continuation.yield(rest)
            }
            responded.finish(throwing: error)
            continuation.finish(throwing: error)
        }
    }
}
