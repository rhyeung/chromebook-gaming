#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-}"
BUILD_VERSION="${2:-}"

export DEBIAN_FRONTEND=noninteractive

CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME:-bookworm}")"
DEB_ARCH="$(dpkg --print-architecture)"
if [ "$DEB_ARCH" = "amd64" ]; then
    TAR_ARCH="x64"
else
    TAR_ARCH="$DEB_ARCH"
fi

echo "==> [1/6] Installing Debian (${CODENAME} ${DEB_ARCH}) base build dependencies for OpenTTD..."
apt-get update -y
apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build pkg-config dpkg-dev \
    git fakeroot ca-certificates curl \
    zlib1g-dev liblzma-dev liblzo2-dev libpng-dev \
    libcurl4-openssl-dev libfreetype-dev libfontconfig1-dev \
    libharfbuzz-dev libicu-dev libgl1-mesa-dev \
    libfluidsynth-dev libopus-dev libopusfile-dev

echo "==> [2/6] Cloning OpenTTD/OpenTTD (${TAG:-master})..."
BUILD_ROOT="/tmp/OpenTTD"
rm -rf "$BUILD_ROOT"
if [ -n "$TAG" ]; then
    git clone --depth 1 --branch "$TAG" https://github.com/OpenTTD/OpenTTD.git "$BUILD_ROOT"
else
    git clone --depth 1 https://github.com/OpenTTD/OpenTTD.git "$BUILD_ROOT"
fi
cd "$BUILD_ROOT"

VERSION="$BUILD_VERSION"
if [ -z "$VERSION" ]; then
    VERSION="$(git describe --tags --always | sed 's/^v//')"
fi
echo "Build Version: $VERSION"

echo "==> [3/6] Resolving SDL backend (SDL2 vs SDL3) for ${CODENAME}..."
EXTRA_RUNTIME_DEPS=""
if grep -rq 'SDL3' CMakeLists.txt cmake/ 2>/dev/null; then
    if apt-cache show libsdl3-dev >/dev/null 2>&1; then
        echo "OpenTTD target uses SDL3; installing distro libsdl3-dev."
        apt-get install -y --no-install-recommends libsdl3-dev
    else
        echo "OpenTTD target uses SDL3, which is not in ${CODENAME}; building static SDL3 from source..."
        apt-get install -y --no-install-recommends \
            libx11-dev libwayland-dev libxkbcommon-dev libxcursor-dev \
            libxi-dev libxrandr-dev libxss-dev libxtst-dev \
            libasound2-dev libpulse-dev libgles2-mesa-dev \
            libegl1-mesa-dev libdrm-dev libgbm-dev libdbus-1-dev libudev-dev

        SDL3_ROOT="/tmp/SDL3"
        rm -rf "$SDL3_ROOT"
        git clone --depth 1 --branch release-3.2.x https://github.com/libsdl-org/SDL.git "$SDL3_ROOT"
        cmake -S "$SDL3_ROOT" -B "$SDL3_ROOT/build" -G Ninja \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_INSTALL_PREFIX=/usr/local \
            -DSDL_SHARED=OFF \
            -DSDL_STATIC=ON \
            -DSDL_TEST_LIBRARY=OFF \
            -DSDL_TESTS=OFF \
            -DSDL_EXAMPLES=OFF
        cmake --build "$SDL3_ROOT/build" -j "$(nproc)"
        cmake --install "$SDL3_ROOT/build"
        EXTRA_RUNTIME_DEPS=", libx11-6, libwayland-client0, libasound2, libpulse0"
    fi
else
    echo "OpenTTD target uses SDL2; installing distro libsdl2-dev."
    apt-get install -y --no-install-recommends libsdl2-dev
fi

echo "==> [4/6] Configuring CMake (Release)..."
cmake -B build -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_BINDIR=bin

echo "==> [5/6] Compiling with $(nproc) ${TAR_ARCH} cores..."
cmake --build build -j "$(nproc)"

echo "==> [6/6] Packaging .tar.gz and .deb..."
WORKSPACE_DIR="${GITHUB_WORKSPACE:-/workspace}"
if [ ! -d "$WORKSPACE_DIR" ]; then
    WORKSPACE_DIR="$(pwd)"
fi

DIST_NAME="openttd-${VERSION}"
DIST_DIR="/tmp/${DIST_NAME}"
rm -rf "$DIST_DIR"
DESTDIR="$DIST_DIR" cmake --install build

# 1. Portable .tar.gz
PORTABLE_ARCHIVE="${WORKSPACE_DIR}/openttd_${VERSION}_${CODENAME}_linux-${TAR_ARCH}.tar.gz"
tar -czvf "$PORTABLE_ARCHIVE" -C "$DIST_DIR/usr" .

# 2. Installable .deb package
PKG_NAME="openttd_${VERSION}_${CODENAME}_${DEB_ARCH}"
DEB_STAGING="/tmp/${PKG_NAME}"
rm -rf "$DEB_STAGING"
cp -a "$DIST_DIR" "$DEB_STAGING"
mkdir -p "$DEB_STAGING/DEBIAN"

SHLIB_DIR="/tmp/openttd-shlibs"
rm -rf "$SHLIB_DIR"
mkdir -p "$SHLIB_DIR/debian"
cat << 'EOF' > "$SHLIB_DIR/debian/control"
Source: openttd

Package: openttd
Architecture: any
EOF
DEPS="$(cd "$SHLIB_DIR" && dpkg-shlibdeps -O "$DIST_DIR/usr/bin/openttd" | sed 's/^shlibs:Depends=//')"

cat << CTRL > "$DEB_STAGING/DEBIAN/control"
Package: openttd
Version: ${VERSION#v}
Section: games
Priority: optional
Architecture: ${DEB_ARCH}
Maintainer: Raymond Yeung <raymond.yeung@outlook.com.au>
Depends: ${DEPS}${EXTRA_RUNTIME_DEPS}
Description: OpenTTD (Native ${TAR_ARCH} Build)
 Open-source transport simulation game based on Transport Tycoon Deluxe.
 Built natively on Debian (${CODENAME} ${DEB_ARCH}).
CTRL

fakeroot dpkg-deb --build "$DEB_STAGING" "${WORKSPACE_DIR}/${PKG_NAME}.deb"

echo "Build and packaging completed successfully!"
ls -lh "${WORKSPACE_DIR}/${PKG_NAME}.deb" "$PORTABLE_ARCHIVE"
