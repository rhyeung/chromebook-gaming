# ARM64 ChromeOS Game Porting & Build Guide

Build notes, dependency recipes, and packaging instructions for native games compiled on an ARM64 Chromebook under Crostini Linux.

---

## Hardware & Environment Specification

- **Device**: ARM64 Chromebook (Rockchip RK3399 / OP1 or MediaTek ARMv8 big.LITTLE)
- **CPU**: 4 Cores (2x Cortex-A72 high-performance cores + 2x Cortex-A53 efficiency cores) @ 64-bit ARM (`aarch64`)
- **System Memory (RAM)**: 4.0 GB physical (~2.7 GB allocated to Crostini VM container)
- **Storage**: 10.0 GB assigned virtual disk (`/dev/vdc`)
- **Host OS**: ChromeOS (Milestone 125 cros-packages)
- **Linux Environment**: Debian GNU/Linux 12 (Bookworm) via Crostini container (`penguin`)
- **Kernel**: Linux 6.6.25 (ChromeOS KVM container kernel)

---

## 1. Cataclysm: Bright Nights (Cataclysm-BN)

- **Official Repository**: [cataclysmbn/Cataclysm-BN](https://github.com/cataclysmbn/Cataclysm-BN)
- **Target Target**: Tiles (2D graphical) + Audio/Sound, English / Non-translated build (`linux-slim`)

### System Packages Required (Debian 12 Bookworm ARM64)

```bash
# 1. Compilers, build systems and linkers
sudo apt update && sudo apt install -y --no-install-recommends \
    cmake \
    ninja-build \
    ccache \
    mold \
    clang-22 \
    llvm-22 \
    pkg-config

# 2. X11 & Wayland windowing and audio client headers
sudo apt install -y --no-install-recommends \
    libx11-dev \
    libwayland-dev \
    libxkbcommon-dev \
    libxcursor-dev \
    libxi-dev \
    libxrandr-dev \
    libxss-dev \
    libxtst-dev \
    libasound2-dev \
    libpulse-dev

# 3. Codec, compression, font and database libraries
sudo apt install -y --no-install-recommends \
    libfreetype-dev \
    zlib1g-dev \
    libvorbis-dev \
    libflac++-dev \
    libsqlite3-dev
```

### Compiler Alternative Configuration

Register Clang 22 and LLVM 22 tools as the default system toolchain:

```bash
sudo update-alternatives --install /usr/bin/clang clang /usr/bin/clang-22 100
sudo update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-22 100
sudo update-alternatives --install /usr/bin/llvm-ar llvm-ar /usr/bin/llvm-ar-22 100
sudo update-alternatives --install /usr/bin/llvm-ranlib llvm-ranlib /usr/bin/llvm-ranlib-22 100
```

### Build Command

Run inside the cloned repository root:

```bash
# 1. Configure without translations and using the slim preset
cmake --preset linux-slim -DLANGUAGES=none

# 2. Compile using 2 parallel jobs (keeps memory usage safe on 4GB RAM)
cmake --build --preset linux-slim -j 2
```

### Executable Output

```bash
./out/build/linux-slim/cataclysm-tiles
```

---

## Build Package Cleanup

Once all target games have been compiled and packaged into `.deb` installers, remove all non-runtime build tools and `-dev` header packages using the tracked package list:

```bash
sudo apt purge -y $(grep -v '^#' /home/z/projects/build-packages-log.txt)
sudo apt autoremove --purge -y
```
