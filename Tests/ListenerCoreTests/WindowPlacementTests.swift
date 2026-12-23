import Foundation
import Testing

@testable import ListenerCore

/// Frames are AppKit's: y goes up, so a window's bar is at its largest y.
struct WindowPlacementTests {
    private let laptop = CGRect(x: 0, y: 70, width: 1440, height: 800)
    private let display = CGRect(x: 1440, y: 0, width: 1920, height: 1055)

    @Test func aWindowOnAScreenStaysWhereItIs() {
        let window = CGRect(x: 1000, y: 300, width: 400, height: 500)
        #expect(WindowPlacement.reachable(window, on: [laptop, display]) == window)
    }

    @Test func aWindowLeftHangingOffAnEdgeStaysThere() {
        let offTheRight = CGRect(x: 1340, y: 300, width: 400, height: 500)
        #expect(WindowPlacement.reachable(offTheRight, on: [laptop]) == offTheRight)
        let offTheBottom = CGRect(x: 500, y: -300, width: 400, height: 500)
        #expect(WindowPlacement.reachable(offTheBottom, on: [laptop]) == offTheBottom)
    }

    @Test func aWindowOnADisplayThatWentAwayComesToTheOneThatIsLeft() {
        let window = CGRect(x: 2900, y: 500, width: 400, height: 500)
        #expect(
            WindowPlacement.reachable(window, on: [laptop])
                == CGRect(x: 1040, y: 370, width: 400, height: 500))
    }

    @Test func aWindowWithItsBarOffTheTopComesDown() {
        let window = CGRect(x: 500, y: 600, width: 400, height: 500)
        #expect(WindowPlacement.reachable(window, on: [laptop]).maxY == laptop.maxY)
    }

    @Test func aWindowTallerThanTheScreenKeepsItsBar() {
        let window = CGRect(x: 2000, y: 0, width: 400, height: 1000)
        #expect(WindowPlacement.reachable(window, on: [laptop]).maxY == laptop.maxY)
    }

    @Test func itGoesToTheScreenItIsMostlyOn() {
        // Its bar is above both, and more of the rest is on the display.
        let window = CGRect(x: 1400, y: 700, width: 400, height: 500)
        let placed = WindowPlacement.reachable(window, on: [laptop, display])
        #expect(placed == CGRect(x: 1440, y: 555, width: 400, height: 500))
    }

    @Test func withNoScreenItStays() {
        let window = CGRect(x: 0, y: 0, width: 400, height: 500)
        #expect(WindowPlacement.reachable(window, on: []) == window)
    }
}
