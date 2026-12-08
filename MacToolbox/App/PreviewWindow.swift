#if DEBUG
import AppKit
import SwiftUI

/// `MacToolbox --preview-window` открывает панель в обычном окне —
/// удобно для скриншотов в документацию и отладки вёрстки без клика по меню-бару.
/// `--preview-tool wireGuard` открывает сразу оборот инструмента (имя case из `Tool`),
/// `--preview-run preventSleep,sleepTimer` — запускает инструменты с последним вариантом.
@MainActor
enum PreviewWindow {
    private static var window: NSWindow?

    static func showIfRequested() {
        guard CommandLine.arguments.contains("--preview-window") else { return }
        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { window.standardWindowButton($0)?.isHidden = true }
        let arguments = CommandLine.arguments
        // `--preview-run preventSleep,sleepTimer` запускает инструменты, чтобы показать «Сейчас работает».
        if let index = arguments.firstIndex(of: "--preview-run"), arguments.indices.contains(index + 1) {
            arguments[index + 1].split(separator: ",").compactMap { Tool(rawValue: String($0)) }.forEach { $0.start() }
        }
        let tool = arguments.firstIndex(of: "--preview-tool")
            .flatMap { arguments.indices.contains($0 + 1) ? Tool(rawValue: arguments[$0 + 1]) : nil }
        window.contentView = NSHostingView(rootView: RootView(initialBack: tool).background(.regularMaterial))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        Self.window = window
    }
}
#endif
