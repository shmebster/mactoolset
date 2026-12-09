import SwiftUI

/// Панель меню-бара. Лицевая сторона — что работает и плитки запуска; удержание плитки
/// (или ⋯) переворачивает панель и показывает варианты этого инструмента.
struct RootView: View {
    /// Инструмент на обороте; `nil` — лицевая сторона.
    @State private var back: Tool?
    @State private var angle = 0.0
    @State private var isFlipping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `initialBack` — сразу открыть оборот инструмента (для окна предпросмотра).
    init(initialBack: Tool? = nil) {
        _back = State(initialValue: initialBack)
    }

    var body: some View {
        Group {
            if let back {
                ToolBackView(tool: back, close: { flip(to: nil) })
            } else {
                FrontView(showOptions: { flip(to: $0) })
            }
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.3)
        .onAppear {
            WireGuard.shared.refresh()
            WireGuard.shared.isPanelVisible = true
        }
        .onDisappear {
            WireGuard.shared.isPanelVisible = false
            // Панель всегда открывается лицевой стороной.
            back = nil
            angle = 0
            isFlipping = false
        }
    }

    /// Поворот до ребра, смена стороны, поворот от ребра с другой стороны.
    private func flip(to tool: Tool?) {
        guard !isFlipping, tool != back else { return }
        guard !reduceMotion else {
            back = tool
            return
        }
        isFlipping = true
        withAnimation(.easeIn(duration: Motion.flipHalf)) {
            angle = 90
        } completion: {
            var swap = Transaction()
            swap.disablesAnimations = true
            withTransaction(swap) {
                back = tool
                angle = -90
            }
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: Motion.flipHalf)) {
                    angle = 0
                } completion: {
                    isFlipping = false
                }
            }
        }
    }
}

private struct FrontView: View {
    let showOptions: @MainActor (Tool) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        let tools = Tool.available
        let running = tools.filter { $0.isRunning }
        let idle = tools.filter { !$0.isRunning }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SVGImage("toolbox", size: 16)
                Text("Mac Toolbox")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                SettingsMenu()
            }
            .padding(.horizontal, 2)

            if !running.isEmpty {
                SectionCaption(String(localized: "Сейчас работает"))
                    .padding(.horizontal, 2)
                VStack(spacing: 6) {
                    ForEach(running) { tool in
                        RunningRow(tool: tool, showOptions: { showOptions(tool) })
                    }
                }
            }

            if !idle.isEmpty {
                if !running.isEmpty {
                    SectionCaption(String(localized: "Запустить"))
                        .padding(.horizontal, 2)
                        .padding(.top, 4)
                }
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(idle) { tool in
                        LaunchTile(tool: tool, showOptions: { showOptions(tool) })
                    }
                }
            }

            Text("Клик — запуск с вариантом под плиткой. Колесо мыши над плиткой меняет его, удержание или ⋯ — показывает все.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
        .padding(12)
        .animation(.snappy(duration: 0.18), value: running)
    }
}

private struct SettingsMenu: View {
    @AppStorage("ui.showCountdown") private var showCountdown = true
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        Menu {
            Toggle("Запускать при входе", isOn: $launchAtLogin)
            Toggle("Обратный отсчёт в меню-баре", isOn: $showCountdown)
            Toggle("Модуль WireGuard", isOn: Binding(
                get: { WireGuard.shared.isEnabled },
                set: { WireGuard.shared.setEnabled($0) }
            ))
            if WireGuard.shared.isEnabled, case .ready = WireGuard.shared.tools {
                Toggle("WireGuard без пароля", isOn: Binding(
                    get: { WireGuard.shared.helper != .notInstalled },
                    set: { $0 ? WireGuardOptions.confirmInstallHelper() : WireGuard.shared.uninstallHelper() }
                ))
                .disabled(WireGuard.shared.isHelperBusy)
            }
            Picker("Язык", selection: Binding(get: { AppLanguage.current }, set: AppLanguage.apply)) {
                ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
            }
            Button("Открыть папку видеозаписей") { NSWorkspace.shared.open(Recordings.videoFolder) }
            Button("Открыть папку аудиозаписей") { NSWorkspace.shared.open(Recordings.audioFolder) }
            Divider()
            Button("Выйти из Mac Toolbox") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            SVGImage("settings", size: 15)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onChange(of: launchAtLogin) { _, enabled in
            LaunchAtLogin.set(enabled)
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }
}
