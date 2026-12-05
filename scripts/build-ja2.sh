#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-}"
BUILD_VERSION="${2:-}"

export DEBIAN_FRONTEND=noninteractive

CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME:-trixie}")"
DEB_ARCH="$(dpkg --print-architecture)"
if [ "$DEB_ARCH" = "amd64" ]; then
    TAR_ARCH="x64"
else
    TAR_ARCH="$DEB_ARCH"
fi

echo "==> [1/6] Installing Debian (${CODENAME} ${DEB_ARCH}) build dependencies for JA2 Stracciatella..."
apt-get update -y
apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build pkg-config dpkg-dev \
    git fakeroot ca-certificates curl \
    libx11-dev libwayland-dev libxkbcommon-dev libxcursor-dev \
    libxi-dev libxrandr-dev libxss-dev libxtst-dev \
    libasound2-dev libpulse-dev libgl1-mesa-dev libgles2-mesa-dev \
    libegl1-mesa-dev libdrm-dev libgbm-dev libdbus-1-dev libudev-dev \
    libfltk1.3-dev fluid

echo "==> [2/6] Installing Rust toolchain via rustup..."
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
export PATH="$HOME/.cargo/bin:$PATH"
rustc --version
cargo --version

echo "==> [3/6] Cloning ja2-stracciatella (${TAG:-master})..."
BUILD_ROOT="/tmp/ja2-stracciatella"
rm -rf "$BUILD_ROOT"
if [ -n "$TAG" ]; then
    git clone --depth 1 --branch "$TAG" https://github.com/ja2-stracciatella/ja2-stracciatella.git "$BUILD_ROOT"
else
    git clone --depth 1 https://github.com/ja2-stracciatella/ja2-stracciatella.git "$BUILD_ROOT"
fi
cd "$BUILD_ROOT"

VERSION="$BUILD_VERSION"
if [ -z "$VERSION" ]; then
    VERSION="$(git describe --tags --always | sed 's/^v//')"
fi
echo "Build Version: $VERSION"

echo "==> [4/6] Configuring CMake (Release, BUILD_SDL_LIB=ON, WITH_UNITTESTS=OFF)..."
cmake -B build -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SDL_LIB=ON \
    -DWITH_UNITTESTS=OFF \
    -DCMAKE_INSTALL_PREFIX=/usr

echo "==> [5/6] Compiling with $(nproc) ${TAR_ARCH} cores..."
cmake --build build -j "$(nproc)"

echo "==> [6/6] Packaging .tar.gz and .deb..."
WORKSPACE_DIR="${GITHUB_WORKSPACE:-/workspace}"
if [ ! -d "$WORKSPACE_DIR" ]; then
    WORKSPACE_DIR="$(pwd)"
fi

DIST_NAME="ja2-stracciatella-${VERSION}"
DIST_DIR="/tmp/${DIST_NAME}"
rm -rf "$DIST_DIR"
DESTDIR="$DIST_DIR" cmake --install build

# 1. Portable .tar.gz
PORTABLE_ARCHIVE="${WORKSPACE_DIR}/ja2-stracciatella_${VERSION}_linux-${TAR_ARCH}.tar.gz"
tar -czvf "$PORTABLE_ARCHIVE" -C "$DIST_DIR/usr" .

# 2. Installable .deb package
PKG_NAME="ja2-stracciatella_${VERSION}_${DEB_ARCH}"
DEB_STAGING="/tmp/${PKG_NAME}"
rm -rf "$DEB_STAGING"
cp -a "$DIST_DIR" "$DEB_STAGING"
mkdir -p "$DEB_STAGING/DEBIAN"

if [ "$CODENAME" = "trixie" ]; then
    AUDIO_DEP="libasound2t64"
else
    AUDIO_DEP="libasound2"
fi

cat << CTRL > "$DEB_STAGING/DEBIAN/control"
Package: ja2-stracciatella
Version: ${VERSION#v}
Section: games
Priority: optional
Architecture: ${DEB_ARCH}
Maintainer: Raymond Yeung <raymond.yeung@outlook.com.au>
Depends: libc6, libstdc++6, libgcc-s1, libx11-6, libwayland-client0, ${AUDIO_DEP}, libpulse0
Description: Jagged Alliance 2 Stracciatella (Native ${TAR_ARCH} Build)
 Open-source reimplementation of Jagged Alliance 2.
 Built natively on Debian (${CODENAME} ${DEB_ARCH}) with bundled SDL3.
CTRL

fakeroot dpkg-deb --build "$DEB_STAGING" "${WORKSPACE_DIR}/${PKG_NAME}.deb"

echo "Build and packaging completed successfully!"
ls -lh "${WORKSPACE_DIR}/${PKG_NAME}.deb" "$PORTABLE_ARCHIVE"
