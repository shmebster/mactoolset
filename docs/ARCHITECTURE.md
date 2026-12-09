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
│   ├── PowerSource.swift        питание и заряд (IOKit.ps), уведомления об их смене
│   ├── AppLanguage.swift        выбор языка интерфейса и перезапуск
│   └── LaunchAtLogin.swift      SMAppService
├── Tools/
│   ├── PreventSleep/            IOPMAssertion; на время, пока открыто приложение, пока на зарядке
│   ├── SleepTimer/              pmset / AppleScript
│   ├── ScreenRecorder/          «Запись экрана» и «Запись окна»: SCStream + SCRecordingOutput
│   ├── AudioRecorder/           SCStream (audio-only) → .caf → сведение в .m4a
│   ├── Eyedropper/              NSColorSampler → буфер обмена в HEX/RGB/HSL/SwiftUI
│   ├── NetworkShares/           автоподключение SMB/AFP/NFS через NetFS, ping, подъём WireGuard
│   └── WireGuard/               профили, импорт .conf/.zip, wg-quick от root
├── UI/
│   ├── RootView.swift           лицевая сторона, переворот панели, меню настроек
│   ├── Tool.swift               адаптер «инструмент для панели»: подписи, запуск, остановка
│   ├── ToolBackView.swift       оборот: варианты одного инструмента
│   ├── PanelComponents.swift    плитка, строка «работает», жест «клик или удержание», Motion
│   ├── DurationPicker.swift     сетка длительностей, ChipStyle, ChipPicker
│   ├── MenuBarLabel.swift       иконка и отсчёт в меню-баре
│   ├── MenuBarPanel.swift       закрытие панели перед записью
│   └── SVGIcon.swift            загрузка SVG-иконок
└── Resources/
    ├── Icons/*.svg              иконки интерфейса (template, 24×24)
    ├── Localizable.xcstrings    английские переводы строк интерфейса
    ├── InfoPlist.xcstrings      переводы запросов доступа (микрофон, System Events)
    └── AppIcon.icon/            иконка приложения в формате Icon Composer
```

## Как устроен инструмент

Каждый инструмент — это пара **модель + view**:

- **Модель** — `@MainActor @Observable final class` с синглтоном `shared`. Она хранит
  состояние (`isActive`, `phase`, `endDate`, …) и пользовательские настройки. Настройки
  пишутся в `UserDefaults` через `didSet` и читаются в `init`. Модели доступны и из
  `MenuBarLabel`, и из других инструментов: например, таймер сна выключает «Не засыпать»
  перед тем, как усыпить Mac.
- **Options view** (`<Name>Options`) — содержимое оборота панели: варианты запуска и
  настройки инструмента. Всё остальное (плитка, строка «работает», шапка оборота, главная
  кнопка) общее и строится по `Tool`.

`Tool` (`UI/Tool.swift`) — перечисление инструментов и тонкий адаптер к моделям: название,
иконка, цвет, подпись последнего варианта (`lastCaption`), строка и значение для
«Сейчас работает», `start()`/`stop()`, `availability` (`ready` / `needsSetup` / `blocked`).

Общее правило UX: **клик по плитке запускает инструмент с последним вариантом**. Удержание
плитки (`Motion.hold`, 0,3 с) или кнопка ⋯ переворачивают панель; на обороте вариант можно
выбрать явно — этот выбор сразу запускает инструмент, становится новым значением по
умолчанию и возвращает лицевую сторону.

### Панель

- **Лицевая сторона** (`RootView` → `FrontView`): работающие инструменты — карточки `RunningRow`
  сверху, остальные — плитки `LaunchTile` в сетке из трёх колонок. У карточки есть быстрые
  действия: продление таймеров, скорость и объём трафика WireGuard.
- **Колесо над плиткой** (`ScrollStep`): пока курсор над плиткой, локальный монитор
  `NSEvent` ловит `scrollWheel` и вызывает `Tool.cycleOption(±1)` — тот меняет вариант
  «по клику», ничего не запуская. Одно деление колеса — один шаг; у трекпада шаг каждые
  16 точек, инерция игнорируется, направление нормализуется с учётом «естественной» прокрутки.
- **Переворот**: `rotation3DEffect` до 90° (`Motion.flipHalf`), на ребре меняется содержимое,
  затем поворот от −90° до 0°. Высота сторон разная, окно меняет размер в момент смены.
  При «Уменьшении движения» стороны меняются без анимации. Закрытая панель всегда
  открывается лицевой стороной.
- **Клик или удержание** (`TapOrHold`): один `DragGesture(minimumDistance: 0)` с таймером —
  удержание срабатывает само, не дожидаясь отпускания, и клик после него не засчитывается.
  Для VoiceOver и тех, кто не знает про удержание, на каждой плитке есть кнопка ⋯.
- `MacToolbox --preview-window --preview-tool sleepTimer` (DEBUG) открывает в окне сразу
  оборот инструмента.

### Добавление нового инструмента

1. Нарисуйте иконку `Resources/Icons/<name>.svg` (см. ниже).
2. Создайте `Tools/<Name>/<Name>.swift` с моделью по образцу `PreventSleep`.
3. Создайте `Tools/<Name>/<Name>Options.swift` — содержимое оборота.
4. Добавьте case в `Tool` и заполните его свойства; подключите options view в
   `ToolBackView.options`. Если у инструмента есть состояние, которое стоит показывать
   в меню-баре, — добавьте его в `MenuBarLabel.state`.
5. Добавьте переводы новых строк в `Localizable.xcstrings` (см. «Локализация»); `make strings`
   покажет, каких не хватает.
6. `make run` — XcodeGen сам подхватит новые файлы.

## Локализация

Исходный язык строк — русский: ключи в коде русские, английский — перевод в
`Resources/Localizable.xcstrings` (`sourceLanguage: ru`, `developmentLanguage: ru` в
`project.yml`). При этом `CFBundleDevelopmentRegion` — `en`: если ни русского, ни английского
нет среди языков пользователя, macOS берёт английский.

- В SwiftUI строковый литерал в `Text`, `Button`, `Toggle`, `.help` уже `LocalizedStringKey`.
  Везде, где получается обычный `String` (свойства `Tool`, ошибки, заголовки `NSAlert`,
  тернарные выражения), нужен `String(localized:)`.
- Интерполяция становится частью ключа: `String(localized: "пока \(name)")` → `пока %@`,
  целые — `%lld`, знак процента — `%%`.
- Если одно русское слово значит разное (плитка «Экран» и действие таймера «Экран»), у одного
  из них ключ-идентификатор: `String(localized: "tile.screen", defaultValue: "Экран")`.
- Компилятор (`SWIFT_EMIT_LOC_STRINGS`) складывает найденные строки в `*.stringsdata`;
  `scripts/check-strings.py` (`make strings`) сверяет их с каталогом. Сборка из Xcode сама
  добавляет новые ключи в каталог, `xcodebuild` — нет.
- Выбор языка в настройках пишет `AppleLanguages` в домен приложения и перезапускает его.
- Скрипты помощника WireGuard (`WireGuardHelper.swift`) выполняются в shell и не переведены.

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

Кроме времени есть два режима, которые выключаются сами:
- **пока открыто приложение** — запоминается bundle ID; `NSWorkspace.didTerminateApplication`
  проверяет, остался ли запущенный экземпляр;
- **пока на зарядке** — `PowerMonitor` (`IOPSNotificationCreateRunLoopSource` в главном
  run loop) сообщает о смене источника питания. Режим показывается только у Mac с батареей.

`PowerMonitor` работает всё время жизни приложения: оборот показывает текущее питание, а
«Выключить при заряде ниже 20%» срабатывает в любом режиме, когда Mac на батарее. Причина
самостоятельной остановки (`lastStopReason`) видна на обороте.

### Таймер сна
Дедлайн хранится как `Date`, а `Ticker` раз в секунду сверяет его с текущим временем,
поэтому отсчёт остаётся точным даже после пробуждения или «заморозки» процесса. Действия:
`pmset sleepnow`, `pmset displaysleepnow` и `tell application "System Events" to shut down`.

### Сетевые папки
Список папок (`NetworkShare`: URL и необязательный профиль WireGuard) хранится в `UserDefaults`
как JSON, переключатель — `shares.enabled`; `NetworkShares.resume()` при запуске приложения
продолжает работу. Пока включено, цикл раз в 60 с и `NSWorkspace.didWakeNotification`
(через 5 с) проверяют папки по очереди:

1. Уже подключена? Сравниваются сервер и путь из `volumeURLForRemountingKey` всех томов,
   без учёта пользователя и регистра.
2. Сервер отвечает? `/sbin/ping -c 1 -t 2` (ICMP без root).
3. Если нет и у папки задан профиль — `WireGuard.connect`, ожидание фазы (до 2 минут — ввод
   пароля), повторный ping. Чужой поднятый туннель не переключается; после неудачи фоновые
   попытки для профиля откладываются на 10 минут.
4. `NetFSMountURLSync` в `/Volumes`. Фоном — `kNAUIOptionNoUI` (пароль только из связки
   ключей), по клику на папку и «Проверить сейчас» — `kNAUIOptionAllowUI`.

### Пипетка
`NSColorSampler` показывает системную лупу и не требует разрешения на запись экрана. Перед
этим панель закрывается. Цвет переводится в sRGB и копируется в выбранном формате; история
(12 цветов) хранится в `UserDefaults` как HEX. `justCopied` пару секунд держит цвет в меню-баре.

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
