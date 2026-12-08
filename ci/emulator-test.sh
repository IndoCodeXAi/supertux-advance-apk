#!/usr/bin/env bash
# Smoke test: install the APK on the emulator, launch it, watch the process,
# and capture logcat + screenshots + the app's log.txt for diagnosis.
set -uo pipefail
mkdir -p smoke

adb shell getprop ro.product.cpu.abilist | tee smoke/abilist.txt
if ! grep -q arm64-v8a smoke/abilist.txt; then
  echo "SKIP: emulator has no arm64-v8a support" | tee smoke/SKIPPED.txt
  exit 0
fi

adb install -r SuperTuxAdvance-debug.apk 2>&1 | tee smoke/install.txt

adb logcat -c
adb shell am start -W -n id.supertuxadvance.sta/org.libsdl.app.SDLActivity 2>&1 | tee smoke/start.txt

alive=0
for i in $(seq 1 48); do
  sleep 5
  pid=$(adb shell pidof id.supertuxadvance.sta 2>/dev/null | tr -d '\r[:space:]')
  if [ -z "$pid" ]; then
    echo "DIED after ~$((i*5))s" | tee -a smoke/result.txt
    break
  fi
  alive=1
  echo "alive pid=$pid t=${i}x5s" | tee -a smoke/result.txt
done
[ "$alive" = 1 ] && echo "SURVIVED 240s" | tee -a smoke/result.txt

adb logcat -d > smoke/logcat.txt 2>&1
grep -E 'STA|SDL|SDLActivity|FATAL|AndroidRuntime|libmain|brux|UnsatisfiedLink|SIGSEGV|DEBUG' smoke/logcat.txt | head -400 > smoke/logcat-filtered.txt
adb shell screencap -p /sdcard/sta.png && adb pull /sdcard/sta.png smoke/screen.png || true
adb shell "run-as id.supertuxadvance.sta cat log.txt" > smoke/app-log.txt 2>/dev/null || \
  adb shell "run-as id.supertuxadvance.sta ls -la" > smoke/app-files.txt 2>/dev/null || true
echo "=== smoke test done ==="
