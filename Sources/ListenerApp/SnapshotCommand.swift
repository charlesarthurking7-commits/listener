import ArgumentParser
import Foundation
import ListenerMac

#if DEBUG
    struct SnapshotCommand: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "snapshot",
            abstract: "Picture every screen, light and dark, with made-up data.",
            discussion: """
                Writes one PNG per screen and state into the folder, at two pixels to the point.
                It opens real windows for about a minute, and needs no key, permission or network.
                """
        )

        @Argument(help: "The folder for the pictures, made if it is missing.")
        var folder: String

        @MainActor
        func launchApp() -> Never {
            Snapshots.run(into: URL(fileURLWithPath: folder))
        }
    }
#endif
