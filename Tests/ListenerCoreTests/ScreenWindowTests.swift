import Foundation
import Testing

@testable import ListenerCore

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

struct ScreenWindowTests {
    private let browser: Int32 = 501
    private let editor: Int32 = 502
    private let displays = [
        CGRect(x: 0, y: 0, width: 1728, height: 1117), CGRect(x: 1728, y: -200, width: 2560, height: 1440),
    ]

    private func window(_ app: Int32, layer: Int = 0, _ x: Double, _ y: Double, _ width: Double, _ height: Double)
        -> ScreenWindow
    {
        ScreenWindow(processID: app, layer: layer, frame: CGRect(x: x, y: y, width: width, height: height))
    }

    private func workingDisplay(_ app: Int32?, _ windows: [ScreenWindow]) -> Int? {
        ScreenWindow.workingDisplay(app: app, windows: windows, displays: displays)
    }

    @Test func theFrontWindowCountsAndNotTheLargest() {
        let task = window(browser, 100, 80, 900, 700)
        let call = window(browser, 1728, -200, 2560, 1440)
        #expect(workingDisplay(browser, [task, call]) == 0)
        #expect(workingDisplay(browser, [call, task]) == 1)
    }

    @Test func otherAppsPanelsAndTooltipsAreLookedPast() {
        let windows = [
            window(editor, 100, 80, 900, 700),
            window(browser, layer: 3, 200, 900, 600, 120),
            window(browser, 10, 1080, 320, 22),
            window(browser, 1800, 0, 1400, 900),
        ]
        #expect(workingDisplay(browser, windows) == 1)
        #expect(workingDisplay(editor, windows) == 0)
    }

    @Test func aWindowAcrossTwoDisplaysIsOnTheOneWithMostOfIt() {
        #expect(workingDisplay(browser, [window(browser, 1500, 0, 1000, 800)]) == 1)
        #expect(workingDisplay(browser, [window(browser, 900, 0, 1000, 800)]) == 0)
        // Its centre is below both, and still it is on the second.
        #expect(workingDisplay(browser, [window(browser, 1800, 1200, 900, 1000)]) == 1)
    }

    @Test func anAppWithNoWindowHasNoWorkingDisplay() {
        let windows = [window(browser, 100, 80, 900, 700)]
        #expect(workingDisplay(editor, windows) == nil)
        #expect(workingDisplay(nil, windows) == nil)
        #expect(workingDisplay(browser, [window(browser, 9000, 80, 900, 700)]) == nil)
    }
}
