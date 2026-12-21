#!/usr/bin/env bash
set -euo pipefail
sdk=$1
output=$2
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) exit 2 ;;
esac
bin="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$host/bin"
bash "$sdk/tool/build-android.sh" "$output" arm64-v8a x86_64 armeabi-v7a
for pair in arm64-v8a:aarch64-linux-android x86_64:x86_64-linux-android armeabi-v7a:armv7a-linux-androideabi; do
  dir="$output/${pair%:*}"
  "$bin/${pair#*:}24-clang" -shared -fPIC -Wall -Werror -O2 -Wl,-z,defs \
    -Wl,-z,max-page-size=16384 -Wl,-soname,libmultisig_keystore.so \
    src/main/cpp/keystore.c -L"$dir" -lmonero_multisig_ffi -o "$dir/libmultisig_keystore.so"
done
