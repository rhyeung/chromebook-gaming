#!/usr/bin/env bash
set -euo pipefail

REF="${1:-oxce-plus}"
BUILD_VERSION="${2:-}"

export DEBIAN_FRONTEND=noninteractive

CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME:-trixie}")"
VERSION="$BUILD_VERSION"
DEB_ARCH="$(dpkg --print-architecture)"
if [ "$DEB_ARCH" = "amd64" ]; then
    TAR_ARCH="x64"
else
    TAR_ARCH="$DEB_ARCH"
fi

echo "==> [1/5] Installing Debian (${CODENAME} ${DEB_ARCH}) build dependencies for OpenXcom (oxce-plus)..."
apt-get update -y
apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build pkg-config dpkg-dev \
    git fakeroot ca-certificates \
    libsdl1.2-dev libsdl-mixer1.2-dev libsdl-image1.2-dev libsdl-gfx1.2-dev \
    libyaml-cpp-dev libgl1-mesa-dev

echo "==> [2/5] Cloning MeridianOXC/OpenXcom (${REF})..."
BUILD_ROOT="/tmp/OpenXcom"
rm -rf "$BUILD_ROOT"
git clone --depth 1 --branch "$REF" https://github.com/MeridianOXC/OpenXcom.git "$BUILD_ROOT"
cd "$BUILD_ROOT"

if [ -z "$VERSION" ]; then
    SHORT_SHA="$(git rev-parse --short HEAD)"
    VERSION="oxce-plus-${SHORT_SHA}"
fi
echo "Build Version: $VERSION"

echo "==> [3/5] Configuring CMake (Release)..."
cmake -B build -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DDEV_BUILD=OFF \
    -DBUILD_PACKAGE=OFF \
    -DCMAKE_INSTALL_PREFIX=/usr

echo "==> [4/5] Compiling with $(nproc) ${TAR_ARCH} cores..."
cmake --build build -j "$(nproc)"

echo "==> [5/5] Packaging .tar.gz and .deb..."
WORKSPACE_DIR="${GITHUB_WORKSPACE:-/workspace}"
if [ ! -d "$WORKSPACE_DIR" ]; then
    WORKSPACE_DIR="$(pwd)"
fi

DIST_NAME="openxcom-oxce-${VERSION}"
DIST_DIR="/tmp/${DIST_NAME}"
rm -rf "$DIST_DIR"
DESTDIR="$DIST_DIR" cmake --install build

# 1. Portable .tar.gz
PORTABLE_ARCHIVE="${WORKSPACE_DIR}/openxcom-oxce_${VERSION}_linux-${TAR_ARCH}.tar.gz"
tar -czvf "$PORTABLE_ARCHIVE" -C "$DIST_DIR/usr" .

# 2. Installable .deb package
PKG_NAME="openxcom-oxce_${VERSION}_${DEB_ARCH}"
DEB_STAGING="/tmp/${PKG_NAME}"
rm -rf "$DEB_STAGING"
cp -a "$DIST_DIR" "$DEB_STAGING"
mkdir -p "$DEB_STAGING/DEBIAN"

if [ "$CODENAME" = "trixie" ]; then
    YAML_DEP="libyaml-cpp0.8"
else
    YAML_DEP="libyaml-cpp0.7"
fi

cat << CTRL > "$DEB_STAGING/DEBIAN/control"
Package: openxcom-oxce
Version: 0.0~${VERSION#oxce-plus-}
Section: games
Priority: optional
Architecture: ${DEB_ARCH}
Maintainer: Raymond Yeung <raymond.yeung@outlook.com.au>
Depends: libc6, libstdc++6, libsdl1.2debian, libsdl-mixer1.2, libsdl-image1.2, libsdl-gfx1.2-5, ${YAML_DEP}, libgl1
Description: OpenXcom Extended (oxce-plus) Native ${TAR_ARCH} Build
 Open-source clone of X-COM: UFO Defense / Terror from the Deep (OXCE+ fork).
 Built natively on Debian (${CODENAME} ${DEB_ARCH}).
CTRL

fakeroot dpkg-deb --build "$DEB_STAGING" "${WORKSPACE_DIR}/${PKG_NAME}.deb"

echo "Build and packaging completed successfully!"
ls -lh "${WORKSPACE_DIR}/${PKG_NAME}.deb" "$PORTABLE_ARCHIVE"
