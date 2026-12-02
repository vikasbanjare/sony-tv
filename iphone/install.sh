#!/bin/bash
# Builds TV Remote and puts it on the iPhone plugged into this Mac. Run from anywhere:
#   bash ~/sony-tv/iphone/install.sh
# Needs Xcode (App Store), your Apple ID added once in Xcode → Settings → Accounts, and the iPhone
# plugged in, unlocked, with Developer Mode on (Settings → Privacy & Security → Developer Mode).
set -o pipefail
cd "$(dirname "$0")" || exit 1
step() { printf '\n== %s ==\n' "$1"; }
fail() { printf '\nSTOPPED: %s\n' "$1"; exit 1; }

step "1. Xcode"
[ -d /Applications/Xcode.app ] || fail "Xcode isn't installed. Get it from the Mac App Store, open it once, then run this again."
xcode-select -p 2>/dev/null | grep -q Xcode.app || sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
xcodebuild -version | head -1

step "2. Project"
command -v xcodegen >/dev/null || brew install xcodegen || fail "Couldn't install xcodegen (brew install xcodegen)."
xcodegen --quiet || fail "xcodegen failed."
echo "TVRemote.xcodeproj made."

step "3. Your Apple ID (signing team)"
TEAM=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null \
  | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1)
[ -n "$TEAM" ] || TEAM=$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null \
  | sed -n 's/.*teamID = "*\([A-Z0-9]\{10\}\)"*;.*/\1/p' | head -1)
[ -n "$TEAM" ] || TEAM=$(defaults read com.apple.dt.Xcode IDEProvisioningTeams 2>/dev/null \
  | sed -n 's/.*teamID = "*\([A-Z0-9]\{10\}\)"*;.*/\1/p' | head -1)
[ -n "$TEAM" ] || fail "No Apple ID in Xcode yet. Open Xcode → Settings → Accounts → + → Apple ID, sign in, then run this again."
echo "Team: $TEAM"

step "4. iPhone"
LINE=$(xcrun xctrace list devices 2>&1 | sed -n '/== Devices ==/,/== Simulators ==/p' | grep -i -E 'iphone' | grep -v -i simulator | head -1)
UDID=$(printf '%s' "$LINE" | sed -E 's/.*\(([0-9A-Fa-f-]{20,})\)[[:space:]]*$/\1/')
[ -n "$LINE" ] && [ "$UDID" != "$LINE" ] || fail "No iPhone found. Plug it in with a cable, unlock it, tap Trust on the iPhone, then run this again."
echo "$LINE"

step "5. Building (a minute or two)"
xcodebuild -project TVRemote.xcodeproj -scheme TVRemote -configuration Debug -destination "id=$UDID" \
  -derivedDataPath build -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic build \
  > build.log 2>&1
code=$?
grep -E "error:|BUILD (SUCCEEDED|FAILED)|Developer Mode|not registered|provisioning" build.log | sort -u | head -25
[ $code -eq 0 ] || fail "The build failed (full log: ~/sony-tv/iphone/build.log). Paste the lines above to Claude."
APP=build/Build/Products/Debug-iphoneos/TVRemote.app
[ -d "$APP" ] || fail "Built, but $APP is missing."

step "6. Installing on the iPhone"
xcrun devicectl device install app --device "$UDID" "$APP" 2>&1 | tail -5 || fail "Install failed. If it mentions Developer Mode: iPhone → Settings → Privacy & Security → Developer Mode → On, restart, run again."
xcrun devicectl device process launch --device "$UDID" com.petcat.tvremote 2>&1 | tail -3 \
  || echo "Installed. If it won't open: iPhone → Settings → General → VPN & Device Management → your Apple ID → Trust."

printf '\nDONE: "TV Remote" is on your iPhone home screen.\n'
