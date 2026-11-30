#!/bin/bash
# Builds dist/Nexus.dmg: the native SwiftUI app (desktop/native) on top of the local Nexus engine. Needs Xcode's command line tools.
# The app is signed ad hoc (no Apple notarization).
# Node.js: set NEXUS_NODE to a portable node binary (the official nodejs.org build, which the
# release workflow uses) and it is put inside the app, so people need nothing installed. Without
# it the app uses the Node.js installed on the Mac (22.13 or newer).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(node -p "require('./package.json').version")
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/dmg/Nexus.app"
RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RES" dist

NEXUS_STANDALONE=1 npx next build
rsync -a --exclude '.env*' --exclude '.git' --exclude '/dist' --exclude '/desktop' --exclude '/docs' --exclude '/tests' --exclude '/src' --exclude '/scripts' --exclude '/*.md' --exclude '/*.mjs' --exclude '/*.mts' --exclude '/*.ts' --exclude '/tsconfig*' --exclude '/*-lock.json' .next/standalone/ "$RES/server/"
mkdir -p "$RES/server/.next/static"
rsync -a .next/static/ "$RES/server/.next/static/"
rsync -a public/ "$RES/server/public/"
# Nexus runs the Skills CLI as a program, so its files are not found by tracing imports.
node desktop/copy-package.mjs skills "$RES/server"
cp desktop/boot.cjs "$RES/boot.cjs"
# The `nexus` terminal command (installed from the app menu).
cp bin/nexus.mjs "$RES/nexus.mjs"
if [ -n "${NEXUS_NODE:-}" ]; then
  # Only a self-contained binary can travel: Homebrew's node needs Homebrew's libraries.
  if otool -L "$NEXUS_NODE" | tail -n +2 | grep -v -E '^\s*(/usr/lib/|/System/)' | grep -q .; then
    echo "NEXUS_NODE links to libraries outside macOS, so it can't be bundled. Use the official build from nodejs.org." >&2; exit 1
  fi
  mkdir -p "$RES/node/bin"
  cp "$NEXUS_NODE" "$RES/node/bin/node"
  # The official binary is signed; it is re-signed with the app below, never stripped.
  "$RES/node/bin/node" -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a===22&&b>=13)?0:1)' || { echo "NEXUS_NODE must be Node 22.13 or newer." >&2; exit 1; }
  echo "Bundled Node $("$RES/node/bin/node" -v)."
fi
(cd "$RES/server" && node node_modules/skills/bin/cli.mjs --help >/dev/null) || { echo "The Skills CLI does not run from the app." >&2; exit 1; }
if find "$RES" -name '.env*' | grep -q .; then echo "Refusing to package a .env file." >&2; exit 1; fi

mkdir "$WORK/Nexus.iconset"
swiftc -O desktop/icon.swift -o "$WORK/icon"
"$WORK/icon" "$WORK/Nexus.iconset"
iconutil -c icns "$WORK/Nexus.iconset" -o "$RES/Nexus.icns"
swiftc -O -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx14.0" desktop/native/*.swift -o "$APP/Contents/MacOS/Nexus"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Nexus</string>
<key>CFBundleDisplayName</key><string>Nexus</string>
<key>CFBundleIdentifier</key><string>dev.nexus.local</string>
<key>CFBundleExecutable</key><string>Nexus</string>
<key>CFBundleIconFile</key><string>Nexus</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSMultipleInstancesProhibited</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
ln -s /Applications "$WORK/dmg/Applications"
mkdir "$WORK/dmg/.background"
swiftc -O desktop/background.swift -o "$WORK/background"
"$WORK/background" "$WORK/dmg/.background/install.tiff"

# Finder lays the window out once, on a writable copy; the layout travels inside the image.
if [ -d /Volumes/Nexus ]; then echo "Eject the Nexus disk image first." >&2; exit 1; fi
hdiutil create -quiet -volname Nexus -srcfolder "$WORK/dmg" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$WORK/rw.dmg"
if ! osascript <<'OSA'
with timeout of 40 seconds
  tell application "Finder"
    tell disk "Nexus"
      open
      set w to container window
      set current view of w to icon view
      set toolbar visible of w to false
      set statusbar visible of w to false
      set the bounds of w to {240, 140, 900, 568}
      set o to the icon view options of w
      set arrangement of o to not arranged
      set icon size of o to 104
      set text size of o to 13
      set background picture of o to file ".background:install.tiff"
      set position of item "Nexus.app" of w to {180, 200}
      set position of item "Applications" of w to {480, 200}
      update without registering applications
      delay 2
      close
    end tell
  end tell
end timeout
OSA
then echo "Finder could not lay out the window (allow Automation for your terminal). The image still works, without the design." >&2; fi
sync
sleep 2
hdiutil detach -quiet /Volumes/Nexus || { sleep 3; hdiutil detach -quiet -force /Volumes/Nexus; }
rm -f dist/Nexus.dmg
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -o dist/Nexus.dmg
ls -lh dist/Nexus.dmg
