#!/usr/bin/env bash
set -euo pipefail

# Cross-compile muxiva-translator-jni for Android ABIs using cargo-ndk.
# Prerequisites:
#   rustup target add aarch64-linux-android x86_64-linux-android
#   cargo install cargo-ndk
#   ANDROID_NDK_HOME pointing to your Android NDK

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
JNI_LIBS_DIR="$ROOT_DIR/android/app/src/main/jniLibs"

mkdir -p "$JNI_LIBS_DIR"

cd "$ROOT_DIR/rust-core"
cargo ndk -t arm64-v8a -t x86_64 -o "$JNI_LIBS_DIR" build --release

echo "Built libmuxiva_translator_jni.so into $JNI_LIBS_DIR"
