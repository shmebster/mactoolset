import SwiftUI

/// Инструмент глазами панели: как его показать плиткой или строкой и как запустить.
/// Состояние и настройки живут в моделях (`PreventSleep.shared` и т.д.), здесь только адаптер.
enum Tool: String, CaseIterable, Identifiable {
    case preventSleep, sleepTimer, screenRecorder, windowRecorder, audioRecorder, eyedropper, networkShares, wireGuard

    var id: Self { self }

    var title: String {
        switch self {
        case .preventSleep: String(localized: "Не засыпать")
        case .sleepTimer: String(localized: "Таймер сна")
        case .screenRecorder: String(localized: "Запись экрана")
        case .windowRecorder: String(localized: "Запись окна")
        case .audioRecorder: String(localized: "Запись звука")
        case .eyedropper: String(localized: "Пипетка")
        case .networkShares: String(localized: "Сетевые папки")
        case .wireGuard: "WireGuard"
        }
    }

    /// Короткое имя для плитки.
    var shortTitle: String {
        switch self {
        case .screenRecorder: String(localized: "tile.screen", defaultValue: "Экран")
        case .windowRecorder: String(localized: "Окно")
        case .audioRecorder: String(localized: "Звук")
        case .networkShares: String(localized: "Папки")
        default: title
        }
    }

    var icon: String {
        switch self {
        case .preventSleep: "prevent-sleep"
        case .sleepTimer: "sleep-timer"
        case .screenRecorder: "screen-record"
        case .windowRecorder: "window-record"
        case .audioRecorder: "audio-record"
        case .eyedropper: "eyedropper"
        case .networkShares: "network-share"
        case .wireGuard: "wireguard"
        }
    }

    var tint: Color {
        switch self {
        case .preventSleep: .orange
        case .sleepTimer: .indigo
        case .screenRecorder: .red
        case .windowRecorder: .blue
        case .audioRecorder: .pink
        case .eyedropper: .purple
        case .networkShares: .green
        case .wireGuard: .teal
        }
    }

    var startLabel: String {
        switch self {
        case .preventSleep: String(localized: "Включить")
        case .sleepTimer: String(localized: "Запустить")
        case .screenRecorder, .windowRecorder, .audioRecorder: String(localized: "Записать")
        case .eyedropper: String(localized: "Взять цвет")
        case .networkShares: String(localized: "Включить")
        case .wireGuard: String(localized: "Подключить")
        }
    }

    var stopLabel: String {
        switch self {
        case .preventSleep: String(localized: "Выключить")
        case .sleepTimer: String(localized: "Отменить")
        case .screenRecorder, .windowRecorder, .audioRecorder: String(localized: "Остановить")
        case .eyedropper: String(localized: "Отмена")
        case .networkShares: String(localized: "Выключить")
        case .wireGuard: String(localized: "Отключить")
        }
    }
}

@MainActor
extension Tool {
    enum Availability {
        case ready
        /// Запустить нельзя, пока пользователь что-то не настроит на обороте (нет профиля, не стоит wireguard-tools).
        case needsSetup
        /// Сейчас недоступно: идёт другая запись или инструмент занят.
        case blocked
    }

    /// Инструменты панели; WireGuard можно выключить в настройках.
    static var available: [Tool] {
        allCases.filter { $0 != .wireGuard || WireGuard.shared.isEnabled }
    }

    private var recorder: ScreenRecorder? {
        switch self {
        case .screenRecorder: .screen
        case .windowRecorder: .window
        default: nil
        }
    }

    /// Показывается строкой «Сейчас работает».
    var isRunning: Bool {
        switch self {
        case .preventSleep: PreventSleep.shared.isActive
        case .sleepTimer: SleepTimer.shared.isActive
        case .screenRecorder, .windowRecorder: recorder?.isActive ?? false
        case .audioRecorder: AudioRecorder.shared.isActive
        case .eyedropper: false
        case .networkShares: NetworkShares.shared.isEnabled
        case .wireGuard: WireGuard.shared.phase != .idle
        }
    }

    var availability: Availability {
        switch self {
        case .preventSleep:
            return PreventSleep.shared.startBlocker == nil ? .ready : .needsSetup
        case .sleepTimer, .audioRecorder, .eyedropper:
            return .ready
        case .networkShares:
            return NetworkShares.shared.shares.isEmpty ? .needsSetup : .ready
        case .screenRecorder, .windowRecorder:
            return recorder?.isBlocked == true ? .blocked : .ready
        case .wireGuard:
            let model = WireGuard.shared
            guard case .ready = model.tools, model.defaultProfile != nil else { return .needsSetup }
            return model.isBusy ? .blocked : .ready
        }
    }

    /// Почему запустить нельзя — подзаголовок оборота при `needsSetup`.
    var setupHint: String {
        switch self {
        case .preventSleep: PreventSleep.shared.startBlocker ?? String(localized: "нужна настройка")
        case .networkShares: String(localized: "добавьте сетевую папку")
        default: String(localized: "нужна настройка")
        }
    }

    /// Можно ли сейчас остановить (запись сохраняется, туннель в процессе подключения — нельзя).
    var canStop: Bool {
        switch self {
        case .preventSleep, .sleepTimer, .networkShares: true
        case .eyedropper: false
        case .screenRecorder, .windowRecorder: recorder?.phase == .recording
        case .audioRecorder: AudioRecorder.shared.phase == .recording
        case .wireGuard: WireGuard.shared.phase == .connected
        }
    }

    var hasError: Bool {
        switch self {
        case .preventSleep, .sleepTimer, .eyedropper: false
        case .networkShares: NetworkShares.shared.hasProblems
        case .screenRecorder, .windowRecorder: recorder?.errorMessage != nil
        case .audioRecorder: AudioRecorder.shared.errorMessage != nil
        case .wireGuard: WireGuard.shared.errorMessage != nil
        }
    }

    /// Вариант, с которым инструмент запустится по клику: подпись плитки.
    var lastCaption: String {
        switch self {
        case .preventSleep:
            return PreventSleep.shared.lastCaption
        case .sleepTimer:
            return DurationFormat.short(SleepTimer.shared.lastMinutes)
        case .screenRecorder:
            return ScreenRecorder.screen.mode.title.lowercased()
        case .windowRecorder:
            return String(localized: "выбор окна")
        case .audioRecorder:
            return AudioRecorder.shared.source.captionTitle
        case .eyedropper:
            return Eyedropper.shared.format.title
        case .networkShares:
            let shares = NetworkShares.shared.shares
            if shares.isEmpty { return String(localized: "нет папок") }
            return shares.count == 1 ? shares[0].displayName : String(localized: "папок: \(shares.count)")
        case .wireGuard:
            let model = WireGuard.shared
            guard case .ready = model.tools else { return String(localized: "установить") }
            return model.defaultProfile ?? String(localized: "нет профилей")
        }
    }

    /// Вторая строка в «Сейчас работает».
    var runningSubtitle: String {
        switch self {
        case .preventSleep:
            let model = PreventSleep.shared
            switch model.activeMode {
            case .app: return String(localized: "пока открыт \(model.watchedApp?.name ?? String(localized: "приложение"))")
            case .power: return String(localized: "пока подключена зарядка")
            case .time, nil: return model.keepDisplayOn ? String(localized: "экран не гаснет") : String(localized: "экран может погаснуть")
            }
        case .sleepTimer:
            switch SleepTimer.shared.action {
            case .sleep: return String(localized: "затем сон")
            case .displayOff: return String(localized: "затем погаснет экран")
            case .shutdown: return String(localized: "затем выключение")
            }
        case .screenRecorder, .windowRecorder:
            guard let recorder else { return "" }
            return Self.recordingSubtitle(recorder.phase == .recording, saving: recorder.phase == .saving) {
                recorder.kind == .window ? String(localized: "окно") : recorder.mode.title.lowercased()
            }
        case .audioRecorder:
            let model = AudioRecorder.shared
            return Self.recordingSubtitle(model.phase == .recording, saving: model.phase == .saving) {
                model.source.captionTitle
            }
        case .eyedropper:
            return ""
        case .networkShares:
            let model = NetworkShares.shared
            if model.isChecking { return String(localized: "проверка…") }
            if model.hasProblems { return String(localized: "есть недоступные папки") }
            return String(localized: "подключено \(model.mountedCount) из \(model.shares.count)")
        case .wireGuard:
            let model = WireGuard.shared
            switch model.phase {
            case .connecting: return String(localized: "подключение…")
            case .disconnecting: return String(localized: "отключение…")
            case .idle, .connected: return model.activeProfile ?? ""
            }
        }
    }

    /// Крупное значение справа: остаток или прошедшее время.
    var runningValue: String {
        switch self {
        case .preventSleep:
            return PreventSleep.shared.remainingMinutes.map { DurationFormat.compact(minutes: $0) } ?? "∞"
        case .sleepTimer:
            return SleepTimer.shared.remainingMinutes.map { DurationFormat.compact(minutes: $0) } ?? ""
        case .screenRecorder, .windowRecorder:
            guard let recorder, recorder.phase == .recording else { return "" }
            return DurationFormat.countdown(recorder.elapsed ?? 0)
        case .audioRecorder:
            let model = AudioRecorder.shared
            return model.phase == .recording ? DurationFormat.countdown(model.elapsed ?? 0) : ""
        case .eyedropper:
            return ""
        case .networkShares:
            let model = NetworkShares.shared
            return "\(model.mountedCount)/\(model.shares.count)"
        case .wireGuard:
            let model = WireGuard.shared
            return model.phase == .connected ? DurationFormat.countdown(model.elapsed ?? 0) : ""
        }
    }

    /// Запуск с последним вариантом.
    func start() {
        switch self {
        case .preventSleep: PreventSleep.shared.startLast()
        case .sleepTimer: SleepTimer.shared.start(minutes: SleepTimer.shared.lastMinutes)
        case .screenRecorder: ScreenRecorder.screen.start(mode: ScreenRecorder.screen.mode)
        case .windowRecorder: ScreenRecorder.window.start(mode: .window)
        case .audioRecorder: AudioRecorder.shared.start()
        case .eyedropper: Eyedropper.shared.pick()
        case .networkShares: NetworkShares.shared.setEnabled(true)
        case .wireGuard:
            if let name = WireGuard.shared.defaultProfile { WireGuard.shared.connect(name) }
        }
    }

    func stop() {
        switch self {
        case .preventSleep: PreventSleep.shared.stop()
        case .sleepTimer: SleepTimer.shared.stop()
        case .screenRecorder, .windowRecorder: recorder?.stop()
        case .audioRecorder: AudioRecorder.shared.stop()
        case .eyedropper: break
        case .networkShares: NetworkShares.shared.setEnabled(false)
        case .wireGuard: WireGuard.shared.disconnect()
        }
    }

    /// Есть ли у плитки варианты, которые можно листать колесом.
    var canCycle: Bool { self != .windowRecorder && self != .networkShares }

    /// Меняет вариант «по клику» на следующий (`+1`) или предыдущий (`-1`), ничего не запуская.
    func cycleOption(_ step: Int) {
        switch self {
        case .preventSleep:
            // Длительности по возрастанию, за «бессрочно» — «на зарядке» и «пока <приложение>».
            let model = PreventSleep.shared
            let extras = model.quickModes
            if model.mode == .time {
                if step > 0 && model.lastMinutes == 0, let first = extras.first {
                    model.mode = first
                } else {
                    model.lastMinutes = Self.neighbor(of: model.lastMinutes, in: PreventSleep.presets, step: step)
                }
            } else {
                let next = (extras.firstIndex(of: model.mode) ?? 0) + step
                if next < 0 {
                    model.mode = .time
                    model.lastMinutes = 0
                } else if next < extras.count {
                    model.mode = extras[next]
                }
            }
        case .sleepTimer:
            let model = SleepTimer.shared
            model.lastMinutes = Self.neighbor(of: model.lastMinutes, in: SleepTimer.presets, step: step)
        case .screenRecorder:
            let model = ScreenRecorder.screen
            model.mode = Self.wrapped(after: model.mode, in: CaptureMode.screenModes, step: step) ?? model.mode
        case .windowRecorder, .networkShares:
            break
        case .audioRecorder:
            let model = AudioRecorder.shared
            model.source = Self.wrapped(after: model.source, in: AudioSource.allCases, step: step) ?? model.source
        case .eyedropper:
            let model = Eyedropper.shared
            model.format = Self.wrapped(after: model.format, in: Eyedropper.Format.allCases, step: step) ?? model.format
        case .wireGuard:
            let model = WireGuard.shared
            guard let current = model.defaultProfile else { return }
            model.lastProfile = Self.wrapped(after: current, in: model.profiles.map(\.name), step: step)
        }
    }

    /// Соседняя длительность из пресетов без зацикливания; 0 («бессрочно») считается самой большой.
    /// Своя длительность, которой нет в пресетах, переходит к ближайшему пресету в нужную сторону.
    private static func neighbor(of minutes: Int, in presets: [Int], step: Int) -> Int {
        let weight = { (m: Int) in m == 0 ? Int.max : m }
        let sorted = presets.sorted { weight($0) < weight($1) }
        if let index = sorted.firstIndex(of: minutes) {
            return sorted[min(max(index + step, 0), sorted.count - 1)]
        }
        let next = step > 0
            ? sorted.first { weight($0) > weight(minutes) }
            : sorted.last { weight($0) < weight(minutes) }
        return next ?? minutes
    }

    /// Следующий элемент по кругу.
    private static func wrapped<Value: Equatable>(after value: Value, in list: [Value], step: Int) -> Value? {
        guard let index = list.firstIndex(of: value), !list.isEmpty else { return list.first }
        return list[((index + step) % list.count + list.count) % list.count]
    }

    private static func recordingSubtitle(_ recording: Bool, saving: Bool, mode: () -> String) -> String {
        if recording { return mode() }
        return saving ? String(localized: "сохранение…") : String(localized: "подготовка…")
    }
}

extension AudioSource {
    /// Подпись под плиткой и в строке записи.
    var captionTitle: String {
        switch self {
        case .system: String(localized: "система")
        case .microphone: String(localized: "микрофон")
        case .both: String(localized: "оба источника")
        }
    }
}

/// Объёмы и скорости на языке интерфейса: «240 КБ», «1,2 МБ», «3,1 МБ/с».
enum ByteFormat {
    private static let units = [String(localized: "Б"), String(localized: "КБ"), String(localized: "МБ"), String(localized: "ГБ"), String(localized: "ТБ")]

    static func bytes(_ value: UInt64) -> String {
        format(Double(value))
    }

    static func rate(_ value: Double) -> String {
        String(localized: "\(format(value))/с")
    }

    private static func format(_ value: Double) -> String {
        var amount = max(0, value)
        var unit = 0
        while amount >= 1000, unit < units.count - 1 {
            amount /= 1000
            unit += 1
        }
        // Дробная часть только у мегабайтов и выше, пока число небольшое.
        let digits = unit >= 2 && amount < 100 ? 1 : 0
        let number = amount.formatted(
            .number.precision(.fractionLength(digits))
        )
        return "\(number) \(units[unit])"
    }
}
