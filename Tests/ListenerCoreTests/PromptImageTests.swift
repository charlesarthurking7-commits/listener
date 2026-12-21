import Testing

@testable import ListenerCore

struct PromptImageTests {
    private func fitted(_ width: Int, _ height: Int) -> [Int] {
        let size = PromptImage.fitted(width: width, height: height)
        return [size.width, size.height]
    }

    @Test func aPictureIsCountedInPatchesOfTwentyEightPixels() {
        #expect(PromptImage.tokens(width: 200, height: 200) == 64)
        #expect(PromptImage.tokens(width: 1000, height: 1000) == 1296)
        #expect(PromptImage.tokens(width: 2576, height: 1449) == PromptImage.mostTokens)
    }

    @Test func aScreenIsScaledToTheMostTheAPIReads() {
        // The API's own example, and a 5K display of the same shape.
        #expect(fitted(3840, 2160) == [2576, 1449])
        #expect(fitted(5120, 2880) == [2576, 1449])
        // A MacBook's display is taller, so the count of patches is what limits it.
        #expect(fitted(3456, 2234) == [2383, 1540])
        #expect(fitted(2234, 3456) == [1540, 2383])
        // A screen that is small enough is sent as it is.
        #expect(fitted(1920, 1080) == [1920, 1080])
    }

    @Test func whatIsSentIsNeverScaledAgainAndNoSmallerThanItNeedsToBe() {
        for (width, height) in [(3456, 2234), (3024, 1964), (2560, 1664), (5120, 2880), (3440, 1440), (2880, 2880)] {
            let size = PromptImage.fitted(width: width, height: height)
            #expect(max(size.width, size.height) <= PromptImage.longestSide)
            #expect(PromptImage.tokens(width: size.width, height: size.height) <= PromptImage.mostTokens)
            // One pixel more on the long side, were there room for it, would be too much.
            let longest = max(width, height)
            let next = max(size.width, size.height) + 1
            let larger = (width: width * next / longest, height: height * next / longest)
            #expect(
                next > min(longest, PromptImage.longestSide)
                    || PromptImage.tokens(width: larger.width, height: larger.height) > PromptImage.mostTokens)
        }
    }
}
