#!/usr/bin/env bash
# Build libmain.so (+ SDL2 stack) for Android arm64 entirely on the runner.
set -euo pipefail

REPO="$PWD"
BRUX_COMMIT="d8e73aa44d39029421738a1606ac78c79b98d2c1"
XIPH=/opt/xiph

NDK="${ANDROID_NDK_ROOT:-${ANDROID_NDK_HOME:?NDK not set}}"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
echo "NDK: $NDK"

mkdir -p "$XIPH/lib" "$XIPH/include"
sed -e "s|@NDK@|$TOOLCHAIN|g" -e "s|@XPKG@|$XIPH/xpkg|g" ci/cross-android.in > ci/cross-android
export XIPH_PREFIX="$XIPH"
chmod +x ci/xpkg
cp ci/xpkg "$XIPH/xpkg"

# ---- 1. libogg + libvorbis (static, aarch64) ----
mkdir -p thirdparty && cd thirdparty
curl -fsSL -o ogg.tgz https://github.com/xiph/ogg/releases/download/v1.3.5/libogg-1.3.5.tar.gz
curl -fsSL -o vorbis.tgz https://github.com/xiph/vorbis/releases/download/v1.3.7/libvorbis-1.3.7.tar.gz
tar xzf ogg.tgz && tar xzf vorbis.tgz
export NDK="$NDK"
cmake -S libogg-1.3.5 -B build-ogg -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-21 \
  -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DINSTALL_DOCS=OFF \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_INSTALL_PREFIX="$XIPH"
cmake --build build-ogg -j4 && cmake --install build-ogg
rm -f "$XIPH/lib"/*.so* 2>/dev/null || true
cmake -S libvorbis-1.3.7 -B build-vorbis -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-21 \
  -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DOGG_INCLUDE_DIR="$XIPH/include" -DOGG_LIBRARY="$XIPH/lib/libogg.a" \
  -DCMAKE_INSTALL_PREFIX="$XIPH"
cmake --build build-vorbis -j4 && cmake --install build-vorbis

# physfs (static, direct CMake build; exposed to meson via the xpkg pkg-config shim)
mkdir -p thirdparty
curl -fsSL -o thirdparty/physfs.tar.gz https://github.com/icculus/physfs/archive/9266e773d34c341877bd32671d674df20c6fd904.tar.gz
mkdir -p thirdparty/physfs-src && tar -xf thirdparty/physfs.tar.gz -C thirdparty/physfs-src --strip-components=1
cmake -S thirdparty/physfs-src -B thirdparty/build-physfs \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-21 \
  -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_BUILD_TYPE=Release
cmake --build thirdparty/build-physfs -j4
cp thirdparty/build-physfs/libphysfs.a "$XIPH/lib/"
cp thirdparty/physfs-src/src/physfs.h "$XIPH/include/"
cat > "$XIPH/lib/pkgconfig/physfs.pc" <<PCEOF
prefix=$XIPH
Name: physfs
Description: PhysicsFS
Version: 3.3.0
Libs: -L\${prefix}/lib -lphysfs
Cflags: -I\${prefix}/include
PCEOF

rm -f "$XIPH/lib"/*.so* 2>/dev/null || true
ls -la "$XIPH/lib"
cd "$REPO"

# ---- 2. Brux (engine) ----
rm -rf brux
git clone --quiet https://codeberg.org/KelvinShadewing/brux-gdk.git brux
cd brux
git checkout --quiet "$BRUX_COMMIT"
git submodule update --init --recursive
cd rte
# vendored SDL2_gfx sources (kept out of the game repo, bundled in ci/)
mkdir -p src/external
cp -r "$REPO/ci/SDL2_gfx" src/external/
cp -r "$REPO/ci/SDL2" src/external/
git apply "$REPO/ci/brux-android-v2.patch"
# download wrap-based subprojects first so we can patch the SDL2 meson build
meson subprojects download
# SDL2 headers under SDL2/ prefix (same trick as sandbox build v1)
mkdir -p subprojects/inc2/SDL2
cp subprojects/SDL2-2.32.8/include/*.h subprojects/inc2/SDL2/
cp subprojects/SDL2_image-2.6.3/SDL_image.h subprojects/inc2/SDL2/
cp subprojects/SDL2_mixer-2.6.2/include/SDL_mixer.h subprojects/inc2/SDL2/
cp subprojects/SDL2_net-2.2.0/SDL_net.h subprojects/inc2/SDL2/
# Android fixes for the SDL2 wrapdb meson port (same as sandbox build v1):
#  - link OpenSLES (audio backend on Android)
#  - disable hidapi (libusb-dependent, causes undefined PLATFORM_hid_* on Android)
#  - disable SDL2's optional host test binaries, which don't ship in the APK and
#    otherwise try to link unsupported fixed-function GLES symbols on Android
python3 - <<'PYEOF'
p = "subprojects/SDL2-2.32.8/meson_options.txt"
s = open(p).read()
old = "'use_hidapi',\n    type: 'feature',"
assert old in s, "use_hidapi option block not found"
s = s.replace(old, "'use_hidapi',\n    type: 'feature',\n    value: 'disabled',")
open(p, "w").write(s)
p2 = "subprojects/SDL2-2.32.8/meson.build"
s2 = open(p2).read()
i = s2.index("project(")
j = s2.index("\n)", i) + 2
s2 = s2[:j] + "\nadd_project_link_arguments('-lOpenSLES', language: 'c')\n" + s2[j:]
old_test = "  version: '2.32.8',"
assert old_test in s2, "SDL2 meson version anchor not found"
s2 = s2.replace(old_test, old_test + "\n  default_options: ['test=false'],", 1)
open(p2, "w").write(s2)
print("SDL2 meson patched: OpenSLES added, use_hidapi disabled, test=false")
print(s2[:420])
PYEOF
export PKG_CONFIG="$XIPH/xpkg"
export PATH="$XIPH:$PATH"
meson setup build-android --cross-file "$REPO/ci/cross-android"
# SDL2 wrap still emits the problematic test target despite test=false; explicitly exclude only that target.
if ninja -C build-android -t targets all | grep -q '^subprojects/SDL2-2.32.8/test/testgles:'; then
  echo "Excluding SDL2 testgles target (not required by APK)"
  ninja -C build-android -t targets all | grep -v '^subprojects/SDL2-2.32.8/test/testgles:' > build-android/build.ninja.filtered
  mv build-android/build.ninja.filtered build-android/build.ninja
else
  echo "SDL2 testgles target absent; no target filter needed"
fi
ninja -C build-android
ls -la build-android/*.so
cd "$REPO"

# ---- 3. collect native libs ----
mkdir -p out/lib/arm64-v8a
find brux/rte/build-android brux/rte/build-android/subprojects -maxdepth 6 -name 'lib*.so' -exec cp {} out/lib/arm64-v8a/ \; 2>/dev/null || true
cp "$TOOLCHAIN/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" out/lib/arm64-v8a/
ls -la out/lib/arm64-v8a/
# drop duplicates for expected names
cd out/lib/arm64-v8a
for f in libSDL2_image.so libSDL2_mixer.so libSDL2_net.so; do
  if [ -f "$f" ]; then true; fi
done
cd "$REPO"
