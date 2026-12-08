# SuperTux Advance — Android APK

Rebuild otomatis APK Android (arm64-v8a) untuk game [SuperTux Advance](https://kelvinshadewing.itch.io/supertux-advance) (engine Brux GDK, SDL2) memakai GitHub Actions.

## Cara rebuild

1. Push ke `main` yang mengubah `ci/**` atau `.github/workflows/build-apk.yml`, atau jalankan manual workflow **Build APK** (Actions tab).
2. Workflow membangun seluruh native stack di runner (NDK r27c, meson): Brux + SDL2 + SDL2_image/mixer/net + curl + physfs, lalu mengemas APK (aapt2/d8/zipalign/apksigner, debug-signed).
3. Aset game diambil byte-identik dari aset APK release `v0.2.55` (sumber resmi game v0.2.55).
4. APK baru diunggah ke release `v0.2.56` + job `smoke-test` menjalankan emulator untuk cek force close dan menyimpan logcat (tag `STA`).

## Isi folder ci/

- `brux-android-v2.patch` — patch Brux untuk Android (shared lib `main`, hidapi off, OpenSLES, ekstraksi aset ke internal storage saat first launch, logging logcat).
- `build-native.sh`, `assemble-apk.sh`, `emulator-test.sh` — langkah build, kemas, dan uji.
- `cross-android.in`, `xpkg` — cross-file meson (NDK) dan shim pkg-config untuk libogg/libvorbis statis.
- `SDL2_gfx/`, `SDL2/` — sumber SDL2_gfx yang dibundel ke Brux.
- `AndroidManifest.xml`, `res/`, `java/` — manifest APK, resource, dan glue Java SDL2.
