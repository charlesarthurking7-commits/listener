/// A piece of a word as the recognizer heard it, with when it was said in seconds from
/// the start of the recording. A piece that starts a word begins with a space.
public struct TimedToken: Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// What the recognizer made of a recording.
public struct RecordingTranscript: Sendable, Equatable {
    public var tokens: [TimedToken]
    /// The recording's length in seconds.
    public var duration: Double

    public init(tokens: [TimedToken], duration: Double) {
        self.tokens = tokens
        self.duration = duration
    }
}

/// Cuts a recording's words into turns, so it reads like a call's transcript: a new
/// turn at each real pause, and at a sentence end once a turn has run long enough to be
/// a paragraph. Nobody is told apart yet, so every turn is Them's.
public enum RecordingTurns {
    /// A pause this long starts a new turn wherever it falls.
    static let longPause = 1.5
    /// After a sentence, a shorter one does.
    static let sentencePause = 0.7
    /// A turn that has run this long ends with its sentence.
    static let paragraphSeconds = 20.0
    /// Speech with no sentence ends in it is cut here, between words.
    static let maxSeconds = 60.0

    public static func turns(from tokens: [TimedToken]) -> [Turn] {
        var turns: [Turn] = []
        var current: [Word] = []

        func close() {
            guard let first = current.first, let last = current.last else {
                return
            }
            let text = current.map(\.text).joined(separator: " ")
            turns.append(Turn(id: turns.count + 1, speaker: .them, text: text, start: first.start, end: last.end))
            current = []
        }

        for word in withoutSeamCopies(words(from: tokens)) {
            if let first = current.first, let last = current.last {
                let pause = word.start - last.end
                let length = last.end - first.start
                let afterSentence = last.endsSentence && (pause >= sentencePause || length >= paragraphSeconds)
                if pause >= longPause || afterSentence || length >= maxSeconds {
                    close()
                }
            }
            current.append(word)
        }
        close()
        return turns
    }

    /// The words as one text if any were heard twice where two stretches join, for a
    /// caller that has the recognizer's own text and is better off with that otherwise.
    public static func textWithoutSeamCopies(of tokens: [TimedToken]) -> String? {
        let words = words(from: tokens)
        let kept = withoutSeamCopies(words)
        return kept.count < words.count ? kept.map(\.text).joined(separator: " ") : nil
    }

    private struct Word {
        var text: String
        var start: Double
        var end: Double

        /// The word without its punctuation or capitals, for telling a copy of it.
        var letters: String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

        var endsSentence: Bool {
            guard let last = text.last(where: { !"\"'\u{201D}\u{2019})".contains($0) }) else {
                return false
            }
            return ".?!".contains(last)
        }
    }

    /// A long recording is recognised a stretch at a time, and a word where two
    /// stretches join can be heard in both. The two copies then overlap in time, which a
    /// word said twice never does, so the second is dropped and "very, very" is left alone.
    private static func withoutSeamCopies(_ words: [Word]) -> [Word] {
        var kept: [Word] = []
        for word in words {
            guard let last = kept.last, word.start < last.end - 0.01, !word.letters.isEmpty,
                word.letters == last.letters
            else {
                kept.append(word)
                continue
            }
            // The copy with the punctuation is the one that saw what came next.
            if word.text.count > last.text.count {
                kept[kept.count - 1].text = word.text
            }
            kept[kept.count - 1].end = max(last.end, word.end)
        }
        return kept
    }

    /// Joins the pieces of each word. A piece with no space in front carries on the word
    /// before it, as punctuation does; the space can also come as a piece of its own,
    /// as it does before "£".
    private static func words(from tokens: [TimedToken]) -> [Word] {
        var words: [Word] = []
        var startsWord = true
        for token in tokens {
            startsWord = startsWord || token.text.first?.isWhitespace == true
            let piece = token.text.trimmingPrefix(while: \.isWhitespace)
            guard !piece.isEmpty else {
                continue
            }
            if startsWord {
                words.append(Word(text: String(piece), start: token.start, end: token.end))
            } else {
                words[words.count - 1].text += piece
                // A full stop is often only heard when the next sentence starts, so its
                // time says nothing about when the word ended.
                if piece.contains(where: { $0.isLetter || $0.isNumber }) {
                    words[words.count - 1].end = max(words[words.count - 1].end, token.end)
                }
            }
            startsWord = false
        }
        return words
    }
}
