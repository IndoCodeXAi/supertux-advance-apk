#!/usr/bin/env bash
# Assemble the APK: resources + assets + dex + native libs, zipalign + sign.
set -euo pipefail

SDK="${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}"
BT=$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)
PLATFORM="$SDK/platforms/android-34/android.jar"
echo "build-tools: $BT"

WORK="$PWD/apk-build"
mkdir -p "$WORK/staging"

# 1. assets: reuse the byte-identical original game data shipped in v0.2.55
curl -fsSL -o "$WORK/old.apk" \
  https://github.com/IndoCodeXAi/supertux-advance-apk/releases/download/v0.2.55/SuperTuxAdvance-debug.apk
unzip -q -o "$WORK/old.apk" 'assets/*' -d "$WORK/staging"
du -sh "$WORK/staging/assets"

# 2. resources
"$BT/aapt2" compile --dir ci/res -o "$WORK/res.zip"
"$BT/aapt2" link -o "$WORK/base.apk" -I "$PLATFORM" \
  --manifest ci/AndroidManifest.xml \
  -A "$WORK/staging/assets" \
  "$WORK/res.zip" --auto-add-overlay

# 3. java -> dex
mkdir -p "$WORK/classes" "$WORK/dexout"
find ci/java -name '*.java' > "$WORK/sources.txt"
javac -source 1.8 -target 1.8 -encoding UTF-8 -classpath "$PLATFORM" -d "$WORK/classes" @"$WORK/sources.txt" 2>/dev/null \
  || javac -encoding UTF-8 --release 8 -classpath "$PLATFORM" -d "$WORK/classes" @"$WORK/sources.txt"
find "$WORK/classes" -name '*.class' > "$WORK/classes.txt"
"$BT/d8" --release --min-api 21 --lib "$PLATFORM" --output "$WORK/dexout" @"$WORK/classes.txt"
(cd "$WORK/dexout" && zip -q "$WORK/base.apk" classes.dex)

# 4. native libs (keep only the dependency closure of libmain.so)
python3 - <<'PYEOF'
import os, re, subprocess
d = "out/lib/arm64-v8a"
keep = {"libmain.so"}
pending = ["libmain.so"]
while pending:
    f = pending.pop()
    path = os.path.join(d, f)
    if not os.path.isfile(path):
        continue
    out = subprocess.run(["readelf", "-d", path], capture_output=True, text=True).stdout
    for dep in re.findall(r'\(NEEDED\).*\[(.*)\]', out):
        if dep not in keep and os.path.isfile(os.path.join(d, dep)):
            keep.add(dep)
            pending.append(dep)
for f in os.listdir(d):
    if f not in keep:
        os.remove(os.path.join(d, f))
    else:
        print("keep:", f)
PYEOF
(cd out && zip -qr "$WORK/base.apk" lib)

# 5. align + sign
"$BT/zipalign" -f 4 "$WORK/base.apk" "$WORK/aligned.apk"
keytool -genkeypair -keystore debug.keystore -storepass android -keypass android \
  -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
"$BT/apksigner" sign --ks debug.keystore --ks-pass pass:android --key-pass pass:android \
  --ks-key-alias androiddebugkey --out SuperTuxAdvance-debug.apk "$WORK/aligned.apk"
"$BT/apksigner" verify SuperTuxAdvance-debug.apk
ls -la SuperTuxAdvance-debug.apk
sha256sum SuperTuxAdvance-debug.apk | tee checksums.txt
