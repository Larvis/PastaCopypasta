#!/bin/bash
# Сборка PastaCopypasta.app и установочного PastaCopypasta-<версия>.dmg в dist/.
# Использование: ./scripts/build-app.sh [native|universal]
set -euo pipefail

cd "$(dirname "$0")/.."

name="PastaCopypasta"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
build="$PWD/.build"
app="$PWD/dist/$name.app"
dmg="$PWD/dist/$name-$version.dmg"

rm -rf "$app" "$dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$build/module-cache"
sdk="$(xcrun --sdk macosx --show-sdk-path)"

build_for() {
    xcrun --sdk macosx swiftc -swift-version 5 -O \
        -sdk "$sdk" -target "$1-apple-macosx13.0" \
        -module-cache-path "$build/module-cache" \
        Sources/$name/*.swift -o "$2"
}

case "${1:-native}" in
    native)
        build_for "$(uname -m)" "$app/Contents/MacOS/$name"
        ;;
    universal)
        build_for arm64 "$build/$name-arm64"
        build_for x86_64 "$build/$name-x86_64"
        lipo -create "$build/$name-arm64" "$build/$name-x86_64" -output "$app/Contents/MacOS/$name"
        ;;
    *)
        echo "Usage: $0 [native|universal]" >&2
        exit 2
        ;;
esac

# Значок: Resources/AppIcon.png (1024×1024) → AppIcon.icns
iconset="$build/AppIcon.iconset"
rm -rf "$iconset" && mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z $size $size Resources/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$build/AppIcon.icns"
install -m 644 "$build/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"

# Подпись: PASTA_SIGNING_IDENTITY, иначе имя из .signing-identity (локальный файл, не в git), иначе ad-hoc.
# С постоянным сертификатом macOS не сбрасывает «Универсальный доступ» после каждой пересборки.
identity="${PASTA_SIGNING_IDENTITY:-}"
[ -z "$identity" ] && [ -f .signing-identity ] && identity="$(head -n 1 .signing-identity)"
codesign --force --sign "${identity:--}" "$app"
codesign --verify --strict "$app"

# DMG: приложение, ярлык «Программы» и значок тома.
stage="$build/dmg"
rm -rf "$stage" && mkdir -p "$stage"
ditto "$app" "$stage/$name.app"
ln -s /Applications "$stage/Applications"
cp "$build/AppIcon.icns" "$stage/.VolumeIcon.icns"
SetFile -c icnC "$stage/.VolumeIcon.icns"
# Флаг «свой значок» у корня тома ставится только на смонтированном записываемом образе.
rw="$build/$name-rw.dmg"
rm -f "$rw"
hdiutil create -quiet -volname "$name" -srcfolder "$stage" -fs HFS+ -format UDRW "$rw"
mnt="$(hdiutil attach -nobrowse -noautoopen "$rw" | awk -F'\t' '/\/Volumes\//{print $NF}')"
SetFile -a C "$mnt"
hdiutil detach -quiet "$mnt"
hdiutil convert -quiet "$rw" -format UDZO -o "$dmg"
rm -f "$rw"
# Значок самого файла .dmg в Finder (хранится в метаданных файла, при скачивании из сети теряется).
osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSWorkspace.sharedWorkspace.setIconForFileOptions(\$.NSImage.alloc.initWithContentsOfFile('$build/AppIcon.icns'), '$dmg', 0)" >/dev/null

echo "$app"
echo "$dmg"
