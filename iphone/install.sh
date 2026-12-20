#!/bin/bash
# Builds TV Remote and puts it on the iPhone plugged into this Mac. Run from anywhere:
#   bash ~/sony-tv/iphone/install.sh
#   NO_WIDGETS=1 bash ~/sony-tv/iphone/install.sh    the app without its widgets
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
if [ "$NO_WIDGETS" = 1 ]; then
  # The app on its own, without the widgets (for when Apple won't sign the widget part yet).
  awk '/^  # Home Screen and Lock Screen widgets/{exit} /^    dependencies:/{skip=2} skip>0{skip--; next} {print}' \
    project.yml > project-app.yml
  xcodegen --quiet --spec project-app.yml || fail "xcodegen failed."
  rm -f project-app.yml
  echo "TVRemote.xcodeproj made (without widgets)."
else
  xcodegen --quiet || fail "xcodegen failed."
  echo "TVRemote.xcodeproj made."
fi

step "3. Your Apple ID (signing team)"
# TEAM=XXXXXXXXXX bash iphone/install.sh picks the team by hand.
[ -n "$TEAM" ] || TEAM=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null \
  | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1)
[ -n "$TEAM" ] || TEAM=$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null \
  | sed -n 's/.*teamID = "*\([A-Z0-9]\{10\}\)"*;.*/\1/p' | head -1)
[ -n "$TEAM" ] || TEAM=$(defaults read com.apple.dt.Xcode IDEProvisioningTeams 2>/dev/null \
  | sed -n 's/.*teamID = "*\([A-Z0-9]\{10\}\)"*;.*/\1/p' | head -1)
# Newer Xcode versions keep the team under other names: take any teamID Xcode has saved.
[ -n "$TEAM" ] || TEAM=$(defaults read com.apple.dt.Xcode 2>/dev/null \
  | sed -n 's/.*[tT]eamI[dD] = "*\([A-Z0-9]\{10\}\)"*;.*/\1/p' | head -1)
# A profile Xcode already made for this Mac also names the team.
[ -n "$TEAM" ] || for f in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"/*.mobileprovision \
    "$HOME/Library/MobileDevice/Provisioning Profiles"/*.mobileprovision; do
  [ -f "$f" ] || continue
  TEAM=$(security cms -D -i "$f" 2>/dev/null | plutil -extract TeamIdentifier.0 raw - 2>/dev/null) && [ -n "$TEAM" ] && break
done
[ -n "$TEAM" ] || [ ! -f .team ] || TEAM=$(cat .team)
[ -n "$TEAM" ] || fail "Xcode hasn't made a signing certificate yet. In Xcode: Settings → Accounts → your Apple ID → Manage Certificates → + → Apple Development. Then run this again."
echo "$TEAM" > .team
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
if [ $code -ne 0 ] && grep -q "TVRemoteWidgets" build.log && [ "$NO_WIDGETS" != 1 ]; then
  echo "Only the widgets couldn't be signed. To install the app without them for now:"
  echo "  NO_WIDGETS=1 bash ~/sony-tv/iphone/install.sh"
fi
[ $code -eq 0 ] || fail "The build failed (full log: ~/sony-tv/iphone/build.log). Paste the lines above to Claude."
APP=build/Build/Products/Debug-iphoneos/TVRemote.app
[ -d "$APP" ] || fail "Built, but $APP is missing."

step "6. Installing on the iPhone"
xcrun devicectl device install app --device "$UDID" "$APP" 2>&1 | tail -5 || fail "Install failed. If it mentions Developer Mode: iPhone → Settings → Privacy & Security → Developer Mode → On, restart, run again."
xcrun devicectl device process launch --device "$UDID" com.petcat.tvremote 2>&1 | tail -3 \
  || echo "Installed. If it won't open: iPhone → Settings → General → VPN & Device Management → your Apple ID → Trust."

date +%s > .last-install   # for auto-install.sh: counts the 7 days from here
printf '\nDONE: "TV Remote" is on your iPhone home screen.\n'
[ -f "$HOME/Library/LaunchAgents/com.petcat.tvremote.autoinstall.plist" ] \
  || echo "Tip: so it never expires, let the Mac reinstall it by itself: bash ~/sony-tv/iphone/auto-install.sh on"
