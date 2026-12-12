#!/bin/bash
# Keeps TV Remote from expiring. An app signed with a free Apple ID stops opening after 7 days, so this
# has the Mac reinstall it on its own, about every 5 days, with the latest version from GitHub.
#
#   bash ~/sony-tv/iphone/auto-install.sh on     turn it on (once)
#   bash ~/sony-tv/iphone/auto-install.sh off    turn it off
#   bash ~/sony-tv/iphone/auto-install.sh now    reinstall right now, the same way the Mac will
#   bash ~/sony-tv/iphone/auto-install.sh        (what the Mac runs) reinstall only if it's due
#
# The Mac checks every day at 10:00 and whenever you log in (a check missed while it slept runs when it
# wakes). For it to work the Mac must be on, and the iPhone reachable: plugged in, or on the same Wi-Fi
# with "Connect via network" ticked once in Xcode → Window → Devices and Simulators (cable in that once).
# Progress goes to ~/sony-tv/iphone/auto.log; you get a Mac notification if it worked or not.
LABEL=com.petcat.tvremote.autoinstall
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
HERE="$(cd "$(dirname "$0")" && pwd)"
STAMP="$HERE/.last-install"
LOG="$HERE/auto.log"
DUE_DAYS=5
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

notify() { osascript -e "display notification \"$1\" with title \"TV Remote\"" >/dev/null 2>&1; }

case "$1" in
  on)
    mkdir -p "$HOME/Library/LaunchAgents"
    cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$HERE/auto-install.sh</string></array>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>10</integer><key>Minute</key><integer>7</integer></dict>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
EOF
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
    launchctl bootstrap "gui/$(id -u)" "$PLIST" && echo "On. The Mac will reinstall TV Remote about every $DUE_DAYS days. Log: $LOG"
    exit 0 ;;
  off)
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
    rm -f "$PLIST"
    echo "Off."
    exit 0 ;;
  now)
    rm -f "$STAMP" ;;
esac

# Due? (the last good install is older than DUE_DAYS)
if [ -f "$STAMP" ]; then
  age=$(( ( $(date +%s) - $(cat "$STAMP") ) / 86400 ))
  if [ "$age" -lt "$DUE_DAYS" ]; then
    echo "$(date): installed $age day(s) ago, nothing to do."
    exit 0
  fi
fi

echo "$(date): reinstalling."
cd "$HERE/.." || exit 1
# Your own ignore lines belong in .git/info/exclude (never touched by a pull); move any from .gitignore.
if ! git diff --quiet -- .gitignore; then
  git diff -U0 -- .gitignore | grep '^+[^+]' | cut -c2- >> .git/info/exclude
  git checkout -- .gitignore
fi
git pull --ff-only -q || echo "git pull failed, building what's here."
if bash "$HERE/install.sh" < /dev/null; then
  date +%s > "$STAMP"
  notify "Reinstalled. Good for another 7 days."
else
  notify "Couldn't reinstall: is the iPhone unlocked and on this Wi-Fi? Run: bash ~/sony-tv/iphone/auto-install.sh now"
  exit 1
fi
