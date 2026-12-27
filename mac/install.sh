#!/bin/bash
# Installs the Mac helper for the iPhone app's Mac tab: builds it, starts it now and at every login,
# and prints the pairing code to type into the app.  Run:  bash ~/sony-tv/mac/install.sh
set -e
cd "$(dirname "$0")"
DIR="$HOME/Library/Application Support/TVRemoteMac"
BIN="$DIR/tvremote-mac"
PLIST="$HOME/Library/LaunchAgents/com.petcat.tvremote-mac.plist"
mkdir -p "$DIR" "$HOME/Library/LaunchAgents"

# Rebuilt only when the code changed: each new build has to be allowed in Accessibility again.
SUM=$(shasum TVRemoteMac.swift | cut -d' ' -f1)
if [ ! -x "$BIN" ] || [ "$(cat "$DIR/source.sum" 2>/dev/null)" != "$SUM" ]; then
  echo "Building the helper…"
  swiftc -O TVRemoteMac.swift -o "$BIN"
  codesign -s - -f --identifier com.petcat.tvremote-mac "$BIN" >/dev/null 2>&1 || true
  echo "$SUM" > "$DIR/source.sum"
  NEW=1
fi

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
  echo "One more step: System Settings → Privacy & Security → Accessibility → turn on \"tvremote-mac\"."
  echo "(If it isn't listed, press +, then Cmd+Shift+G and paste: $BIN)"
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
fi
