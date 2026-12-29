#!/bin/bash
# Builds Juggle and puts it together as an app at the path given (install.sh, CI's download, release.sh).
# Usage: bash scripts/bundle.sh <path to Juggle.app>
#
# Read from the environment, all optional (release.sh sets them; a build from source needs none):
#   JUGGLE_VERSION       the version people see (CFBundleShortVersionString), default 0.1
#   JUGGLE_BUILD         the build number updates are compared by (CFBundleVersion), default the commit count
#   JUGGLE_UNIVERSAL=1   build for Apple silicon and Intel Macs in one app (else for this Mac only)
#   SPARKLE_FEED_URL and SPARKLE_PUBLIC_KEY
#                        where updates are published and the key they are signed with. Only with both does
#                        the app look for updates (Sources/Juggle/Updates.swift); without them it never
#                        connects anywhere and shows no update item.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?Usage: bash scripts/bundle.sh <path to Juggle.app>}"
BUNDLE_ID="io.github.francisziv.juggle"
VERSION="${JUGGLE_VERSION:-0.1}"
BUILD="${JUGGLE_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

if [ "${JUGGLE_UNIVERSAL:-}" = "1" ]; then
  ARCHES=(--arch arm64 --arch x86_64)
else
  ARCHES=()
fi
# The macOS 27 command-line tools may lack SwiftUIMacros. Allow selecting
# an installed earlier SDK without changing the machine's developer tools.
if [ -n "${JUGGLE_SDK:-}" ]; then
  ARCHES=(${ARCHES[@]+"${ARCHES[@]}"} --sdk "$JUGGLE_SDK" --build-system native)
fi
swift build -c release ${ARCHES[@]+"${ARCHES[@]}"}
BIN="$(swift build -c release ${ARCHES[@]+"${ARCHES[@]}"} --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
# (Put in place in one step: a copy written over the running app could take it down mid-save.)
cp "$BIN/Juggle" "$APP/Contents/MacOS/Juggle.new"
mv -f "$APP/Contents/MacOS/Juggle.new" "$APP/Contents/MacOS/Juggle"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# What the "Set Up Juggle" window installs, for a copy of Juggle that came without this folder: the Claude
# Code hook script, and the Chrome extension Chrome loads (from here, so an update of the app updates it).
cp scripts/sessions-hook.sh "$APP/Contents/Resources/sessions-hook.sh"
rm -rf "$APP/Contents/Resources/chrome-extension"
cp -R chrome-extension "$APP/Contents/Resources/chrome-extension"
# Sparkle, as built (ditto keeps the framework's links, which its signature covers), without its XPC
# services: only a sandboxed app uses them, and Juggle isn't sandboxed. That changes the framework, so it
# is signed again (for this Mac; release.sh signs it with the Developer ID).
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$FRAMEWORK"
ditto "$BIN/Sparkle.framework" "$FRAMEWORK"
rm -rf "$FRAMEWORK/XPCServices" "$FRAMEWORK/Versions/B/XPCServices"
codesign --force --sign - "$FRAMEWORK" >/dev/null 2>&1 || true

UPDATES=""
if [ -n "${SPARKLE_FEED_URL:-}" ] && [ -n "${SPARKLE_PUBLIC_KEY:-}" ]; then
  UPDATES="  <key>SUFeedURL</key><string>$SPARKLE_FEED_URL</string>
  <key>SUPublicEDKey</key><string>$SPARKLE_PUBLIC_KEY</string>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Juggle</string>
  <key>CFBundleDisplayName</key><string>Juggle</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Juggle</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Juggle brings the right Chrome tab, terminal tab or Claude window to the front when you click a session.</string>
$UPDATES
</dict>
</plist>
PLIST
# Signed for this Mac only ("ad hoc"); release.sh signs it again with a Developer ID when there is one.
# (Sparkle comes signed by its makers; the app's own signature is made around it.)
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
touch "$APP" # so Finder and System Settings pick up the icon
