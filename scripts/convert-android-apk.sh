#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-}"
VERSION="${2:-}"

if [ -z "$TAG" ] || [ -z "$VERSION" ]; then
    echo "Usage: $0 <git_tag> <version>"
    exit 1
fi

WORKSPACE_DIR="${GITHUB_WORKSPACE:-$(pwd)}"

echo "==> [1/4] Setting up dependencies (bundletool, aapt2, java)..."
sudo apt-get update -y
sudo apt-get install -y --no-install-recommends openjdk-21-jre-headless aapt unzip curl jq ca-certificates

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT
cd "$WORKDIR"

# Fetch latest bundletool
echo "==> Fetching latest bundletool release..."
BUNDLETOOL_VER=$(curl -sL https://api.github.com/repos/google/bundletool/releases/latest | jq -r .tag_name)
if [ -z "$BUNDLETOOL_VER" ] || [ "$BUNDLETOOL_VER" = "null" ]; then
    BUNDLETOOL_VER="1.17.2"
fi
echo "Using bundletool version: $BUNDLETOOL_VER"
curl -fsSL -o bundletool.jar "https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VER}/bundletool-all-${BUNDLETOOL_VER}.jar"

# Generate temporary keystore on the fly
echo "==> Generating temporary signing keystore..."
keytool -genkey -v \
    -keystore debug.keystore \
    -storepass android \
    -alias androiddebugkey \
    -keypass android \
    -keyalg RSA \
    -keysize 2048 \
    -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US"

AAPT2_PATH="$(which aapt2 || true)"
if [ -z "$AAPT2_PATH" ]; then
    AAPT2_PATH="/usr/bin/aapt2"
fi

# Function to convert a single bundle
convert_bundle() {
    local bundle_filename="$1"
    local output_apk_name="$2"

    echo "==> [2/4] Downloading upstream ${bundle_filename} (${TAG})..."
    local download_url="https://github.com/cataclysmbn/Cataclysm-BN/releases/download/${TAG}/${bundle_filename}"
    if ! curl -fsSL -o "$bundle_filename" "$download_url"; then
        echo "Warning: Could not download ${bundle_filename} from ${download_url} (might not exist for this release)"
        return 1
    fi

    echo "==> [3/4] Building universal APK from ${bundle_filename}..."
    java -jar bundletool.jar build-apks \
        --bundle="$bundle_filename" \
        --output=output.apks \
        --mode=universal \
        --aapt2="$AAPT2_PATH" \
        --ks=debug.keystore \
        --ks-pass=pass:android \
        --ks-key-alias=androiddebugkey \
        --key-pass=pass:android

    echo "==> [4/4] Extracting universal APK..."
    unzip -q -o output.apks universal.apk
    mv universal.apk "${WORKSPACE_DIR}/${output_apk_name}"
    rm -f output.apks "$bundle_filename"
    echo "Successfully generated: ${WORKSPACE_DIR}/${output_apk_name}"
}

# 1. Standard bundle with soundpack
convert_bundle "cbn-android-bundle-${TAG}.aab" "cataclysm-bn_${VERSION}_android-universal.apk" || true

# 2. No-soundpack bundle (if present upstream)
convert_bundle "cbn-android-bundle-no-soundpack-${TAG}.aab" "cataclysm-bn_${VERSION}_android-universal-no-soundpack.apk" || true

echo "==> Completed Android APK conversion process."
ls -lh "${WORKSPACE_DIR}"/*.apk 2>/dev/null || echo "No APKs produced."
