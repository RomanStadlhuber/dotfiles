#!/usr/bin/env bash
#
# Manual, repeat-safe setup of the Opensky desktop agent on pop-os.
# chezmoi does not run this script. Run it by hand:  tools/opensky/setup.sh
# Option: --rebuild-whisper forces the Whisper build (for example after a switch to --small).
#
# What it does:
#   1. downloads the Opensky AppImage and checks a pinned SHA-256
#   2. installs it to ~/.local/opt/opensky/ and points the stable symlink
#      Opensky.AppImage at it (older AppImages stay in place)
#   3. installs the app icon from the AppImage
#   4. checks that xdotool is installed
#   5. clones monstarx-studio and builds the local Whisper helper (CPU)
#   6. installs the launcher, the systemd user unit and the .desktop file
#   7. adds two GNOME shortcuts (start and stop)
#   8. sets the GNOME window focus mode to 'strict'
#
set -euo pipefail

VERSION=0.8.0
APPIMAGE=Opensky-${VERSION}-linux-x64.AppImage
URL=https://github.com/saadkamal/opensky/releases/download/v${VERSION}/${APPIMAGE}
SHA256=c292822ecb52a6735424a3a4736fac6b08e129dab80b876294dc4ed9e7403c78

OPT=$HOME/.local/opt
APP_DIR=$OPT/opensky
APP_LINK=$APP_DIR/Opensky.AppImage
ICON_REL=usr/share/icons/hicolor/1024x1024/apps/opensky.png
ICON_DIR=$HOME/.local/share/icons/hicolor/1024x1024/apps
MONSTARX_DIR=$OPT/monstarx-studio
BIN_DIR=$HOME/.local/bin
UNIT_DIR=$HOME/.config/systemd/user
DESKTOP_DIR=$HOME/.local/share/applications
HERE=$(cd "$(dirname "$0")" && pwd)

# Shortcut keys. Change them here if they clash.
START_KEY='<Super><Alt>o'
STOP_KEY='<Super><Alt>x'

usage() {
    echo "Usage: $0 [--rebuild-whisper]" >&2
}

REBUILD_WHISPER=0
for arg in "$@"; do
    case "$arg" in
        --rebuild-whisper) REBUILD_WHISPER=1 ;;
        *) usage; exit 2 ;;
    esac
done

TMP=
trap '[ -z "$TMP" ] || rm -rf "$TMP"' EXIT

if ! grep -qx 'ID=pop' /etc/os-release 2>/dev/null; then
    echo "ERROR: this script is for pop-os only." >&2
    exit 1
fi

check_sha() {
    echo "$SHA256  $1" | sha256sum --check --status
}

install_appimage() {
    mkdir -p "$APP_DIR"
    if [ -f "$APP_DIR/$APPIMAGE" ] && check_sha "$APP_DIR/$APPIMAGE"; then
        echo "AppImage already installed."
        ln -sfn "$APPIMAGE" "$APP_LINK"
        return
    fi
    TMP=$(mktemp -d)
    local tmp=$TMP
    curl -fL --proto '=https' -o "$tmp/$APPIMAGE" "$URL"
    if ! check_sha "$tmp/$APPIMAGE"; then
        echo "ERROR: SHA-256 of the AppImage does not match the pinned value." >&2
        return 1
    fi
    install -m 755 "$tmp/$APPIMAGE" "$APP_DIR/$APPIMAGE"
    ln -sfn "$APPIMAGE" "$APP_LINK"
    echo "AppImage installed."
}

install_icon() {
    local dir
    dir=$(mktemp -d)
    (cd "$dir" && "$APP_DIR/$APPIMAGE" --appimage-extract "$ICON_REL" >/dev/null)
    mkdir -p "$ICON_DIR"
    install -m 644 "$dir/squashfs-root/$ICON_REL" "$ICON_DIR/opensky.png"
    rm -rf "$dir"
    echo "Icon installed."
}

set_focus_mode() {
    command -v gsettings >/dev/null || return 0
    local key='org.gnome.desktop.wm.preferences focus-new-windows'
    if [ "$(gsettings get $key)" != "'strict'" ]; then
        gsettings set $key 'strict'
        echo "Changed focus-new-windows to 'strict'."
        echo "Undo with: gsettings set $key 'smart'"
    fi
}

check_xdotool() {
    command -v xdotool >/dev/null || {
        echo "ERROR: xdotool is missing. Run: sudo apt install xdotool" >&2
        return 1
    }
}

setup_whisper() {
    local wdir=$HOME/.monstarx-studio/opensky/whisper-v1 model=ggml-base.bin
    [ -e "$wdir/use-small" ] && model=ggml-small.bin
    if [ "$REBUILD_WHISPER" = 0 ] && [ -e "$wdir/whisper-server" ] && [ -e "$wdir/models/$model" ]; then
        echo "Whisper already built."
        return
    fi
    if [ ! -d "$MONSTARX_DIR/.git" ]; then
        git clone https://github.com/saadkamal/monstarx-studio "$MONSTARX_DIR"
    fi
    # Node comes from nvm. No npm install is necessary.
    # shellcheck disable=SC1091
    [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh"
    command -v npm >/dev/null || { echo "ERROR: npm not found." >&2; return 1; }
    (cd "$MONSTARX_DIR" && npm run setup:opensky -- whisper)
}

install_files() {
    mkdir -p "$BIN_DIR" "$UNIT_DIR" "$DESKTOP_DIR"
    install -m 755 "$HERE/opensky-launch" "$BIN_DIR/opensky-launch"
    install -m 644 "$HERE/opensky-whisper.service" "$UNIT_DIR/opensky-whisper.service"
    # Use the full path: ~/.local/bin may not be on the session PATH.
    sed "s|^Exec=.*|Exec=$BIN_DIR/opensky-launch|" "$HERE/opensky.desktop" \
        >"$DESKTOP_DIR/opensky.desktop"
    systemctl --user daemon-reload
}

add_shortcuts() {
    command -v gsettings >/dev/null || { echo "gsettings missing: add shortcuts by hand."; return; }
    local base=org.gnome.settings-daemon.plugins.media-keys
    local path=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings
    local list
    list=$(gsettings get $base custom-keybindings)
    local id name cmd key
    for spec in "opensky-start|Opensky start|$BIN_DIR/opensky-launch|$START_KEY" \
                "opensky-stop|Opensky stop|$APP_LINK --stop|$STOP_KEY"; do
        IFS='|' read -r id name cmd key <<<"$spec"
        local p="$path/$id/"
        local schema="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$p"
        gsettings set "$schema" name "$name"
        gsettings set "$schema" command "$cmd"
        gsettings set "$schema" binding "$key"
        case "$list" in
            *"'$p'"*) ;;
            "@as []"|"[]") list="['$p']" ;;
            *) list="${list%]}, '$p']" ;;
        esac
    done
    gsettings set $base custom-keybindings "$list"
}

install_appimage
install_icon
check_xdotool
setup_whisper
install_files
add_shortcuts
set_focus_mode
echo "Done. Start with: opensky-launch"
