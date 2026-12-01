#!/bin/sh
set -eu
APP_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
fail() {
 printf '%s\n' "$1" >&2
 if command -v notify-send >/dev/null 2>&1; then notify-send "BiliMusic" "$1" || true; fi
 exit 1
}
if [ -n "${BILIMUSIC_JAVA:-}" ]; then
 java_bin=$BILIMUSIC_JAVA
elif [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ]; then
 java_bin=$JAVA_HOME/bin/java
else
 java_bin=$(command -v java || true)
fi
[ -n "$java_bin" ] && [ -x "$java_bin" ] || fail "Install Java 17 or newer (Ubuntu: sudo apt install openjdk-17-jre)."
version=$("$java_bin" -version 2>&1 | sed -n '1s/^[^0-9]*\([0-9][0-9]*\).*/\1/p')
[ -n "$version" ] && [ "$version" -ge 17 ] || fail "BiliMusic requires Java 17 or newer."
if [ -z "${BILIMUSIC_FFMPEG:-}" ]; then
 command -v ffmpeg >/dev/null 2>&1 || fail "Install FFmpeg (Ubuntu: sudo apt install ffmpeg)."
else
 [ -x "$BILIMUSIC_FFMPEG" ] || fail "BILIMUSIC_FFMPEG must point to an executable FFmpeg."
fi
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || fail "Start BiliMusic inside a graphical desktop session."
[ -d "$APP_DIR/lib" ] || fail "Missing lib folder. Extract the complete archive before running."
exec "$java_bin" -Djava.net.useSystemProxies=true "-Dbilimusic.data=${BILIMUSIC_DATA_DIR:-$HOME/.bilimusic}" -cp "$APP_DIR/lib/*" dev.bilimusic.desktop.MainKt "$@"
