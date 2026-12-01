#!/usr/bin/env bash
# Builds build/Tente.app (ad-hoc signed) and dist/Tente.dmg.
# Needs Xcode 26 (or its command line tools) and cmake.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# On failure, surface the end of the log as a GitHub annotation.
exec > >(tee build/full.log) 2>&1
on_error() {
  local tail_text
  tail_text=$(grep -v '^::' build/full.log | tail -25 | sed -e 's/%/%25/g' | awk '{printf "%s%%0A", $0}')
  echo "::error title=build.sh failed at line $1::${tail_text}"
}
trap 'on_error $LINENO' ERR

ADAPTER_REPO="https://github.com/ungive/mediaremote-adapter"
ADAPTER_COMMIT="9e9dcbe4f05e322a35e818c256b3e960c3a74f28"

# 1. MediaRemoteAdapter: reads now playing info through /usr/bin/perl, which
#    is still allowed to use MediaRemote on macOS 15.4 and later.
if [ ! -d build/adapter/MediaRemoteAdapter.framework ]; then
  rm -rf build/adapter-src && mkdir -p build
  git clone --quiet "$ADAPTER_REPO" build/adapter-src
  git -C build/adapter-src checkout --quiet "$ADAPTER_COMMIT"
  cmake -S build/adapter-src -B build/adapter-build -DCMAKE_BUILD_TYPE=Release >/dev/null
  cmake --build build/adapter-build --config Release >/dev/null
  mkdir -p build/adapter
  cp -R build/adapter-build/MediaRemoteAdapter.framework build/adapter/
  cp build/adapter-src/bin/mediaremote-adapter.pl build/adapter/
fi

# 2. The app. Compiler errors are echoed as GitHub annotations too.
set +e
swift build -c release --arch arm64 --product Tente 2>&1 | tee build/swift.log
STATUS=${PIPESTATUS[0]}
set -e
if [ "$STATUS" -ne 0 ]; then
  grep -E '^/.*:[0-9]+:[0-9]+: error: ' build/swift.log | sort -u | head -60 | \
    sed -E 's#^.*/(Sources/[^:]+):([0-9]+):([0-9]+): error: (.*)$#::error file=\1,line=\2,col=\3::\4#'
  exit "$STATUS"
fi
BIN="$(swift build -c release --arch arm64 --show-bin-path)"

APP="build/Tente.app"
rm -rf "$APP" dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
cp "$BIN/Tente" "$APP/Contents/MacOS/Tente"
cp Resources/Info.plist "$APP/Contents/Info.plist"
echo -n "APPL????" > "$APP/Contents/PkgInfo"
cp -R build/adapter/MediaRemoteAdapter.framework "$APP/Contents/Resources/"
cp build/adapter/mediaremote-adapter.pl "$APP/Contents/Resources/"

# 3. The liquid-glass shader.
xcrun -sdk macosx metal -c Shaders/Glass.metal -o build/Glass.air
xcrun -sdk macosx metallib build/Glass.air -o "$APP/Contents/Resources/Glass.metallib"

# 4. Icon, drawn by a small script so nothing third-party is shipped.
swift Scripts/make-icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# 5. Ad-hoc signature, inside out.
codesign --force --sign - "$APP/Contents/Resources/MediaRemoteAdapter.framework"
codesign --force --sign - --identifier com.parobita.tente "$APP"
codesign --verify --strict --verbose=2 "$APP"

STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Tente" -srcfolder "$STAGE" -fs HFS+ -format UDZO -quiet dist/Tente.dmg
echo "built $APP and dist/Tente.dmg"
