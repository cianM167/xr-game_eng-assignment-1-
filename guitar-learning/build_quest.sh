#!/bin/bash
# Build the Quest app on the buildbox and install it if a headset is connected.
# The toolchain is in buildbox:~/quest-toolchain. Anything it has to download goes through the
# throttled proxy there (throttle.py), so a build never eats the whole internet connection.
set -euo pipefail
cd "$(dirname "$0")"

ssh buildbox 'pgrep -f "^python3 [t]hrottle.py 18080" >/dev/null || { cd ~/quest-toolchain; setsid python3 throttle.py 18080 2000000 >proxy.log 2>&1 </dev/null & }'

echo "== Rust library"
(cd ../rust && rb 'NDK=$HOME/quest-toolchain/sdk/ndk/29.0.14206865/toolchains/llvm/prebuilt/linux-x86_64/bin \
  && env https_proxy=http://127.0.0.1:18080 CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=$NDK/aarch64-linux-android29-clang \
  cargo build --release --target aarch64-linux-android')

echo "== Godot export"
rsync -az --delete --exclude .godot/ --exclude android/ --exclude addons/godotopenxrvendors/ --exclude build/ --exclude bin/ \
  ./ buildbox:builds/guitar-learning/
ssh buildbox 'bash -s' <<'REMOTE'
set -euo pipefail
T=$HOME/quest-toolchain
cd ~/builds/guitar-learning
mkdir -p bin/arm64 build addons
cp ~/builds/rust/target/aarch64-linux-android/release/libguitar_audio.so bin/arm64/
[ -f ~/builds/rust/target/release/libguitar_audio.so ] && cp ~/builds/rust/target/release/libguitar_audio.so bin/
rsync -a "$T/vendors/asset/addons/godotopenxrvendors" addons/
export GRADLE_USER_HOME=$T/gradle JAVA_HOME=$T/jdk17 ANDROID_HOME=$T/sdk
G="$T/godot/Godot_v4.7.2-stable_linux.x86_64 --headless --xr-mode off --path ."
timeout 300 $G --import > build/import.log 2>&1 || true
rm -f build/guitar_learning.apk
[ -d android/build ] && TEMPLATE= || TEMPLATE=--install-android-build-template
timeout 3000 $G $TEMPLATE --export-debug Quest build/guitar_learning.apk > build/export.log 2>&1 || { tail -60 build/export.log; exit 1; }
[ -f build/guitar_learning.apk ] || { tail -60 build/export.log; exit 1; }
REMOTE
mkdir -p build
rsync -az buildbox:builds/guitar-learning/build/guitar_learning.apk build/
ls -la build/guitar_learning.apk

if adb get-state >/dev/null 2>&1; then
  adb install -r build/guitar_learning.apk
else
  echo "No headset connected. With one plugged in:  adb install -r guitar-learning/build/guitar_learning.apk"
fi
