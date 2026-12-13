#!/usr/bin/env bash
#
# Builds the Bitwarden FFI static library for macOS and repackages BitwardenFFI.xcframework to
# include the macOS slice, which the upstream release does not ship.
#
# Run this on a macOS machine with the Rust toolchain (rustup), Xcode, and the GitHub CLI
# installed and authenticated.
#
# Usage:
#
#   $ ./Scripts/build-macos-ffi.sh <output-dir>
#
# The script:
#   1. Builds libbitwarden_uniffi.a for macOS arm64 and x86_64 from the sdk-internal fork at
#     the requested sdk-internal ref (defaults to 3bc96009, the sdk-internal commit that
#     matches the 4.0.0-10296 SDK release this branch is based on).
#   2. Downloads the upstream iOS xcframework.
#   3. Assembles a combined xcframework containing the iOS and macOS slices. The headers are
#     copied from the upstream slice: they are platform-independent and are generated from the
#     same sdk-internal commit the macOS library is built from.
#   4. Writes the xcframework zip and its SHA-256 checksum to <output-dir>.
#
# Publishing is a separate, manual step: upload the zip to a release on this fork using your
# GitHub CLI, then update the binaryTarget in Package.swift on the macos-support branch with
# the release URL and the checksum printed by this script.

set -euo pipefail

OUTPUT_DIR=${1:?Usage: build-macos-ffi.sh <output-dir>}
SDK_INTERNAL_REF=${SDK_INTERNAL_REF:-3bc960095e35f0adfcfe4d24079a9cebe1b10481}

WORK_DIR=$(mktemp -d)
trap 'rm -rf "${WORK_DIR}"' EXIT
mkdir -p "${OUTPUT_DIR}"

echo "🧱 Cloning bitwarden/sdk-internal at ${SDK_INTERNAL_REF}"
git clone https://github.com/firecodeing/bitwarden-sdk-internal.git "${WORK_DIR}/sdk-internal"
git -C "${WORK_DIR}/sdk-internal" checkout "${SDK_INTERNAL_REF}"

echo "🔨 Building macOS static libraries"
cd "${WORK_DIR}/sdk-internal"
rustup target add aarch64-apple-darwin x86_64-apple-darwin
cargo build --release --package bitwarden-uniffi --target aarch64-apple-darwin
cargo build --release --package bitwarden-uniffi --target x86_64-apple-darwin

TARGET_DIR="${CARGO_TARGET_DIR:-target}"

MACOS_DIR="${WORK_DIR}/macos-arm64_x86_64"
mkdir -p "${MACOS_DIR}"
lipo -create \
  "${TARGET_DIR}/aarch64-apple-darwin/release/libbitwarden_uniffi.a" \
  "${TARGET_DIR}/x86_64-apple-darwin/release/libbitwarden_uniffi.a" \
  -output "${MACOS_DIR}/libbitwarden_uniffi.a"

echo "⬇️  Downloading the upstream iOS xcframework"
cd "${WORK_DIR}"
gh api -H "Accept: application/octet-stream" \
  "repos/bitwarden/sdk-swift/releases/assets/867438674" > upstream.zip
unzip -q upstream.zip -d upstream

echo "📦 Assembling the combined xcframework"
cp -R "upstream/BitwardenFFI.xcframework/ios-arm64/Headers" "${MACOS_DIR}/Headers"
xcodebuild -create-xcframework \
  -library "upstream/BitwardenFFI.xcframework/ios-arm64/libbitwarden_uniffi.a" \
  -headers "upstream/BitwardenFFI.xcframework/ios-arm64/Headers" \
  -library "upstream/BitwardenFFI.xcframework/ios-arm64_x86_64-simulator/libbitwarden_uniffi.a" \
  -headers "upstream/BitwardenFFI.xcframework/ios-arm64_x86_64-simulator/Headers" \
  -library "${MACOS_DIR}/libbitwarden_uniffi.a" \
  -headers "${MACOS_DIR}/Headers" \
  -output BitwardenFFI.xcframework

echo "💾 Writing artifacts to ${OUTPUT_DIR}"
zip -qry "${OUTPUT_DIR}/BitwardenFFI.xcframework.zip" BitwardenFFI.xcframework
CHECKSUM=$(shasum -a 256 "${OUTPUT_DIR}/BitwardenFFI.xcframework.zip" | awk '{print $1}')
printf '%s\n' "${CHECKSUM}" > "${OUTPUT_DIR}/checksum.txt"

cat <<EOF

✅ Done.

  Upload "${OUTPUT_DIR}/BitwardenFFI.xcframework.zip" to a release on this fork
  (https://github.com/firecodeing/bitwarden-sdk-swift/releases) with your GitHub CLI, then
  update the binaryTarget in Package.swift on the macos-support branch with:

    url: "https://github.com/firecodeing/bitwarden-sdk-swift/releases/download/<release-tag>/BitwardenFFI.xcframework.zip"
    checksum: "${CHECKSUM}"

EOF
