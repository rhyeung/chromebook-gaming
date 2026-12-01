#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-}"
VERSION="${2:-}"

if [ -z "$TAG" ] || [ -z "$VERSION" ]; then
    echo "Usage: $0 <git_tag> <version>"
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME:-bookworm}")"
DEB_ARCH="$(dpkg --print-architecture)"
if [ "$DEB_ARCH" = "amd64" ]; then
    TAR_ARCH="x64"
else
    TAR_ARCH="$DEB_ARCH"
fi

echo "==> [1/6] Installing Debian (${CODENAME} ${DEB_ARCH}) build dependencies..."
apt-get update -y
apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build mold ccache gettext patchelf \
    pkg-config dpkg-dev libfreetype-dev zlib1g-dev libvorbis-dev libflac++-dev \
    libsqlite3-dev libx11-dev libwayland-dev libxkbcommon-dev \
    libxcursor-dev libxi-dev libxrandr-dev libxss-dev libxtst-dev \
    libasound2-dev libpulse-dev libgl1-mesa-dev libgles2-mesa-dev \
    libegl1-mesa-dev libdrm-dev libgbm-dev libdbus-1-dev libvulkan-dev libudev-dev \
    git fakeroot ca-certificates curl gnupg

MULTIARCH="$(dpkg-architecture -qDEB_HOST_MULTIARCH)"

echo "==> [2/6] Installing LLVM 22 + libc++ 22 for ${CODENAME} from apt.llvm.org..."
curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key | gpg --dearmor -o /usr/share/keyrings/apt.llvm.org.gpg
echo "deb [signed-by=/usr/share/keyrings/apt.llvm.org.gpg] https://apt.llvm.org/${CODENAME}/ llvm-toolchain-${CODENAME}-22 main" \
    > /etc/apt/sources.list.d/llvm-22.list
cat << 'PIN' > /etc/apt/preferences.d/llvm-22
Package: *
Pin: origin "apt.llvm.org"
Pin-Priority: 1001
PIN

apt-get update -y
apt-get install -y --no-install-recommends \
    clang-22 lld-22 llvm-22 libc++-22-dev libc++abi-22-dev libc++1 libc++abi1

update-alternatives --install /usr/bin/clang clang /usr/bin/clang-22 100
update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-22 100
update-alternatives --install /usr/bin/llvm-ar llvm-ar /usr/bin/llvm-ar-22 100
update-alternatives --install /usr/bin/llvm-ranlib llvm-ranlib /usr/bin/llvm-ranlib-22 100

clang++ --version

echo "==> Verifying C++23 + libc++ + mold toolchain on ${CODENAME}..."
clang++ -std=c++23 -stdlib=libc++ -fuse-ld=mold -x c++ - -o /tmp/cxx23_check << 'EOF'
#include <algorithm>
#include <expected>
#include <format>
#include <ranges>
#include <vector>
#include <iostream>
int main() {
    std::expected<int, int> e = 42;
    std::vector<int> v = {1, 2, 3};
    auto out = v | std::views::filter([](int x){ return x > 1; }) | std::ranges::to<std::vector>();
    if (std::ranges::contains(out, 2)) {
        std::cout << std::format("C++23 check OK: {} {}\n", *e, out.size());
    }
    return 0;
}
EOF
/tmp/cxx23_check
rm -f /tmp/cxx23_check

echo "==> [3/6] Cloning Cataclysm-BN (${TAG})..."
BUILD_ROOT="/tmp/Cataclysm-BN"
rm -rf "$BUILD_ROOT"
git clone --depth 1 --branch "$TAG" https://github.com/cataclysmbn/Cataclysm-BN.git "$BUILD_ROOT"

echo "==> [4/6] Checking for official pre-compiled shaders (v0.13.0+)..."
mkdir -p "$BUILD_ROOT/data"
# In v0.13.0+, shaders are bundled in upstream releases. In v0.12.0 and older, no shaders existed.
if curl -fsSL "https://github.com/cataclysmbn/Cataclysm-BN/releases/download/${TAG}/cbn-linux-tiles-x64-${TAG}.tar.gz" \
    | tar -xz --wildcards --strip-components=2 -C "$BUILD_ROOT/data" "*/data/shaders" 2>/dev/null; then
    echo "Extracted pre-compiled shaders into data/shaders:"
    ls -l "$BUILD_ROOT/data/shaders/" || true
else
    echo "No pre-compiled shaders found in upstream release (expected for v0.12.0 and older)."
fi

echo "==> [5/6] Configuring CMake with dist-tiles preset, libc++, and -DBUILD_SHADERCROSS=OFF..."
cd "$BUILD_ROOT"
cmake --preset dist-tiles \
    -DTESTS=OFF \
    -DBUILD_SHADERCROSS=OFF \
    -DCMAKE_CXX_FLAGS="-stdlib=libc++"

echo "==> [6/6] Compiling with $(nproc) ${TAR_ARCH} cores..."
cmake --build --preset dist-tiles -j "$(nproc)"

echo "==> Assembling distribution packages via CMake install..."
DIST_NAME="cataclysmbn-${VERSION}"
DIST_DIR="/tmp/${DIST_NAME}"
rm -rf "$DIST_DIR"

cmake --install build --prefix "$DIST_DIR"

# Bundle Debian LLVM 22 libc++ runtime so users need no extra repos
mkdir -p "$DIST_DIR/lib"
cp -a "/usr/lib/${MULTIARCH}/libc++.so.1"* "$DIST_DIR/lib/"
cp -a "/usr/lib/${MULTIARCH}/libc++abi.so.1"* "$DIST_DIR/lib/"
find "$DIST_DIR/lib" -maxdepth 1 -type f -name "*.so*" -exec patchelf --set-rpath '$ORIGIN' {} +
if [ -f "$DIST_DIR/json_formatter" ]; then
    patchelf --set-rpath '$ORIGIN/lib' "$DIST_DIR/json_formatter"
fi

WORKSPACE_DIR="${GITHUB_WORKSPACE:-/workspace}"
if [ ! -d "$WORKSPACE_DIR" ]; then
    WORKSPACE_DIR="$(pwd)"
fi

# 1. Portable .tar.gz (matching official Cataclysm-BN release layout)
PORTABLE_ARCHIVE="${WORKSPACE_DIR}/cataclysm-bn_${VERSION}_linux-${TAR_ARCH}.tar.gz"
echo "Creating portable archive at: $PORTABLE_ARCHIVE"
tar -czvf "$PORTABLE_ARCHIVE" -C /tmp "$DIST_NAME"

# 2. Installable .deb package
PKG_NAME="cataclysm-bn_${VERSION}_${DEB_ARCH}"
DEB_STAGING="/tmp/${PKG_NAME}"
rm -rf "$DEB_STAGING"

mkdir -p "$DEB_STAGING/DEBIAN"
mkdir -p "$DEB_STAGING/usr/games"
mkdir -p "$DEB_STAGING/usr/share/cataclysm-bn"
mkdir -p "$DEB_STAGING/usr/share/applications"
mkdir -p "$DEB_STAGING/usr/share/icons/hicolor/128x128/apps"

# Copy the entire clean installed distribution tree (preserving symlinks) into /usr/share/cataclysm-bn
cp -a "$DIST_DIR"/* "$DEB_STAGING/usr/share/cataclysm-bn/"
chmod +x "$DEB_STAGING/usr/share/cataclysm-bn/cataclysm-bn-tiles"
chmod +x "$DEB_STAGING/usr/share/cataclysm-bn/cataclysm-launcher"

# Launcher wrapper in /usr/games
cat << 'RUNNER' > "$DEB_STAGING/usr/games/cataclysm-bn"
#!/usr/bin/env bash
export LD_LIBRARY_PATH="/usr/share/cataclysm-bn/lib:${LD_LIBRARY_PATH:-}"
cd /usr/share/cataclysm-bn
exec ./cataclysm-launcher "$@"
RUNNER
chmod +x "$DEB_STAGING/usr/games/cataclysm-bn"

# Desktop file
cat << 'DESKTOP' > "$DEB_STAGING/usr/share/applications/cataclysm-bn.desktop"
[Desktop Entry]
Name=Cataclysm: Bright Nights
Comment=Turn-based post-apocalyptic survival game
Exec=cataclysm-bn
Icon=cataclysm-bn
Terminal=false
Type=Application
Categories=Game;RolePlaying;Simulation;
DESKTOP

if [ -f "$BUILD_ROOT/data/osx/AppIcon.iconset/icon_128x128.png" ]; then
  cp "$BUILD_ROOT/data/osx/AppIcon.iconset/icon_128x128.png" "$DEB_STAGING/usr/share/icons/hicolor/128x128/apps/cataclysm-bn.png"
fi

if [ "$CODENAME" = "trixie" ]; then
    DEB_DEPENDS="libc6 (>= 2.41), libgcc-s1, libsqlite3-0, zlib1g, libfreetype6, libvorbisfile3, libflac14, libx11-6, libwayland-client0, libasound2t64, libpulse0"
else
    DEB_DEPENDS="libc6 (>= 2.36), libgcc-s1, libsqlite3-0, zlib1g, libfreetype6, libvorbisfile3, libflac12, libx11-6, libwayland-client0, libasound2, libpulse0"
fi

cat << CTRL > "$DEB_STAGING/DEBIAN/control"
Package: cataclysm-bn
Version: ${VERSION}
Section: games
Priority: optional
Architecture: ${DEB_ARCH}
Maintainer: Raymond Yeung <raymond.yeung@outlook.com.au>
Depends: ${DEB_DEPENDS}
Description: Cataclysm: Bright Nights (Native ${TAR_ARCH} Build)
 Turn-based survival game set in a post-apocalyptic world.
 Built natively on Debian (${CODENAME} ${DEB_ARCH}) with LLVM 22 libc++, SDL3 tiles, and sound.
CTRL

fakeroot dpkg-deb --build "$DEB_STAGING" "${WORKSPACE_DIR}/${PKG_NAME}.deb"

echo "Build and packaging completed successfully!"
ls -lh "${WORKSPACE_DIR}/${PKG_NAME}.deb" "$PORTABLE_ARCHIVE"
