#!/bin/bash
# Installs the Mac helper for the iPhone app's Mac tab as a small app (~/Applications/TV Remote Helper.app),
# starts it now and at every login, and prints the pairing code to type into the app.
# Run:  bash ~/sony-tv/mac/install.sh
set -e
cd "$(dirname "$0")"
DIR="$HOME/Library/Application Support/TVRemoteMac"
APP="$HOME/Applications/TV Remote Helper.app"
BIN="$APP/Contents/MacOS/tvremote-mac"
PLIST="$HOME/Library/LaunchAgents/com.petcat.tvremote-mac.plist"
mkdir -p "$DIR" "$HOME/Library/LaunchAgents" "$APP/Contents/MacOS"

# Rebuilt only when the code changed: each new build has to be allowed in Accessibility again.
SUM=$(shasum TVRemoteMac.swift | cut -d' ' -f1)
if [ ! -x "$BIN" ] || [ "$(cat "$DIR/source.sum" 2>/dev/null)" != "$SUM" ]; then
  echo "Building the helper…"
  swiftc -O TVRemoteMac.swift -o "$BIN"
  cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.petcat.tvremote-mac</string>
  <key>CFBundleName</key><string>TV Remote Helper</string>
  <key>CFBundleExecutable</key><string>tvremote-mac</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Shows what Music or Spotify is playing on your iPhone, with play and skip.</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
EOF
  codesign -s - -f --deep "$APP" >/dev/null 2>&1 || true
  echo "$SUM" > "$DIR/source.sum"
  NEW=1
fi

# Signed with your Apple Development certificate (the one Xcode uses for the iPhone app), macOS keeps the
# helper's permissions across rebuilds. Done whenever it isn't signed that way yet, rebuilt or not.
if codesign -dv "$APP" 2>&1 | grep -q "Signature=adhoc"; then
  if codesign -s "${SIGN:-Apple Development}" -f --deep "$APP"; then
    echo "Signed with your Apple Development certificate."
    NEW=1
  else
    codesign -s - -f --deep "$APP" >/dev/null 2>&1 || true
    echo "Couldn't sign with an Apple Development certificate (see the error above): signed ad-hoc."
  fi
fi
# The old helper outside an app, from before.
rm -f "$DIR/tvremote-mac"

# The pairing code is made here, before the helper starts, so both use the same one.
CODE=$("$BIN" --code)

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.petcat.tvremote-mac</string>
  <key>ProgramArguments</key><array><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$DIR/log.txt</string>
  <key>StandardErrorPath</key><string>$DIR/log.txt</string>
</dict></plist>
EOF
launchctl bootout "gui/$(id -u)/com.petcat.tvremote-mac" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo
echo "Mac helper is running (and starts at login)."
echo "Pairing code for the app's Mac tab:  $CODE"
if [ -n "$NEW" ]; then
  echo
  echo "One more step: System Settings → Privacy & Security → System & App Protection Override (Accessibility before macOS 27.3) → + → TV Remote Helper, and turn it on."
  echo "(If it isn't listed, press +, choose Applications in your home folder, then TV Remote Helper.)"
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
fi
