#!/bin/sh
# Stops the TV's screensaver (Google TV's "ambient mode"), or brings it back.
#
#   sh screensaver.sh <TV_IP>            turn the screensaver off
#   sh screensaver.sh <TV_IP> on         bring it back, starting after 5 minutes
#   sh screensaver.sh <TV_IP> on 15      ...or after this many minutes
#   sh screensaver.sh <TV_IP> status     show the TV's current settings
#
# Off means two things, because Android does one or the other when nobody has touched the remote
# for a while: the screensaver is switched off, and the wait before the TV would otherwise turn
# its screen off instead is set to "never". The TV's own power-off timer (Settings > System >
# Power and energy) is left alone, so it still goes to sleep by itself if you set that.
#
# Mind an OLED TV: with no screensaver, a still picture left on for hours can leave a mark.
set -e
cd "$(dirname "$0")"

TARGET="$1"; WHAT="${2:-off}"; MINUTES="${3:-5}"
[ -n "$TARGET" ] || { echo "Usage: sh screensaver.sh <TV_IP> [off|on [minutes]|status]" >&2; exit 1; }
command -v adb >/dev/null 2>&1 || {
  echo "adb is missing. Install it first:" >&2
  echo "  Mac:     brew install android-platform-tools" >&2
  echo "  Windows: https://developer.android.com/tools/releases/platform-tools" >&2
  exit 1; }

case "$TARGET" in
  *.*.*.*:*) TV=$TARGET ;;
  *.*.*.*)   TV=$TARGET:5555 ;;
  *)         TV=$TARGET ;;
esac
case "$TV" in *:*) adb connect "$TV" >/dev/null || true ;; esac
state=$(adb -s "$TV" get-state 2>&1 || true)
case "$state" in
  device) ;;
  *unauthorized*) echo "Your TV is asking \"Allow debugging?\". Press Allow (tick \"Always allow\"), then run this again." >&2; exit 1 ;;
  *) echo "Can't reach $TV. Check the TV is on, on the same Wi-Fi, and has USB/network debugging turned on." >&2; exit 1 ;;
esac

get() { adb -s "$TV" shell settings get "$1" "$2" 2>/dev/null | tr -d '\r'; }
show() {
  echo "  screensaver switched on:      $(get secure screensaver_enabled)   (1 yes, 0 no)"
  echo "  starts after (milliseconds):  $(get system screen_off_timeout)"
  echo "  TV sleeps after (ms):         $(get secure sleep_timeout)   (-1 or null: its own default)"
}

NEVER=2147483647
case "$WHAT" in
  status)
    show ;;
  off)
    echo "Before:"; show
    adb -s "$TV" shell settings put secure screensaver_enabled 0
    adb -s "$TV" shell settings put secure screensaver_activate_on_sleep 0
    adb -s "$TV" shell settings put system screen_off_timeout $NEVER
    echo "The screensaver is off. 'sh screensaver.sh $TARGET on' brings it back." ;;
  on)
    case "$MINUTES" in ''|*[!0-9]*) echo "Minutes must be a number, like 5 or 15." >&2; exit 1 ;; esac
    [ "$MINUTES" -ge 1 ] || { echo "Minutes must be 1 or more." >&2; exit 1; }
    adb -s "$TV" shell settings put secure screensaver_enabled 1
    adb -s "$TV" shell settings put secure screensaver_activate_on_sleep 1
    adb -s "$TV" shell settings put system screen_off_timeout $((MINUTES * 60000))
    echo "The screensaver is back, starting after $MINUTES minutes." ;;
  *)
    echo "Usage: sh screensaver.sh <TV_IP> [off|on [minutes]|status]" >&2; exit 1 ;;
esac
