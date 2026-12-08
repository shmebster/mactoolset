# Архитектура

Mac Toolbox — SwiftUI-приложение без Dock-иконки (`LSUIElement`), вся работа идёт в
`MenuBarExtra` со стилем `.window`. Внешних зависимостей нет.

```
MacToolbox/
├── App/
│   ├── MacToolboxApp.swift      точка входа: MenuBarExtra + связи между инструментами
│   └── PreviewWindow.swift      DEBUG: `--preview-window` открывает панель в обычном окне
├── Core/
│   ├── Ticker.swift             секундный тикер + ProcessInfo activity против App Nap
│   ├── DurationFormat.swift     «1 ч 30 мин», «1:23:45», подписи чипов
│   ├── Recordings.swift         папки и имена файлов записей
│   ├── Permissions.swift        микрофон, ссылки в Системные настройки, ошибки
│   └── LaunchAtLogin.swift      SMAppService
├── Tools/
│   ├── PreventSleep/            IOPMAssertion
│   ├── SleepTimer/              pmset / AppleScript
│   ├── ScreenRecorder/          «Запись экрана» и «Запись окна»: SCStream + SCRecordingOutput
│   ├── AudioRecorder/           SCStream (audio-only) → .caf → сведение в .m4a
│   └── WireGuard/               профили, импорт .conf/.zip, wg-quick от root
├── UI/
│   ├── RootView.swift           шапка, меню настроек, список карточек
│   ├── ToolCard.swift           общая карточка инструмента
│   ├── DurationPicker.swift     сетка длительностей, ChipStyle, ChipPicker
│   ├── MenuBarLabel.swift       иконка и отсчёт в меню-баре
│   ├── MenuBarPanel.swift       закрытие панели перед записью
│   └── SVGIcon.swift            загрузка SVG-иконок
└── Resources/
    ├── Icons/*.svg              иконки интерфейса (template, 24×24)
    └── AppIcon.icon/            иконка приложения в формате Icon Composer
```

## Как устроен инструмент

Каждый инструмент — это пара **модель + view**:

- **Модель** — `@MainActor @Observable final class` с синглтоном `shared`. Она хранит
  состояние (`isActive`, `phase`, `endDate`, …) и пользовательские настройки. Настройки
  пишутся в `UserDefaults` через `didSet` и читаются в `init`. Модели доступны и из
  `MenuBarLabel`, и из других инструментов: например, таймер сна выключает «Не засыпать»
  перед тем, как усыпить Mac.
- **View** строится на `ToolCard`: иконка-плитка, название, строка статуса, переключатель
  и разворачиваемая панель. Развёрнута карточка или нет, хранится в
  `@AppStorage("ui.expanded.<tool>")`.

Общее правило UX: **переключатель запускает инструмент с последними настройками**, а в
развёрнутой карточке настройку можно выбрать явно — этот выбор сразу запускает инструмент
и становится новым значением по умолчанию.

### Добавление нового инструмента

1. Нарисуйте иконку `Resources/Icons/<name>.svg` (см. ниже).
2. Создайте `Tools/<Name>/<Name>.swift` с моделью по образцу `PreventSleep`.
3. Создайте `Tools/<Name>/<Name>View.swift` на базе `ToolCard`.
4. Добавьте view в `RootView`. Если у инструмента есть состояние, которое стоит показывать
   в меню-баре, — добавьте его в `MenuBarLabel.state`.
5. `make run` — XcodeGen сам подхватит новые файлы.

## Иконки

Все иконки — самописные SVG. `NSImage` умеет рендерить SVG нативно, поэтому они кладутся
в бандл как есть и грузятся через `SVGIcon.image(_:size:)`. Это template-изображения, они
красятся через `foregroundStyle` и сами подстраиваются под светлую/тёмную тему и меню-бар.

Правила для новых иконок: `viewBox="0 0 24 24"`, обводка `#000`, `stroke-width="1.8"`,
скруглённые концы и углы. Заливка — только чёрным: цвет задаёт код.

Иконка приложения лежит в `AppIcon.icon` (формат Icon Composer, Liquid Glass): градиентный
фон описан в `icon.json`, глиф — `Assets/toolbox.svg`. Xcode компилирует её в `AppIcon.icns`
и `Assets.car`.

## Детали реализации

### Не засыпать
`IOPMAssertionCreateWithName` с типом `PreventUserIdleDisplaySleep` (экран не гаснет) или
`PreventUserIdleSystemSleep` (экран может погаснуть, система — нет). Если поменять опцию
во время работы, assertion пересоздаётся.

### Таймер сна
Дедлайн хранится как `Date`, а `Ticker` раз в секунду сверяет его с текущим временем,
поэтому отсчёт остаётся точным даже после пробуждения или «заморозки» процесса. Действия:
`pmset sleepnow`, `pmset displaysleepnow` и `tell application "System Events" to shut down`.

### Тикер и App Nap
Фоновое приложение без окон macOS быстро отправляет в App Nap, и таймеры начинают
опаздывать. `Ticker`, пока он запущен, держит
`ProcessInfo.beginActivity(.userInitiatedAllowingIdleSystemSleep)`: так App Nap не
включается, а система при этом может уснуть по простою.

### Запись экрана и запись окна
Это два инструмента на одной модели: `ScreenRecorder.screen` и `ScreenRecorder.window`
(`ScreenRecorder.Kind`). Настройки у них раздельные (префиксы `screenRecorder.*` и
`windowRecorder.*` в `UserDefaults`), а `isBlocked` не даёт запустить вторую запись,
пока идёт первая.

- **Весь экран** — дисплей под курсором; окна самого Mac Toolbox исключаются из фильтра.
- **Окно** (отдельная карточка) — системный `SCContentSharingPicker` (окно или приложение целиком).
- **Область** — `AreaSelector`: прозрачное окно уровня `.screenSaver` поверх экрана,
  выделение через `DragGesture`. Прямоугольник уходит в `SCStreamConfiguration.sourceRect`.

Видео пишет `SCRecordingOutput` (macOS 15) прямо в HEVC `.mov`. Размеры кадра округляются
до чётных — так требует кодек. Системный звук и микрофон попадают в файл отдельными
дорожками. Остановку через системный индикатор записи ловит `SCStreamDelegate`.

### Запись звука
`SCStream` с минимальным видео (2×2, 1 fps), без него поток не запускается. Буферы
`.audio` и `.microphone` пишутся в отдельные временные `.caf`; формат файла берётся из
первого буфера, поэтому моно-микрофон и стерео-система не конфликтуют. После остановки
`AudioMixer` выравнивает дорожки по времени первого буфера в `AVMutableComposition` и
экспортирует их пресетом `AppleM4A`, который сводит всё в одну AAC-дорожку.

### WireGuard
Туннели поднимает `wg-quick` из Homebrew (`wireguard-tools`). Своего NetworkExtension нет:
для него нужна подпись Developer ID, а приложение подписано ad-hoc.

- **Профили** — `~/Library/Application Support/Mac Toolbox/WireGuard/<name>.conf` (папка 0700,
  файлы 0600). Имя файла — имя интерфейса для wg-quick (`[a-zA-Z0-9_=+.-]{1,15}`), при
  импорте оно очищается, при совпадении добавляется `-2`, `-3`… `.zip` распаковывается через
  `ditto`. `WireGuardConfig` проверяет наличие `[Interface]`/`PrivateKey` и `[Peer]`/`PublicKey`
  и отмечает профили с `PreUp/PostUp/PreDown/PostDown` — эти команды выполняются от root.
- **Запуск** — `osascript` с `do shell script … with administrator privileges` в отдельном
  процессе (диалог пароля не блокирует UI). wg-quick требует bash 4+, поэтому bash и `PATH`
  берутся из префикса Homebrew (`/opt/homebrew` или `/usr/local`). После `up` читается
  `/var/run/wireguard/<name>.name` — имя utun-интерфейса.
- **Состояние без root** — профиль, utun и `kern.boottime` сохраняются в `UserDefaults`;
  туннель считается живым, пока `if_nametoindex(utun) != 0` в той же загрузке системы.
  Проверка идёт раз в 5 секунд и при открытии панели, так что приложение подхватывает
  туннель после перезапуска и замечает `wg-quick down`, сделанный вручную.
- **Без пароля** (опционально, пункт в настройках) — один запрос пароля ставит:
  - копию `wg-quick`, `wg`, `wireguard-go` и bash в `/Library/Application Support/dev.webster.MacToolbox/wireguard`
    (root:wheel). `/opt/homebrew` принадлежит пользователю, поэтому запускать оттуда что-либо
    от root без пароля — значит отдать root любому процессу. Bash из Homebrew слинкован с
    readline/ncurses/gettext из Homebrew: библиотеки копируются в `lib/`, ссылки переписываются
    `install_name_tool` на `@loader_path`, бинарники переподписываются ad-hoc;
  - обёртку `/Library/PrivilegedHelperTools/dev.webster.MacToolbox.wireguard` (`up|down|show <имя>`)
    и правило `/etc/sudoers.d/mactoolbox-wireguard`, разрешающее без пароля только её (без точек в имени — `#includedir` пропускает такие файлы)
    (проверяется `visudo -c`, а после установки — пробным `sudo -n`).

  Обёртка проверяет имя профиля, читает конфиг из папки `SUDO_USER` *правами пользователя*
  (`sudo -u … cat`, чтобы через симлинк не прочитать чужой файл), копирует его в
  `/var/run/dev.webster.MacToolbox.wireguard/` и отклоняет конфиги с `PreUp/PostUp/PreDown/PostDown`
  — такие профили подключаются с паролем, как раньше. Приложение вызывает её через `sudo -n`,
  поэтому при отсутствии правила сразу получает ошибку, а не запрос пароля. В сессии
  запоминается, каким способом поднят туннель, — тем же его и опускают.
- **Статистика** — трафик и скорость берутся из 64-битных счётчиков utun
  (`sysctl net.link.generic.ifdata`, без root; `NET_RT_IFLIST2` у обычного пользователя
  обрезает их до 32 бит). Время рукопожатия и реальный адрес сервера — из `wg show <utun> dump`
  через обёртку, раз в 5 секунд и только пока открыта панель; без помощника этих строк нет.
- Одновременно поднят один туннель. Если wireguard-tools нет, карточка открывает Терминал
  с `brew install wireguard-tools` через временный `.command`-файл (разрешение на
  управление Терминалом не нужно). Модуль выключается в настройках (`wireguard.enabled`).

### Swift 6 concurrency
Модели и UI работают на `@MainActor`. Сессии захвата — `@unchecked Sendable` классы,
у которых изменяемое состояние доступно только из собственной serial-очереди (или
защищено `OSAllocatedUnfairLock`). Не-Sendable объекты ScreenCaptureKit передаются между
изоляциями через `UncheckedBox`.
