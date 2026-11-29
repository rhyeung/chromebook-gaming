#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-}"
VERSION="${2:-}"

if [ -z "$TAG" ] || [ -z "$VERSION" ]; then
    echo "Usage: $0 <git_tag> <version>"
    exit 1
fi

echo "==> [1/5] Installing build dependencies..."
sudo apt-get update -y
sudo apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build mold ccache gettext lsb-release wget gnupg software-properties-common \
    pkg-config libfreetype-dev zlib1g-dev libvorbis-dev libflac++-dev \
    libsqlite3-dev libx11-dev libwayland-dev libxkbcommon-dev \
    libxcursor-dev libxi-dev libxrandr-dev libxss-dev libxtst-dev \
    libasound2-dev libpulse-dev git fakeroot ca-certificates curl

echo "==> Setting up LLVM / Clang 22 from apt.llvm.org..."
wget -qO- https://apt.llvm.org/llvm-snapshot.gpg.key | sudo tee /etc/apt/trusted.gpg.d/apt.llvm.org.asc > /dev/null
sudo add-apt-repository -y "deb http://apt.llvm.org/noble/ llvm-toolchain-noble-22 main"
sudo apt-get update -y
sudo apt-get install -y --no-install-recommends clang-22 lld-22 llvm-22

# Configure alternatives or symlinks so clang/clang++/llvm-ar point to version 22
sudo update-alternatives --install /usr/bin/clang clang /usr/bin/clang-22 100
sudo update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-22 100
sudo update-alternatives --install /usr/bin/llvm-ar llvm-ar /usr/bin/llvm-ar-22 100
sudo update-alternatives --install /usr/bin/llvm-ranlib llvm-ranlib /usr/bin/llvm-ranlib-22 100

clang++ --version

echo "==> [2/5] Cloning Cataclysm-BN (${TAG})..."
BUILD_ROOT="/tmp/Cataclysm-BN"
rm -rf "$BUILD_ROOT"
git clone --depth 1 --branch "$TAG" https://github.com/cataclysmbn/Cataclysm-BN.git "$BUILD_ROOT"

echo "==> [3/5] Extracting official pre-compiled shaders from upstream release..."
mkdir -p "$BUILD_ROOT/data"
curl -fsSL "https://github.com/cataclysmbn/Cataclysm-BN/releases/download/${TAG}/cbn-linux-tiles-x64-${TAG}.tar.gz" \
    | tar -xz --wildcards --strip-components=2 -C "$BUILD_ROOT/data" "*/data/shaders"
echo "Extracted pre-compiled shaders into data/shaders:"
ls -l "$BUILD_ROOT/data/shaders/"

echo "==> [4/5] Configuring CMake with dist-tiles preset and -DBUILD_SHADERCROSS=OFF..."
cd "$BUILD_ROOT"
cmake --preset dist-tiles \
    -DTESTS=OFF \
    -DBUILD_SHADERCROSS=OFF

echo "==> [5/5] Compiling with $(nproc) ARM64 cores..."
cmake --build --preset dist-tiles -j $(nproc)

echo "==> Assembling distribution packages via CMake install..."
DIST_NAME="cataclysmbn-${VERSION}"
DIST_DIR="/tmp/${DIST_NAME}"
rm -rf "$DIST_DIR"

cmake --install build --prefix "$DIST_DIR"

WORKSPACE_DIR="${GITHUB_WORKSPACE:-/workspace}"
if [ ! -d "$WORKSPACE_DIR" ]; then
    WORKSPACE_DIR="$(pwd)"
fi

# 1. Portable .tar.gz (matching official Cataclysm-BN release layout)
PORTABLE_ARCHIVE="${WORKSPACE_DIR}/cataclysm-bn_${VERSION}_linux-arm64.tar.gz"
echo "Creating portable archive at: $PORTABLE_ARCHIVE"
tar -czvf "$PORTABLE_ARCHIVE" -C /tmp "$DIST_NAME"

# 2. Installable .deb package
PKG_NAME="cataclysm-bn_${VERSION}_arm64"
DEB_STAGING="/tmp/${PKG_NAME}"
rm -rf "$DEB_STAGING"

mkdir -p "$DEB_STAGING/DEBIAN"
mkdir -p "$DEB_STAGING/usr/games"
mkdir -p "$DEB_STAGING/usr/lib/cataclysm-bn"
mkdir -p "$DEB_STAGING/usr/share/cataclysm-bn"
mkdir -p "$DEB_STAGING/usr/share/applications"
mkdir -p "$DEB_STAGING/usr/share/icons/hicolor/128x128/apps"

# Copy the entire clean installed distribution tree into /usr/share/cataclysm-bn
cp -r "$DIST_DIR"/* "$DEB_STAGING/usr/share/cataclysm-bn/"
chmod +x "$DEB_STAGING/usr/share/cataclysm-bn/cataclysm-bn-tiles"
chmod +x "$DEB_STAGING/usr/share/cataclysm-bn/cataclysm-launcher"

# Launcher wrapper in /usr/games
cat << 'RUNNER' > "$DEB_STAGING/usr/games/cataclysm-bn"
#!/usr/bin/env bash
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

cat << CTRL > "$DEB_STAGING/DEBIAN/control"
Package: cataclysm-bn
Version: ${VERSION}
Section: games
Priority: optional
Architecture: arm64
Maintainer: Raymond Yeung <raymond.yeung@outlook.com.au>
Depends: libc6 (>= 2.36), libgcc-s1, libstdc++6, libsqlite3-0, zlib1g, libfreetype6, libvorbisfile3, libflac12, libx11-6, libwayland-client0, libasound2, libpulse0
Description: Cataclysm: Bright Nights (Native ARM64 Build)
 Turn-based survival game set in a post-apocalyptic world.
 Built natively for ARM64 Linux / ChromeOS Crostini with SDL3 tiles and sound.
CTRL

fakeroot dpkg-deb --build "$DEB_STAGING" "${WORKSPACE_DIR}/${PKG_NAME}.deb"

echo "Build and packaging completed successfully!"
ls -lh "${WORKSPACE_DIR}/${PKG_NAME}.deb" "$PORTABLE_ARCHIVE"
