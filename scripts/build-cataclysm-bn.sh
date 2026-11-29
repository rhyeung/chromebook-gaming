#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-}"
VERSION="${2:-}"

if [ -z "$TAG" ] || [ -z "$VERSION" ]; then
    echo "Usage: $0 <git_tag> <version>"
    exit 1
fi

echo "==> [1/5] Installing Debian 12 Bookworm build dependencies..."
apt-get update -y
apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build mold ccache clang-22 llvm-22 \
    pkg-config libfreetype-dev zlib1g-dev libvorbis-dev libflac++-dev \
    libsqlite3-dev libx11-dev libwayland-dev libxkbcommon-dev \
    libxcursor-dev libxi-dev libxrandr-dev libxss-dev libxtst-dev \
    libasound2-dev libpulse-dev git fakeroot ca-certificates curl

update-alternatives --install /usr/bin/clang clang /usr/bin/clang-22 100
update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-22 100
update-alternatives --install /usr/bin/llvm-ar llvm-ar /usr/bin/llvm-ar-22 100
update-alternatives --install /usr/bin/llvm-ranlib llvm-ranlib /usr/bin/llvm-ranlib-22 100

echo "==> [2/5] Cloning Cataclysm-BN (${TAG})..."
git clone --depth 1 --branch "$TAG" https://github.com/cataclysmbn/Cataclysm-BN.git /tmp/Cataclysm-BN

echo "==> Creating C++23 ranges polyfill for Debian 12 (libstdc++-12)..."
mkdir -p /tmp/Cataclysm-BN/src/compat
cat << 'EOF' > /tmp/Cataclysm-BN/src/compat/ranges_compat.h
#pragma once
#if defined(__cplusplus) && __cplusplus >= 202002L
#include <vector>
#include <string>
#include <set>
#include <map>
#include <unordered_set>
#include <ranges>
#include <algorithm>
#include <functional>
#include <iterator>

namespace std {
namespace ranges {

template<typename R, typename T, typename Proj = std::identity>
constexpr bool contains(R&& r, const T& value, Proj proj = {}) {
    for (auto&& elem : r) {
        if (std::invoke(proj, elem) == value) {
            return true;
        }
    }
    return false;
}

template<template<typename...> class C>
struct to_adapter_helper {
    template<typename R>
    friend auto operator|(R&& r, to_adapter_helper) {
        using value_t = std::ranges::range_value_t<R>;
        C<value_t> result;
        for (auto&& x : r) {
            if constexpr (requires { result.push_back(x); }) {
                result.push_back(x);
            } else if constexpr (requires { result.insert(x); }) {
                result.insert(x);
            }
        }
        return result;
    }
};

template<typename TargetContainer>
struct to_type_adapter_helper {
    template<typename R>
    friend auto operator|(R&& r, to_type_adapter_helper) {
        TargetContainer result;
        for (auto&& x : r) {
            if constexpr (requires { result.push_back(x); }) {
                result.push_back(x);
            } else if constexpr (requires { result.insert(x); }) {
                result.insert(x);
            }
        }
        return result;
    }
};

template<template<typename...> class C>
constexpr auto to() {
    return to_adapter_helper<C>{};
}

template<typename TargetContainer>
constexpr auto to() {
    return to_type_adapter_helper<TargetContainer>{};
}

template<typename TargetContainer, typename R>
TargetContainer to(R&& r) {
    TargetContainer result;
    for (auto&& x : r) {
        if constexpr (requires { result.push_back(x); }) {
            result.push_back(x);
        } else if constexpr (requires { result.insert(x); }) {
            result.insert(x);
        }
    }
    return result;
}

}
}
#endif
EOF

echo "==> [3/5] Extracting official pre-compiled shaders from upstream release..."
mkdir -p /tmp/Cataclysm-BN/data
curl -fsSL "https://github.com/cataclysmbn/Cataclysm-BN/releases/download/${TAG}/cbn-linux-tiles-x64-${TAG}.tar.gz" \
    | tar -xz --wildcards --strip-components=2 -C /tmp/Cataclysm-BN/data "*/data/shaders"
echo "Extracted pre-compiled shaders into data/shaders:"
ls -l /tmp/Cataclysm-BN/data/shaders/

echo "==> [4/5] Configuring CMake with -DBUILD_SHADERCROSS=OFF and polyfill..."
cd /tmp/Cataclysm-BN
cmake --preset linux-slim \
    -DCMAKE_BUILD_TYPE=Release \
    -DLANGUAGES=none \
    -DTESTS=OFF \
    -DBUILD_SHADERCROSS=OFF \
    -DCMAKE_CXX_FLAGS="-include /tmp/Cataclysm-BN/src/compat/ranges_compat.h"

echo "==> [5/5] Compiling with $(nproc) ARM64 cores..."
cmake --build --preset linux-slim -j $(nproc)

echo "==> Assembling .deb and .tar.gz packages..."
PKG_NAME="cataclysm-bn_${VERSION}_arm64"
STAGING_DIR="/tmp/${PKG_NAME}"
PORTABLE_DIR="/tmp/cataclysm-bn-portable-${VERSION}-linux-arm64"

mkdir -p "$STAGING_DIR/DEBIAN"
mkdir -p "$STAGING_DIR/usr/games"
mkdir -p "$STAGING_DIR/usr/lib/cataclysm-bn"
mkdir -p "$STAGING_DIR/usr/share/cataclysm-bn"
mkdir -p "$STAGING_DIR/usr/share/applications"
mkdir -p "$STAGING_DIR/usr/share/icons/hicolor/128x128/apps"
mkdir -p "$PORTABLE_DIR/lib"

BIN_PATH="/tmp/Cataclysm-BN/out/build/linux-slim/src/cataclysm-bn-tiles"
if [ ! -f "$BIN_PATH" ]; then
    # Fallback search if path varies by preset
    BIN_PATH=$(find /tmp/Cataclysm-BN/out/build/linux-slim -name "cataclysm-bn-tiles" -type f -perm -111 | head -n 1)
fi

echo "Found binary at: $BIN_PATH"

# 1. Executables
cp "$BIN_PATH" "$STAGING_DIR/usr/lib/cataclysm-bn/cataclysm-bn-tiles"
chmod +x "$STAGING_DIR/usr/lib/cataclysm-bn/cataclysm-bn-tiles"
cp "$BIN_PATH" "$PORTABLE_DIR/cataclysm-bn"
chmod +x "$PORTABLE_DIR/cataclysm-bn"

# 2. Built SDL3 Shared Libraries
cp -d /tmp/Cataclysm-BN/out/build/linux-slim/_deps/sdl3*-build/*.so* "$STAGING_DIR/usr/lib/cataclysm-bn/" 2>/dev/null || true
cp -d /tmp/Cataclysm-BN/out/build/linux-slim/_deps/sdl3*-build/*.so* "$PORTABLE_DIR/lib/" 2>/dev/null || true

# 3. Game Assets (including generated shaders)
cp -r /tmp/Cataclysm-BN/data "$STAGING_DIR/usr/share/cataclysm-bn/"
cp -r /tmp/Cataclysm-BN/gfx "$STAGING_DIR/usr/share/cataclysm-bn/"
cp -r /tmp/Cataclysm-BN/mods "$STAGING_DIR/usr/share/cataclysm-bn/"

cp -r /tmp/Cataclysm-BN/data "$PORTABLE_DIR/"
cp -r /tmp/Cataclysm-BN/gfx "$PORTABLE_DIR/"
cp -r /tmp/Cataclysm-BN/mods "$PORTABLE_DIR/"

# 4. Launcher Scripts
# .deb launcher script: ensures SDL3 library path and data dir are found
cat << 'RUNNER' > "$STAGING_DIR/usr/games/cataclysm-bn"
#!/usr/bin/env bash
export LD_LIBRARY_PATH="/usr/lib/cataclysm-bn:${LD_LIBRARY_PATH:-}"
cd /usr/share/cataclysm-bn
exec /usr/lib/cataclysm-bn/cataclysm-bn-tiles "$@"
RUNNER
chmod +x "$STAGING_DIR/usr/games/cataclysm-bn"

# Portable runner script for tar.gz
cat << 'RUNNER' > "$PORTABLE_DIR/run.sh"
#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="$SCRIPT_DIR/lib:${LD_LIBRARY_PATH:-}"
cd "$SCRIPT_DIR"
exec ./cataclysm-bn "$@"
RUNNER
chmod +x "$PORTABLE_DIR/run.sh"

# 5. Desktop Entry & Icon
cat << 'DESKTOP' > "$STAGING_DIR/usr/share/applications/cataclysm-bn.desktop"
[Desktop Entry]
Name=Cataclysm: Bright Nights
Comment=Turn-based post-apocalyptic survival game
Exec=cataclysm-bn
Icon=cataclysm-bn
Terminal=false
Type=Application
Categories=Game;RolePlaying;Simulation;
DESKTOP

if [ -f /tmp/Cataclysm-BN/data/osx/AppIcon.iconset/icon_128x128.png ]; then
  cp /tmp/Cataclysm-BN/data/osx/AppIcon.iconset/icon_128x128.png "$STAGING_DIR/usr/share/icons/hicolor/128x128/apps/cataclysm-bn.png"
fi

# 6. Debian Control Metadata
cat << CTRL > "$STAGING_DIR/DEBIAN/control"
Package: cataclysm-bn
Version: ${VERSION}
Section: games
Priority: optional
Architecture: arm64
Maintainer: Raymond Yeung <raymond.yeung@outlook.com.au>
Depends: libc6 (>= 2.36), libgcc-s1, libsqlite3-0, zlib1g, libfreetype6, libvorbisfile3, libflac12, libx11-6, libwayland-client0, libasound2, libpulse0
Description: Cataclysm: Bright Nights (Native ARM64 Build)
 Turn-based survival game set in a post-apocalyptic world.
 Built natively for ARM64 Linux / ChromeOS Crostini with SDL3 tiles and sound on Debian 12 Bookworm.
CTRL

# 7. Assemble packages directly into workspace
fakeroot dpkg-deb --build "$STAGING_DIR" "/workspace/${PKG_NAME}.deb"
tar -czvf "/workspace/cataclysm-bn_${VERSION}_linux-arm64.tar.gz" -C /tmp "cataclysm-bn-portable-${VERSION}-linux-arm64"
