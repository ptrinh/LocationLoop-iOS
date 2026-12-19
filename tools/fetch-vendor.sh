#!/usr/bin/env bash
# Fetches IDevice.xcframework (https://github.com/jkcoxson/idevice, MIT) into Frameworks/,
# verified against a pinned SHA-256. Run again to check an existing download.
# Usage: tools/fetch-vendor.sh
set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." >/dev/null && pwd)"
VERSION="v0.1.68"
SHA="c9eccdd1942de756d746a2569d93302774ab0eff1cff314ec8118f768b3d8dc7"
URL="https://github.com/jkcoxson/idevice/releases/download/$VERSION/idevice-xcframework-$VERSION.zip"
VENDOR="$ROOT/vendor"
ZIP="$VENDOR/idevice-xcframework-$VERSION.zip"
TARGET="$ROOT/Frameworks/IDevice.xcframework"

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

mkdir -p "$VENDOR"
if [ ! -f "$ZIP" ] || [ "$(sha "$ZIP")" != "$SHA" ]; then
  rm -f "$ZIP"
  tmp="$(mktemp "$VENDOR/.fetch.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o "$tmp" "$URL"
  actual="$(sha "$tmp")"
  if [ "$actual" != "$SHA" ]; then
    echo "checksum mismatch for $(basename "$ZIP"): expected $SHA, got $actual" >&2
    exit 1
  fi
  mv "$tmp" "$ZIP"
  trap - EXIT
  echo "fetched   $(basename "$ZIP")"
else
  echo "ok        $(basename "$ZIP")"
fi

# Unpacked from the verified archive every time, so a changed copy is never built against.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
unzip -q "$ZIP" -d "$work"
[ -d "$work/swift/IDevice.xcframework" ] || { echo "archive has no swift/IDevice.xcframework" >&2; exit 1; }
rm -rf "$TARGET"
mkdir -p "$(dirname "$TARGET")"
mv "$work/swift/IDevice.xcframework" "$TARGET"
echo "unpacked  Frameworks/IDevice.xcframework"
