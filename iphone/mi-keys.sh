#!/bin/bash
# Shows the keys ("tokens") of your Mi Home lights, so the TV Remote app can control them over your
# Wi-Fi. Uses the open-source Xiaomi-cloud-tokens-extractor
# (github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor), which signs in to your Xiaomi account.
# Choose the QR code sign-in and scan it with the Mi Home app, so you never type your password here.
# Nothing is changed on your lights or in your account; it only reads the list of your devices.
#   bash iphone/mi-keys.sh
set -e
DIR="$HOME/xiaomi-keys"
mkdir -p "$DIR"
cd "$DIR"
if [ ! -f token_extractor/token_extractor.py ]; then
  echo "Downloading the key tool…"
  curl -fsSL -o token_extractor.zip \
    https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor/releases/latest/download/token_extractor.zip
  unzip -oq token_extractor.zip
fi
cd token_extractor
[ -d .venv ] || python3 -m venv .venv
.venv/bin/pip install -q --disable-pip-version-check -r requirements.txt
echo
echo "Sign in: pick the QR code option and scan it with the Mi Home app (Profile → scan icon)."
echo "Server region: type  in  (India), or just press Return to check every region."
echo "Then look for your bulbs in the list: note each one's IP and TOKEN."
echo
.venv/bin/python token_extractor.py
