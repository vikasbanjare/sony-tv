#!/bin/bash
# Checks a Mi Home light answers on the Wi-Fi with its key, using python-miio (a well-known open-source
# Xiaomi library), so we know whether the light accepts local control. Run mi-keys.sh first.
#   bash iphone/mi-test.sh
set -e
VENV="$HOME/xiaomi-keys/token_extractor/.venv"
[ -x "$VENV/bin/python" ] || { echo "Run  bash ~/sony-tv/iphone/mi-keys.sh  first."; exit 1; }
"$VENV/bin/pip" install -q --disable-pip-version-check python-miio
read -r -p "Light's IP address: " IP
read -r -s -p "Light's token (hidden while you paste): " TOKEN; echo
echo "== Is something at $IP? =="
ping -c 2 -t 3 "$IP" >/dev/null && echo "yes, it answers ping" || echo "NO answer to ping"
echo "== Asking the light with its key =="
"$VENV/bin/python" - "$IP" "$TOKEN" <<'PY'
import sys
from miio import Device
ip, token = sys.argv[1], sys.argv[2].strip().lower()
d = Device(ip, token, timeout=3)
try:
    print("hello:", d.send_handshake().header.value.device_id.hex() if hasattr(d, "send_handshake") else "ok")
except Exception as e:
    print("hello failed:", type(e).__name__, e)
try:
    print("power:", d.send("get_prop", ["power", "bright", "rgb"]))
    info = d.info()
    print("model:", info.model, "| firmware:", info.firmware_version)
    print("RESULT: the light works locally with this key.")
except Exception as e:
    print("RESULT: no answer with this key:", type(e).__name__, e)
PY
