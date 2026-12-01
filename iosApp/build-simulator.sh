#!/bin/bash
set -euo pipefail
APP_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen" >&2; exit 1; }
xcode-select -p >/dev/null
if [ -z "${JAVA_HOME:-}" ]; then
 if command -v brew >/dev/null && [ -d "$(brew --prefix openjdk@21 2>/dev/null)/libexec/openjdk.jdk/Contents/Home" ]; then
  export JAVA_HOME="$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home"
 else
  export JAVA_HOME=$(/usr/libexec/java_home -v 21)
 fi
fi
export PATH="$JAVA_HOME/bin:$PATH"
cd "$APP_DIR"
xcodegen generate --spec project.yml
xcodebuild -project BiliMusic.xcodeproj -scheme BiliMusic \
 -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
 -derivedDataPath build "ARCHS=$(uname -m)" CODE_SIGNING_ALLOWED=NO build
printf 'Simulator app: %s\n' "$APP_DIR/build/Build/Products/Debug-iphonesimulator/BiliMusic.app"
