#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

configuration="${1:-release}"
if [[ "$configuration" != release && "$configuration" != debug ]]; then
  printf 'Usage: %s [release|debug]\n' "$0" >&2
  exit 2
fi

if (( $# > 0 )); then shift; fi
swift build --configuration "$configuration" "$@"
bin_dir="$(swift build --configuration "$configuration" --show-bin-path "$@")"
app="$PWD/dist/VoiceNotes.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_dir/VoiceNotes" "$app/Contents/MacOS/VoiceNotes"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign "${VOICENOTES_SIGNING_IDENTITY:--}" --options runtime \
  --entitlements Resources/VoiceNotes.entitlements "$app"
/usr/bin/codesign --verify --strict "$app"
printf 'Built %s\n' "$app"
