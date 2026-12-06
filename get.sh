#!/bin/sh
# NexoraKit Linux & macOS POSIX Bootstrapper and Engine
# Usage: curl -fsSL https://nexorakit.nexoraonesolution.com | sh

set -eu

NEXORAKIT_VERSION="1.0.1"
NEXORAKIT_URL="https://nexorakit.nexoraonesolution.com"

JSON_MODE=0
SILENT_MODE=0
PRESET=""
APPS=""
ACTION=""
NEXORAKIT_RELEASE_BASE="https://github.com/NexoraOneSolution/nexorakit/releases/latest/download"

# BEGIN NEXORAKIT RELEASE PUBLIC KEY
NEXORAKIT_RELEASE_PUBKEY='-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEA5m1YuCkkFVG+cis2n4k5
iixarUROkioNZo3i92OwLslSZGxbQEbWzobOs533SnJQ02ua8xgWUgreDTpwZKvi
Z+irTnKwl1Q0awfKsFHjR3IX5Ws/46qDyYSPWgnVB7O8GcSka74jLSgZCHBji2pN
qsjRpaiX7SWOxWMs3BDbUHAMa6Bj3fgFqunOyC9RlkR35aSCTk6PUPqV6p3JyWsm
LEUDXmty1vaQjvgAPJUGdY43i0hFNx4Kjt4OAyxmnjPNSc5CVUu+RjvgsT8WTolH
2ZBPsY3hrnXkhrW6JRIZl8DtEMb+YES0tHVjsZb7JQxsm60o6qzaPxHhP1H5NgVQ
QJ0PGnY6S4hm585Dhmoh+dDq/NqGT3fkk03cHrqIseEnB0a/wX2Z7TRGUlF9igpP
ObCuAujJlYu/1SE8hTJpR5OyFLB5MiZ8KeTrAoagBXsBR5Ii9jhttY/o3hq3XqID
hCwgF3gKvXyvlNt325pPYHTL50aM9ExZr2UjHweoOFfdAgMBAAE=
-----END PUBLIC KEY-----'
# END NEXORAKIT RELEASE PUBLIC KEY

json_escape() {
  printf '%s' "$1" | tr -d '\000-\010\013-\037' | sed 's/\\/\\\\/g; s/"/\\"/g'
}

# True only when a controlling terminal can actually be opened (works under `curl | sh`).
has_tty() {
  ( : </dev/tty ) 2>/dev/null
}

# Usage: answer=$(ask "prompt" "default")  - prompt goes to stderr, answer to stdout.
ask() {
  printf '%s' "$1" >&2
  if has_tty; then
    IFS= read -r _ask_val </dev/tty || _ask_val="$2"
  else
    _ask_val="$2"
    printf '%s\n' "$2" >&2
  fi
  printf '%s' "$_ask_val"
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# Download the released get.sh and verify it against the signed SHA256SUMS.
fetch_verified_script() {
  dest="$1"
  work=$(mktemp -d /tmp/nexorakit.XXXXXX)
  curl -fsSL "$NEXORAKIT_RELEASE_BASE/get.sh" -o "$work/get.sh" || { rm -rf "$work"; return 1; }
  curl -fsSL "$NEXORAKIT_RELEASE_BASE/SHA256SUMS" -o "$work/SHA256SUMS" || { rm -rf "$work"; return 1; }
  if [ -n "$NEXORAKIT_RELEASE_PUBKEY" ]; then
    if ! command -v openssl >/dev/null 2>&1; then
      emit_event "result" "verify" "" "Failed" 100 "openssl is required to verify the NexoraKit release signature."
      rm -rf "$work"; return 1
    fi
    curl -fsSL "$NEXORAKIT_RELEASE_BASE/SHA256SUMS.sig" -o "$work/SHA256SUMS.sig" || { rm -rf "$work"; return 1; }
    printf '%s\n' "$NEXORAKIT_RELEASE_PUBKEY" > "$work/pub.pem"
    if ! openssl dgst -sha256 -verify "$work/pub.pem" -signature "$work/SHA256SUMS.sig" "$work/SHA256SUMS" >/dev/null 2>&1; then
      emit_event "result" "verify" "" "Failed" 100 "Release signature verification FAILED. Not signed by NexoraOne Solution."
      rm -rf "$work"; return 1
    fi
  else
    emit_event "log" "verify" "" "Warn" 0 "No release signing key pinned in this build; checking SHA256 only."
  fi
  expected=$(awk '$2=="get.sh"{print $1}' "$work/SHA256SUMS")
  actual=$(sha256_of "$work/get.sh")
  if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then
    emit_event "result" "verify" "" "Failed" 100 "get.sh checksum mismatch."
    rm -rf "$work"; return 1
  fi
  mv "$work/get.sh" "$dest"
  rm -rf "$work"
}

emit_event() {
  ev_type=$(json_escape "$1")
  ev_step=$(json_escape "$2")
  ev_app=$(json_escape "$3")
  ev_status=$(json_escape "$4")
  ev_prog="$5"
  ev_msg=$(json_escape "$6")
  if [ "$JSON_MODE" -eq 1 ]; then
    printf '{"type":"%s","step":"%s","appId":"%s","status":"%s","progress":%s,"message":"%s"}\n' \
      "$ev_type" "$ev_step" "$ev_app" "$ev_status" "$ev_prog" "$ev_msg"
  else
    printf '  [%s] %s\n' "$ev_status" "$6"
  fi
}

detect_os() {
  UNAME_S=$(uname -s)
  UNAME_M=$(uname -m)
  case "$UNAME_M" in
    x86_64|amd64) ARCH="x64" ;;
    arm64|aarch64) ARCH="ARM64" ;;
    *) ARCH="$UNAME_M" ;;
  esac

  OS_FAMILY="linux"
  DISTRO="linux"
  PKG_MGR="unknown"

  if [ "$UNAME_S" = "Darwin" ]; then
    OS_FAMILY="macos"
    DISTRO="macos"
    PKG_MGR="brew"
  elif [ -f /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    DISTRO="${ID:-linux}"
    if command -v apt-get >/dev/null 2>&1; then
      PKG_MGR="apt"
    elif command -v dnf >/dev/null 2>&1; then
      PKG_MGR="dnf"
    elif command -v pacman >/dev/null 2>&1; then
      PKG_MGR="pacman"
    elif command -v flatpak >/dev/null 2>&1; then
      PKG_MGR="flatpak"
    fi
  fi
}

run_privileged() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1 && { has_tty || sudo -n true 2>/dev/null; }; then
    sudo "$@"
  elif command -v pkexec >/dev/null 2>&1; then
    # Desktop app (no terminal): graphical polkit password prompt.
    pkexec "$@"
  else
    "$@"
  fi
}

update_all() {
  emit_event "progress" "update-all" "" "Running" 20 "Updating all installed apps via $PKG_MGR..."
  rc=0
  case "$PKG_MGR" in
    brew) brew update >/dev/null 2>&1 && brew upgrade >/dev/null 2>&1 || rc=1 ;;
    apt) { run_privileged apt-get update -qq && run_privileged env DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq; } >/dev/null 2>&1 || rc=1 ;;
    dnf) run_privileged dnf upgrade -y -q >/dev/null 2>&1 || rc=1 ;;
    pacman) run_privileged pacman -Syu --noconfirm >/dev/null 2>&1 || rc=1 ;;
    flatpak) : ;;
    *) rc=1 ;;
  esac
  if command -v flatpak >/dev/null 2>&1; then
    flatpak update -y --noninteractive >/dev/null 2>&1 || true
  fi
  if [ "$rc" -eq 0 ]; then
    emit_event "result" "update-all" "" "OK" 100 "All apps are up to date."
  else
    emit_event "result" "update-all" "" "Failed" 100 "Update failed or no supported package manager ($PKG_MGR)."
  fi
  return "$rc"
}

ensure_brew_macos() {
  if [ "$OS_FAMILY" = "macos" ] && ! command -v brew >/dev/null 2>&1; then
    ans=$(ask 'Homebrew is not installed. Install Homebrew now? [y/N]: ' 'n')
    case "$ans" in
      [Yy]*)
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        ;;
      *)
        emit_event "log" "brew" "" "Warn" 0 "Homebrew skipped. Some macOS installs require brew."
        return 1
        ;;
    esac
  fi
  return 0
}

# BEGIN NEXORAKIT PACKAGE MAP (generated by tools/Update-GetShPackageMap.ps1 from catalog/apps.json; do not edit)
# Usage: catalog_pkg <catalog id> <apt|dnf|pacman|flatpak|brew>  -> prints the package name, or fails.
catalog_pkg() {
  case "$1|$2" in
    'adobereader|brew') echo 'adobe-acrobat-reader' ;;
    'anki|flatpak') echo 'net.ankiweb.Anki' ;;
    'anki|brew') echo 'anki' ;;
    'anydesk|flatpak') echo 'com.anydesk.Anydesk' ;;
    'anydesk|brew') echo 'anydesk' ;;
    'audacity|apt') echo 'audacity' ;;
    'audacity|dnf') echo 'audacity' ;;
    'audacity|pacman') echo 'audacity' ;;
    'audacity|flatpak') echo 'org.audacityteam.Audacity' ;;
    'audacity|brew') echo 'audacity' ;;
    'bitwarden|flatpak') echo 'com.bitwarden.desktop' ;;
    'bitwarden|brew') echo 'bitwarden' ;;
    'bleachbit|apt') echo 'bleachbit' ;;
    'bleachbit|dnf') echo 'bleachbit' ;;
    'bleachbit|pacman') echo 'bleachbit' ;;
    'blender|apt') echo 'blender' ;;
    'blender|dnf') echo 'blender' ;;
    'blender|pacman') echo 'blender' ;;
    'blender|flatpak') echo 'org.blender.Blender' ;;
    'blender|brew') echo 'blender' ;;
    'brave|flatpak') echo 'com.brave.Browser' ;;
    'brave|brew') echo 'brave-browser' ;;
    'calibre|flatpak') echo 'com.calibre_ebook.calibre' ;;
    'calibre|brew') echo 'calibre' ;;
    'chrome|flatpak') echo 'com.google.Chrome' ;;
    'chrome|brew') echo 'google-chrome' ;;
    'dbeaver|flatpak') echo 'io.dbeaver.DBeaverCommunity' ;;
    'dbeaver|brew') echo 'dbeaver-community' ;;
    'discord|flatpak') echo 'com.discordapp.Discord' ;;
    'discord|brew') echo 'discord' ;;
    'docker-desktop|brew') echo 'docker' ;;
    'edge|brew') echo 'microsoft-edge' ;;
    'epicgames|brew') echo 'epic-games' ;;
    'filezilla|apt') echo 'filezilla' ;;
    'filezilla|dnf') echo 'filezilla' ;;
    'filezilla|pacman') echo 'filezilla' ;;
    'filezilla|flatpak') echo 'org.filezillaproject.Filezilla' ;;
    'filezilla|brew') echo 'filezilla' ;;
    'firefox|apt') echo 'firefox' ;;
    'firefox|dnf') echo 'firefox' ;;
    'firefox|pacman') echo 'firefox' ;;
    'firefox|flatpak') echo 'org.mozilla.firefox' ;;
    'firefox|brew') echo 'firefox' ;;
    'foxitreader|brew') echo 'foxitreader' ;;
    'gimp|apt') echo 'gimp' ;;
    'gimp|dnf') echo 'gimp' ;;
    'gimp|pacman') echo 'gimp' ;;
    'gimp|flatpak') echo 'org.gimp.GIMP' ;;
    'gimp|brew') echo 'gimp' ;;
    'git|apt') echo 'git' ;;
    'git|dnf') echo 'git' ;;
    'git|pacman') echo 'git' ;;
    'git|brew') echo 'git' ;;
    'github-desktop|brew') echo 'github' ;;
    'gog-galaxy|brew') echo 'gog-galaxy' ;;
    'handbrake|flatpak') echo 'fr.handbrake.ghb' ;;
    'handbrake|brew') echo 'handbrake' ;;
    'inkscape|apt') echo 'inkscape' ;;
    'inkscape|dnf') echo 'inkscape' ;;
    'inkscape|pacman') echo 'inkscape' ;;
    'inkscape|flatpak') echo 'org.inkscape.Inkscape' ;;
    'inkscape|brew') echo 'inkscape' ;;
    'insomnia|flatpak') echo 'rest.insomnia.Insomnia' ;;
    'insomnia|brew') echo 'insomnia' ;;
    'keepassxc|apt') echo 'keepassxc' ;;
    'keepassxc|dnf') echo 'keepassxc' ;;
    'keepassxc|pacman') echo 'keepassxc' ;;
    'keepassxc|flatpak') echo 'org.keepassxc.KeePassXC' ;;
    'keepassxc|brew') echo 'keepassxc' ;;
    'libreoffice|apt') echo 'libreoffice' ;;
    'libreoffice|dnf') echo 'libreoffice' ;;
    'libreoffice|pacman') echo 'libreoffice-fresh' ;;
    'libreoffice|flatpak') echo 'org.libreoffice.LibreOffice' ;;
    'libreoffice|brew') echo 'libreoffice' ;;
    'localsend|flatpak') echo 'org.localsend.localsend_app' ;;
    'localsend|brew') echo 'localsend' ;;
    'malwarebytes|brew') echo 'malwarebytes' ;;
    'nodejs|apt') echo 'nodejs' ;;
    'nodejs|dnf') echo 'nodejs' ;;
    'nodejs|pacman') echo 'nodejs' ;;
    'nodejs|brew') echo 'node@22' ;;
    'notion|brew') echo 'notion' ;;
    'obs|apt') echo 'obs-studio' ;;
    'obs|dnf') echo 'obs-studio' ;;
    'obs|pacman') echo 'obs-studio' ;;
    'obs|flatpak') echo 'com.obsproject.Studio' ;;
    'obs|brew') echo 'obs' ;;
    'obsidian|flatpak') echo 'md.obsidian.Obsidian' ;;
    'obsidian|brew') echo 'obsidian' ;;
    'onlyoffice|flatpak') echo 'org.onlyoffice.desktopeditors' ;;
    'onlyoffice|brew') echo 'onlyoffice' ;;
    'opera|flatpak') echo 'com.opera.Opera' ;;
    'opera|brew') echo 'opera' ;;
    'parsec|brew') echo 'parsec' ;;
    'postman|flatpak') echo 'com.getpostman.Postman' ;;
    'postman|brew') echo 'postman' ;;
    'powershell7|brew') echo 'powershell' ;;
    'protonvpn|flatpak') echo 'com.protonvpn.www' ;;
    'protonvpn|brew') echo 'protonvpn' ;;
    'python|apt') echo 'python3' ;;
    'python|dnf') echo 'python3' ;;
    'python|pacman') echo 'python' ;;
    'python|brew') echo 'python@3.12' ;;
    'qbittorrent|apt') echo 'qbittorrent' ;;
    'qbittorrent|dnf') echo 'qbittorrent' ;;
    'qbittorrent|pacman') echo 'qbittorrent' ;;
    'qbittorrent|flatpak') echo 'org.qbittorrent.qBittorrent' ;;
    'qbittorrent|brew') echo 'qbittorrent' ;;
    'rustdesk|flatpak') echo 'com.rustdesk.RustDesk' ;;
    'rustdesk|brew') echo 'rustdesk' ;;
    'signal|flatpak') echo 'org.signal.Signal' ;;
    'signal|brew') echo 'signal' ;;
    'slack|flatpak') echo 'com.slack.Slack' ;;
    'slack|brew') echo 'slack' ;;
    'spotify|flatpak') echo 'com.spotify.Client' ;;
    'spotify|brew') echo 'spotify' ;;
    'steam|flatpak') echo 'com.valvesoftware.Steam' ;;
    'steam|brew') echo 'steam' ;;
    'tailscale|brew') echo 'tailscale' ;;
    'teams|brew') echo 'microsoft-teams' ;;
    'teamviewer|brew') echo 'teamviewer' ;;
    'telegram|apt') echo 'telegram-desktop' ;;
    'telegram|dnf') echo 'telegram-desktop' ;;
    'telegram|pacman') echo 'telegram-desktop' ;;
    'telegram|flatpak') echo 'org.telegram.desktop' ;;
    'telegram|brew') echo 'telegram' ;;
    'temurin-jdk|brew') echo 'temurin@21' ;;
    'temurin-jre|brew') echo 'temurin@21' ;;
    'thunderbird|apt') echo 'thunderbird' ;;
    'thunderbird|dnf') echo 'thunderbird' ;;
    'thunderbird|pacman') echo 'thunderbird' ;;
    'thunderbird|flatpak') echo 'org.mozilla.Thunderbird' ;;
    'thunderbird|brew') echo 'thunderbird' ;;
    'torbrowser|flatpak') echo 'org.torproject.torbrowser-launcher' ;;
    'torbrowser|brew') echo 'tor-browser' ;;
    'veracrypt|brew') echo 'veracrypt' ;;
    'vivaldi|flatpak') echo 'com.vivaldi.Vivaldi' ;;
    'vivaldi|brew') echo 'vivaldi' ;;
    'vlc|apt') echo 'vlc' ;;
    'vlc|dnf') echo 'vlc' ;;
    'vlc|pacman') echo 'vlc' ;;
    'vlc|flatpak') echo 'org.videolan.VLC' ;;
    'vlc|brew') echo 'vlc' ;;
    'vscode|flatpak') echo 'com.visualstudio.code' ;;
    'vscode|brew') echo 'visual-studio-code' ;;
    'whatsapp|brew') echo 'whatsapp' ;;
    'wireshark|apt') echo 'wireshark' ;;
    'wireshark|dnf') echo 'wireshark' ;;
    'wireshark|pacman') echo 'wireshark-qt' ;;
    'wireshark|brew') echo 'wireshark' ;;
    'wpsoffice|flatpak') echo 'com.wps.Office' ;;
    'zoom|flatpak') echo 'us.zoom.Zoom' ;;
    'zoom|brew') echo 'zoom' ;;
    'zotero|flatpak') echo 'org.zotero.Zotero' ;;
    'zotero|brew') echo 'zotero' ;;
    *) return 1 ;;
  esac
}
# END NEXORAKIT PACKAGE MAP

# Installs one catalog app by its id. The real package name comes from the map above, for this
# system's package manager, with Flathub as the fallback on Linux. Apps without a package for this
# system are reported as Skipped instead of failing with a wrong name.
install_pkg() {
  app_id="$1"
  case "$app_id" in
    ''|*[!a-z0-9-]*)
      emit_event "result" "install" "$app_id" "Failed" 100 "Not a catalog app id: $app_id"
      return 1
      ;;
  esac
  via="$PKG_MGR"
  pkg_name=$(catalog_pkg "$app_id" "$PKG_MGR" || true)
  if [ -z "$pkg_name" ] && [ "$OS_FAMILY" = "linux" ] && command -v flatpak >/dev/null 2>&1; then
    pkg_name=$(catalog_pkg "$app_id" flatpak || true)
    [ -n "$pkg_name" ] && via="flatpak"
  fi
  if [ -z "$pkg_name" ]; then
    emit_event "result" "install" "$app_id" "Skipped" 100 "$app_id is not available for this system ($DISTRO, $PKG_MGR)."
    return 0
  fi
  emit_event "progress" "install" "$app_id" "Installing" 50 "Installing $app_id ($pkg_name) via $via..."
  rc=0
  case "$via" in
    brew)
      ensure_brew_macos || return 1
      { brew install "$pkg_name" >/dev/null 2>&1 || brew install --cask "$pkg_name" >/dev/null 2>&1; } || rc=1
      ;;
    apt)
      { run_privileged apt-get update -qq && run_privileged env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$pkg_name"; } || rc=1
      ;;
    dnf)
      run_privileged dnf install -y -q "$pkg_name" || rc=1
      ;;
    pacman)
      run_privileged pacman -S --noconfirm --needed "$pkg_name" || rc=1
      ;;
    flatpak)
      flatpak install -y --noninteractive flathub "$pkg_name" || rc=1
      ;;
    *)
      emit_event "result" "install" "$app_id" "Failed" 100 "No supported package manager found."
      return 1
      ;;
  esac
  if [ "$rc" -eq 0 ]; then
    emit_event "result" "install" "$app_id" "OK" 100 "Installed $app_id"
  else
    emit_event "result" "install" "$app_id" "Failed" 100 "Could not install $app_id ($pkg_name) via $via."
  fi
  return "$rc"
}

run_cleanup() {
  emit_event "progress" "cleanup" "" "Running" 20 "Running $OS_FAMILY system cleanup..."
  if [ "$OS_FAMILY" = "macos" ]; then
    if command -v brew >/dev/null 2>&1; then
      brew cleanup >/dev/null 2>&1 || true
    fi
    rm -rf "$HOME/Library/Caches/com.apple.Safari" 2>/dev/null || true
    run_privileged dscacheutil -flushcache >/dev/null 2>&1 || true
    emit_event "result" "cleanup" "" "OK" 100 "macOS cleanup complete (brew cleanup, caches, DNS flush)."
  else
    case "$PKG_MGR" in
      apt) run_privileged apt-get autoremove -y >/dev/null 2>&1 || true; run_privileged apt-get clean >/dev/null 2>&1 || true ;;
      dnf) run_privileged dnf clean all >/dev/null 2>&1 || true ;;
      pacman) run_privileged pacman -Sc --noconfirm >/dev/null 2>&1 || true ;;
    esac
    if command -v journalctl >/dev/null 2>&1; then
      run_privileged journalctl --vacuum-time=7d >/dev/null 2>&1 || true
    fi
    if command -v flatpak >/dev/null 2>&1; then
      flatpak uninstall --unused -y >/dev/null 2>&1 || true
    fi
    emit_event "result" "cleanup" "" "OK" 100 "Linux cleanup complete (package cache, journal vacuum, flatpak unused)."
  fi
}

install_on_system() {
  TMP_SCRIPT=$(mktemp /tmp/nexorakit-get.XXXXXX)
  if ! fetch_verified_script "$TMP_SCRIPT"; then
    rm -f "$TMP_SCRIPT"
    emit_event "result" "install-self" "" "Failed" 100 "Downloaded script failed verification."
    return 1
  fi

  if [ "$OS_FAMILY" = "macos" ]; then
    DEST="/usr/local/nexorakit"
    run_privileged mkdir -p "$DEST"
    run_privileged cp "$TMP_SCRIPT" "$DEST/get.sh"
    run_privileged chmod 755 "$DEST/get.sh"
    run_privileged ln -sf "$DEST/get.sh" /usr/local/bin/nexorakit
    if command -v osacompile >/dev/null 2>&1; then
      osacompile -e 'do shell script "/usr/local/bin/nexorakit"' -o "/Applications/NexoraKit.app" 2>/dev/null || true
    fi
  else
    DEST="/opt/nexorakit"
    run_privileged mkdir -p "$DEST"
    run_privileged cp "$TMP_SCRIPT" "$DEST/get.sh"
    run_privileged chmod 755 "$DEST/get.sh"
    run_privileged ln -sf "$DEST/get.sh" /usr/local/bin/nexorakit
    if [ -d /usr/share/applications ]; then
      printf '[Desktop Entry]\nName=NexoraKit\nExec=/usr/local/bin/nexorakit\nType=Application\nTerminal=true\nCategories=Utility;\n' | run_privileged tee /usr/share/applications/nexorakit.desktop >/dev/null
    fi
  fi
  rm -f "$TMP_SCRIPT"
  emit_event "result" "install-self" "" "OK" 100 "Installed NexoraKit to $DEST and /usr/local/bin/nexorakit"
}

preset_packages() {
  case "$1" in
    basic|Basic) echo "firefox vlc" ;;
    office|Office) echo "firefox libreoffice vlc" ;;
    developer|Developer) echo "firefox git python nodejs vscode" ;;
    *) echo "firefox vlc git" ;;
  esac
}

main() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -Json|--json) JSON_MODE=1; shift ;;
      -Silent|--silent) SILENT_MODE=1; shift ;;
      -Preset|--preset) PRESET="${2:-}"; shift 2 ;;
      -Apps|--apps) APPS="${2:-}"; shift 2 ;;
      -Action|--action) ACTION="${2:-}"; shift 2 ;;
      -Install|--install) ACTION="install-self"; shift ;;
      *) shift ;;
    esac
  done

  detect_os

  if [ "$ACTION" = "detect" ]; then
    emit_event "detect" "detect" "" "OK" 100 "OS=$OS_FAMILY Distro=$DISTRO Arch=$ARCH PkgMgr=$PKG_MGR"
    exit 0
  fi
  if [ "$ACTION" = "cleanup" ]; then
    run_cleanup
    exit 0
  fi
  if [ "$ACTION" = "update-all" ]; then
    update_all
    exit $?
  fi
  if [ "$ACTION" = "install-self" ]; then
    install_on_system
    exit 0
  fi

  if [ "$SILENT_MODE" -eq 1 ] || [ "$JSON_MODE" -eq 1 ]; then
    if [ -n "$PRESET" ]; then
      for p in $(preset_packages "$PRESET"); do
        install_pkg "$p" || true
      done
    elif [ -n "$APPS" ]; then
      OLD_IFS="$IFS"
      IFS=','
      for a in $APPS; do
        install_pkg "$a" || true
      done
      IFS="$OLD_IFS"
    else
      emit_event "detect" "detect" "" "OK" 100 "OS=$OS_FAMILY Distro=$DISTRO Arch=$ARCH PkgMgr=$PKG_MGR"
    fi
    exit 0
  fi

  if [ "$OS_FAMILY" = "linux" ] && command -v zenity >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ]; then
    CHOICE=$(zenity --list --title="NexoraKit v$NEXORAKIT_VERSION" --text="Detected: $DISTRO ($ARCH) via $PKG_MGR" \
      --column="Action" "Install Basic Preset" "Install Developer Preset" "System Cleanup" "Install NexoraKit on this PC" 2>/dev/null || echo "")
    case "$CHOICE" in
      "Install Basic Preset") for p in $(preset_packages basic); do install_pkg "$p"; done ;;
      "Install Developer Preset") for p in $(preset_packages developer); do install_pkg "$p"; done ;;
      "System Cleanup") run_cleanup ;;
      "Install NexoraKit on this PC") install_on_system ;;
    esac
    exit 0
  fi

  if [ "$OS_FAMILY" = "macos" ] && command -v osascript >/dev/null 2>&1; then
    CHOICE=$(osascript -e 'choose from list {"Install Basic Preset", "Install Developer Preset", "System Cleanup", "Install NexoraKit on this PC"} with title "NexoraKit" with prompt "Detected macOS ('"$ARCH"')"' 2>/dev/null || echo "false")
    case "$CHOICE" in
      *"Basic"*) for p in $(preset_packages basic); do install_pkg "$p"; done ;;
      *"Developer"*) for p in $(preset_packages developer); do install_pkg "$p"; done ;;
      *"Cleanup"*) run_cleanup ;;
      *"Install NexoraKit"*) install_on_system ;;
    esac
    exit 0
  fi

  printf '\n  NexoraKit v%s - NexoraOne Solution (%s)\n' "$NEXORAKIT_VERSION" "$NEXORAKIT_URL"
  printf '  Detected: %s (%s) | Package Manager: %s\n\n' "$DISTRO" "$ARCH" "$PKG_MGR"
  printf '  [1] Install Basic Preset (firefox, vlc)\n'
  printf '  [2] Install Developer Preset (firefox, git, python, nodejs, vscode)\n'
  printf '  [3] System Cleanup\n'
  printf '  [4] Install NexoraKit on this PC\n'
  printf '  [Q] Quit\n\n'
  if ! has_tty; then
    printf '  No interactive terminal found. Run unattended, e.g.:\n'
    printf '    curl -fsSL %s | sh -s -- -Silent -Preset basic\n' "$NEXORAKIT_URL"
    exit 0
  fi
  opt=$(ask '  Select option: ' 'Q')
  case "$opt" in
    1) for p in $(preset_packages basic); do install_pkg "$p"; done ;;
    2) for p in $(preset_packages developer); do install_pkg "$p"; done ;;
    3) run_cleanup ;;
    4) install_on_system ;;
    *) printf '  Goodbye.\n' ;;
  esac
}

main "$@"
