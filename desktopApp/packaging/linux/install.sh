#!/bin/sh
set -eu
APP_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/BiliMusic"
DESKTOP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$INSTALL_DIR/lib" "$DESKTOP_DIR"
if [ "$APP_DIR" != "$INSTALL_DIR" ]; then
 cp "$APP_DIR/bilimusic.sh" "$INSTALL_DIR/bilimusic.sh"
 cp "$APP_DIR/BiliMusic.png" "$INSTALL_DIR/BiliMusic.png"
 cp "$APP_DIR/lib/"*.jar "$INSTALL_DIR/lib/"
fi
chmod +x "$INSTALL_DIR/bilimusic.sh"
# Escape desktop-entry quoted arguments, including literal percent signs.
launcher=$(printf '%s' "$INSTALL_DIR/bilimusic.sh" | sed 's/\\/\\\\/g; s/"/\\"/g; s/[$`]/\\&/g; s/%/%%/g')
cat > "$DESKTOP_DIR/dev.bilimusic.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=BiliMusic
Name[zh_CN]=B站音乐播放器
Exec="$launcher"
Icon=$INSTALL_DIR/BiliMusic.png
Terminal=false
Categories=AudioVideo;Audio;Player;
StartupNotify=true
EOF
printf 'Installed. Search for BiliMusic in your applications menu.\n'
