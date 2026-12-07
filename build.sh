#!/bin/sh
# Builds both apps into out/:
#   out/tvhome.apk   the home screen with the clock, the sky and the cat (install.sh)
#   out/petcat.apk   just the cat, over the TV's own home screen (cat.sh)
#   out/skip.apk     presses Skip Intro / Skip Recap / Next Episode for you (skip.sh)
# Needs Java 17 and the Android SDK (platform 34, build-tools 34).
#   macOS:  brew install openjdk@17 && brew install --cask android-commandlinetools
#           sdkmanager "platforms;android-34" "build-tools;34.0.0"
# Use a different app list with: APPS=my-apps.txt sh build.sh
set -e
cd "$(dirname "$0")"

[ -n "$JAVA_HOME" ] || for j in /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk@17 /usr/lib/jvm/java-17-openjdk-amd64; do [ -d "$j" ] && JAVA_HOME=$j && break; done
[ -n "$JAVA_HOME" ] && export PATH="$JAVA_HOME/bin:$PATH"
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[ -n "$SDK" ] || for d in /opt/homebrew/share/android-commandlinetools "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do [ -d "$d" ] && SDK=$d && break; done
BT=$SDK/build-tools/34.0.0; JAR=$SDK/platforms/android-34/android.jar
[ -f "$JAR" ] && [ -d "$BT" ] || { echo "Android SDK not found. Set ANDROID_HOME, and install platforms;android-34 and build-tools;34.0.0." >&2; exit 1; }

rm -rf out; mkdir -p out/gen/com/ansub/tvhome

# Turn the app list into Apps.java.
{
  echo "package com.ansub.tvhome;"
  echo "final class Apps { static final String[] LIST = {"
  grep -v '^[[:space:]]*#' "${APPS:-apps.txt}" | tr -d ' \t\r' | grep -v '^$' | sed 's/.*/    "&",/'
  echo "}; }"
} > out/gen/com/ansub/tvhome/Apps.java

# A signing key is made on first build. Keep key.jks: updates must be signed with the same key.
# (Releases are signed with their own key: set KEYSTORE and KEYSTORE_PASS.)
KS=${KEYSTORE:-key.jks}; PASS=${KEYSTORE_PASS:-tvhome123}
[ -f "$KS" ] || keytool -genkeypair -keystore "$KS" -storepass "$PASS" -keypass "$PASS" -alias tvhome \
  -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=tvhome" >/dev/null 2>&1

# build <name> <manifest> <java files...>   (RES=<dir> adds compiled resources, ASSETS=<dir> adds files)
build() {
  name=$1; manifest=$2; shift 2
  w=out/$name; rm -rf "$w"; mkdir -p "$w/classes" "$w/dex"
  res=
  if [ -n "$RES" ]; then "$BT/aapt2" compile --dir "$RES" -o "$w/res.zip"; res=$w/res.zip; fi
  assets=
  if [ -n "$ASSETS" ]; then assets="-A $ASSETS"; fi
  # shellcheck disable=SC2086 # $assets is two words on purpose
  "$BT/aapt2" link -o "$w/base.apk" -I "$JAR" --manifest "$manifest" --min-sdk-version 21 --target-sdk-version 34 $assets $res
  # shellcheck disable=SC2068 # javac and d8 want one argument per file, so the list is split on purpose
  javac -nowarn -Xlint:-options -encoding UTF-8 -source 1.8 -target 1.8 -bootclasspath "$JAR:$BT/core-lambda-stubs.jar" \
    -d "$w/classes" $@
  # shellcheck disable=SC2046 # same here
  "$BT/d8" --min-api 21 --release --lib "$JAR" --output "$w/dex" $(find "$w/classes" -name '*.class')
  cp "$w/base.apk" "$w/unsigned.apk"; (cd "$w/dex" && zip -q ../unsigned.apk classes.dex)
  "$BT/zipalign" -f 4 "$w/unsigned.apk" "$w/aligned.apk"
  "$BT/apksigner" sign --ks "$KS" --ks-pass "pass:$PASS" --out "out/$name.apk" "$w/aligned.apk"
  echo "Built out/$name.apk"
}

S=src/com/ansub/tvhome
# The home screen: everything except the overlay's own classes, plus the wallpapers in assets/.
# Your own wallpapers (mycat/wallpapers/ and mycat/wallpaper.jpg) are packed into your build in place
# of the photos in assets/wallpapers/. On a Mac they are shrunk to TV size first, so any picture works.
WALLS=assets
mine=
for f in mycat/wallpaper.jpg mycat/wallpapers/*; do
  case "$f" in *.jpg|*.jpeg|*.png|*.webp|*.JPG|*.JPEG|*.PNG|*.WEBP) [ -f "$f" ] && mine="$mine
$f" ;; esac
done
if [ -n "$mine" ]; then
  mkdir -p out/assets/wallpapers
  n=0
  printf '%s\n' "$mine" | while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$((n + 1)); base=$(basename "$f"); to="out/assets/wallpapers/$(printf '%02d' $n)-${base%.*}"
    if command -v sips >/dev/null 2>&1 && sips -s format jpeg -s formatOptions 92 -Z 2560 "$f" --out "$to.jpg" >/dev/null 2>&1; then :
    else cp "$f" "$to.${base##*.}"; fi
  done
  WALLS=out/assets
  echo "Packing your wallpapers: $(ls out/assets/wallpapers | wc -l | tr -d ' ') from mycat/."
fi
RES=home/res ASSETS=$WALLS build tvhome AndroidManifest.xml $(find src out/gen -name "*.java" | grep -v -E '(Pet(Service|Activity|Boot)|Skip(Service|Activity|Helper)|Adb)\.java')
# Just the cat: her drawing and behaviour, her coat, and the overlay service around them.
build petcat overlay/AndroidManifest.xml $S/ClockCat.java $S/Coat.java $S/Alive.java $S/PetService.java $S/PetActivity.java $S/PetBoot.java
# Skip: presses Skip Intro / Skip Recap / Next Episode in streaming apps.
RES=skip/res build skip skip/AndroidManifest.xml $S/SkipService.java $S/SkipActivity.java $S/SkipHelper.java $S/Adb.java
RES=
