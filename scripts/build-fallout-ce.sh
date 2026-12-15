#!/usr/bin/env bash
set -euo pipefail

GAME="${1:?Usage: $0 <fallout1-ce|fallout2-ce> [tag] [version]}"
TAG="${2:-}"
BUILD_VERSION="${3:-}"

if [ "$GAME" != "fallout1-ce" ] && [ "$GAME" != "fallout2-ce" ]; then
    echo "Error: Unsupported game '$GAME'. Expected 'fallout1-ce' or 'fallout2-ce'." >&2
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME:-trixie}")"
DEB_ARCH="$(dpkg --print-architecture)"
if [ "$DEB_ARCH" = "amd64" ]; then
    TAR_ARCH="x64"
else
    TAR_ARCH="$DEB_ARCH"
fi

echo "==> [1/5] Installing Debian (${CODENAME} ${DEB_ARCH}) build dependencies for ${GAME}..."
apt-get update -y
apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build pkg-config dpkg-dev \
    git fakeroot ca-certificates \
    libsdl2-dev zlib1g-dev

echo "==> [2/5] Cloning ${GAME} (${TAG:-main})..."
BUILD_ROOT="/tmp/${GAME}"
rm -rf "$BUILD_ROOT"
if [ -n "$TAG" ]; then
    git clone --depth 1 --branch "$TAG" "https://github.com/alexbatalov/${GAME}.git" "$BUILD_ROOT"
else
    git clone --depth 1 "https://github.com/alexbatalov/${GAME}.git" "$BUILD_ROOT"
fi
cd "$BUILD_ROOT"

VERSION="$BUILD_VERSION"
if [ -z "$VERSION" ]; then
    VERSION="$(git describe --tags --always | sed 's/^v//')"
fi
echo "Build Version: $VERSION"

echo "==> [3/5] Configuring CMake (Release)..."
cmake -B build -G Ninja \
    -DCMAKE_BUILD_TYPE=Release

echo "==> [4/5] Compiling with $(nproc) ${TAR_ARCH} cores..."
cmake --build build -j "$(nproc)"

echo "==> [5/5] Packaging .tar.gz and .deb..."
WORKSPACE_DIR="${GITHUB_WORKSPACE:-/workspace}"
if [ ! -d "$WORKSPACE_DIR" ]; then
    WORKSPACE_DIR="$(pwd)"
fi

DIST_NAME="${GAME}-${VERSION}"
DIST_DIR="/tmp/${DIST_NAME}"
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR/usr/bin"
if [ -f "build/${GAME}" ]; then
    BIN_PATH="build/${GAME}"
else
    BIN_PATH="build/fallout-ce"
fi
install -m 755 "$BIN_PATH" "$DIST_DIR/usr/bin/${GAME}"

# 1. Portable .tar.gz
PORTABLE_ARCHIVE="${WORKSPACE_DIR}/${GAME}_${VERSION}_linux-${TAR_ARCH}.tar.gz"
tar -czvf "$PORTABLE_ARCHIVE" -C "$DIST_DIR/usr" .

# 2. Installable .deb package
PKG_NAME="${GAME}_${VERSION}_${DEB_ARCH}"
DEB_STAGING="/tmp/${PKG_NAME}"
rm -rf "$DEB_STAGING"
cp -a "$DIST_DIR" "$DEB_STAGING"
mkdir -p "$DEB_STAGING/DEBIAN"

cat << CTRL > "$DEB_STAGING/DEBIAN/control"
Package: ${GAME}
Version: ${VERSION#v}
Section: games
Priority: optional
Architecture: ${DEB_ARCH}
Maintainer: Raymond Yeung <raymond.yeung@outlook.com.au>
Depends: libc6, libstdc++6, libgcc-s1, libsdl2-2.0-0, zlib1g
Description: ${GAME} (Native ${TAR_ARCH} Build)
 Open-source reimplementation of Fallout (${GAME}).
 Built natively on Debian (${CODENAME} ${DEB_ARCH}) with SDL2.
CTRL

fakeroot dpkg-deb --build "$DEB_STAGING" "${WORKSPACE_DIR}/${PKG_NAME}.deb"

echo "Build and packaging completed successfully!"
ls -lh "${WORKSPACE_DIR}/${PKG_NAME}.deb" "$PORTABLE_ARCHIVE"
