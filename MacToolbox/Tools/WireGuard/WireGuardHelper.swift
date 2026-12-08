import Foundation

/// Помощник для подключения без пароля: обёртка от root + правило sudoers только для неё.
///
/// Почему не просто `NOPASSWD: wg-quick`:
/// - `/opt/homebrew` принадлежит пользователю, и любой процесс мог бы подменить wg-quick,
///   wireguard-go, bash или библиотеки bash (readline, ncurses, gettext) и получить root.
///   Поэтому при установке они копируются в каталог root, а bash перелинковывается на копии библиотек.
/// - Конфиг с PreUp/PostUp/PreDown/PostDown — это команды от root. Обёртка такие отклоняет
///   (их по-прежнему можно подключить с паролем), а сам конфиг копирует в каталог root
///   правами пользователя, так что его не подменить между проверкой и запуском
///   и через симлинк не прочитать чужой файл.
enum WireGuardHelper {
    static let version = "1"
    static let wrapperPath = "/Library/PrivilegedHelperTools/dev.webster.MacToolbox.wireguard"
    static let toolsDir = "/Library/Application Support/dev.webster.MacToolbox/wireguard"
    /// Без точек: `#includedir` молча пропускает файлы, в имени которых есть «.».
    static let sudoersPath = "/etc/sudoers.d/mactoolbox-wireguard"
    /// Имя из первой версии — sudo его игнорировал; удаляем при установке и удалении.
    private static let legacySudoersPath = "/etc/sudoers.d/dev.webster.MacToolbox-wireguard"

    static func installScript(prefix: String, user: String) -> String {
        let q = WgQuick.quote
        return """
        set -eu
        umask 022
        P=\(q(prefix))
        U=\(q(user))
        D=\(q(toolsDir))
        W=\(q(wrapperPath))
        S=\(q(sudoersPath))
        rm -f \(q(legacySudoersPath))

        rm -rf "$D"
        mkdir -p "$D/bin" "$D/lib"
        for t in wg-quick wg wireguard-go bash; do
          cp "$(realpath "$P/bin/$t")" "$D/bin/$t"
        done

        # Копирует зависимости из Homebrew рядом и перелинковывает на них.
        relink() {
          local f="$1" dir="$2" lib base
          for lib in $(otool -L "$f" | tail -n +2 | awk '{print $1}'); do
            case "$lib" in
              "$P"/*)
                base=$(basename "$lib")
                if [ ! -e "$D/lib/$base" ]; then
                  cp "$(realpath "$lib")" "$D/lib/$base"
                  chmod 644 "$D/lib/$base"
                  install_name_tool -id "@loader_path/$base" "$D/lib/$base" 2>/dev/null
                  relink "$D/lib/$base" "@loader_path"
                fi
                install_name_tool -change "$lib" "$dir/$base" "$f" 2>/dev/null
                ;;
            esac
          done
          codesign -f -s - "$f" 2>/dev/null || true
        }
        for t in wg wireguard-go bash; do relink "$D/bin/$t" "@loader_path/../lib"; done

        if otool -L "$D/bin/wg" "$D/bin/wireguard-go" "$D/bin/bash" "$D"/lib/*.dylib 2>/dev/null \\
            | grep -q "^[[:space:]]*$P/"; then
          echo "Не удалось перелинковать bash на копии библиотек" >&2
          exit 1
        fi
        [ "$("$D/bin/bash" -c 'echo ${BASH_VERSINFO[0]}')" -ge 4 ] || { echo "bash из Homebrew не запускается" >&2; exit 1; }

        chown -R root:wheel "$(dirname "$D")"
        chmod -R go-w "$(dirname "$D")"

        cat > "$W.tmp" <<'WRAPPER'
        \(wrapper)
        WRAPPER
        chown root:wheel "$W.tmp"
        chmod 755 "$W.tmp"
        mv -f "$W.tmp" "$W"

        printf '%s ALL=(root) NOPASSWD: %s\\n' "$U" "$W" > "$S.tmp"
        chmod 440 "$S.tmp"
        visudo -cf "$S.tmp" >/dev/null
        mv -f "$S.tmp" "$S"

        # Проверяем, что sudo действительно применил правило.
        if ! /usr/bin/sudo -u "$U" /usr/bin/sudo -n "$W" version >/dev/null 2>&1; then
          echo "sudo не применил правило из $S" >&2
          exit 1
        fi
        """
    }

    static var uninstallScript: String {
        let q = WgQuick.quote
        return "rm -f \(q(sudoersPath)) \(q(legacySudoersPath)) \(q(wrapperPath)) && rm -rf \(q((toolsDir as NSString).deletingLastPathComponent))"
    }

    /// Запускается через `sudo -n`; принимает только команду и имя профиля.
    private static let wrapper = """
    #!/bin/sh
    # Mac Toolbox: WireGuard helper v\(version). Запускается от root через sudo без пароля.
    set -eu
    D='\(toolsDir)'
    RUN='/var/run/dev.webster.MacToolbox.wireguard'
    cmd="${1:-}"
    name="${2:-}"

    if [ "$cmd" = version ]; then echo '\(version)'; exit 0; fi
    case "$name" in ''|*[!A-Za-z0-9_=+.-]*) echo "Недопустимое имя профиля" >&2; exit 2;; esac
    [ "${#name}" -le 15 ] || { echo "Недопустимое имя профиля" >&2; exit 2; }
    [ -n "${SUDO_USER:-}" ] || { echo "Запускайте через sudo" >&2; exit 2; }

    home=$(/usr/bin/dscl . -read "/Users/$SUDO_USER" NFSHomeDirectory | /usr/bin/awk '{print $2}')
    src="$home/Library/Application Support/Mac Toolbox/WireGuard/$name.conf"
    conf="$RUN/$name.conf"

    wgquick() {
      /usr/bin/env -i PATH="$D/bin:/usr/bin:/bin:/usr/sbin:/sbin" LC_ALL=C \\
        "$D/bin/bash" "$D/bin/wg-quick" "$@" </dev/null >&2
    }

    stage() {
      umask 077
      /bin/mkdir -p "$RUN"
      /bin/chmod 700 "$RUN"
      # Читаем правами пользователя: симлинк на чужой файл не сработает.
      /usr/bin/sudo -u "$SUDO_USER" /bin/cat -- "$src" > "$conf.tmp"
      if /usr/bin/grep -Eiq '^[[:space:]]*(pre|post)(up|down)[[:space:]]*=' "$conf.tmp"; then
        /bin/rm -f "$conf.tmp"
        echo "Профиль с PreUp/PostUp/PreDown/PostDown подключается только с паролем" >&2
        exit 3
      fi
      /bin/mv -f "$conf.tmp" "$conf"
    }

    case "$cmd" in
      up)
        stage
        wgquick up "$conf"
        /bin/cat "/var/run/wireguard/$name.name"
        ;;
      down)
        [ -f "$conf" ] || stage
        wgquick down "$conf"
        /bin/rm -f "$conf"
        ;;
      show)
        utun=$(/bin/cat "/var/run/wireguard/$name.name")
        exec /usr/bin/env -i "$D/bin/wg" show "$utun" dump
        ;;
      *)
        echo "Неизвестная команда" >&2
        exit 2
        ;;
    esac
    """
}
