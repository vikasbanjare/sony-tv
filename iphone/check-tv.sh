#!/bin/bash
# Checks the TV side of the iPhone remote: is the TV reachable, which home screen version is on it,
# is the app helper running and listening. Usage: bash iphone/check-tv.sh [TV_IP]
T=${1:-192.168.1.50}
echo "== TV at $T =="
nc -z -G 2 "$T" 20060 >/dev/null 2>&1 && echo "Simple IP control: listening (buttons work)" || echo "Simple IP control: NOT answering (TV off, wrong address, or the setting is off)"
nc -z -G 2 "$T" 8642 >/dev/null 2>&1 && echo "App helper: listening (app tiles work)" || echo "App helper: NOT answering"
adb connect "$T:5555" >/dev/null 2>&1
if [ "$(adb -s "$T:5555" get-state 2>/dev/null)" = device ]; then
  echo "Home screen version: $(adb -s "$T:5555" shell dumpsys package com.ansub.tvhome | tr -d '\r' | sed -n 's/.*versionName=//p' | head -1) (needs 1.5.0-remote)"
  adb -s "$T:5555" shell dumpsys activity services com.ansub.tvhome/.RemoteService | tr -d '\r' | grep -q ServiceRecord \
    && echo "Helper service: running" || echo "Helper service: not running"
  echo "Home button opens: $(adb -s "$T:5555" shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tr -d '\r' | tail -1)"
else
  echo "adb can't reach the TV at $T (needed to update the home screen)."
fi
