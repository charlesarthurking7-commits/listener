import AppKit
import SwiftUI

#if DEBUG
    /// What the floating window and the dictation pill are pictured over: a page of text, a
    /// dark editor and strong colour side by side, the hardest things to stay readable on.
    struct Backdrop: View {
        var body: some View {
            HStack(spacing: 0) {
                page
                editor
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.orange, .pink, .blue], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 150)
            }
        }

        private var page: some View {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<24, id: \.self) { _ in
                    Text("Follower orders are placed within one second of the lead order for 99.9% of trades.")
                        .font(.system(size: 14))
                }
            }
            .foregroundStyle(.black)
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.white)
            .clipped()
        }

        private var editor: some View {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(0..<40, id: \.self) { line in
                    Text("    workers.submit(copy_trades, batch, timeout=\(line * 5))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(line.isMultiple(of: 3) ? .green : .white)
                }
            }
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(white: 0.09))
            .clipped()
        }

        /// `view` alone in a window without a frame.
        static func window(size: NSSize, _ view: some View) -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentView = NSHostingView(rootView: view)
            return window
        }
    }

    /// The menu bar icon in each of its states, on a light and a dark menu bar.
    struct MenuBarIcons: View {
        var body: some View {
            HStack(spacing: 0) {
                strip.background(Color(white: 0.92)).environment(\.colorScheme, .light)
                strip.background(Color(white: 0.16)).environment(\.colorScheme, .dark)
            }
        }

        private var strip: some View {
            HStack(spacing: 12) {
                ForEach([false, true], id: \.self) { listening in
                    ForEach([false, true], id: \.self) { hidden in
                        Image(nsImage: StatusItemController.icon(listening: listening, hiddenFromSharing: hidden))
                            .foregroundStyle(.primary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
#endif
