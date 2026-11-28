# ARM64 ChromeOS Game Porting & Build Guide

Automated CI/CD build pipelines, native `.deb` / `.tar.gz` packaging, and build recipes for gaming on ARM64 Chromebooks running Linux (Crostini).

---

## Target Hardware & Environment

- **Device Architecture**: ARM64 / aarch64 (ARMv8 big.LITTLE)
- **CPU**: 4 Cores (2x Cortex-A72 high-performance cores + 2x Cortex-A53 efficiency cores)
- **Memory (RAM)**: 4.0 GB physical (~2.7 GB allocated to Crostini VM container)
- **Storage**: 10.0 GB assigned virtual disk (`/dev/vdc`)
- **Host OS**: ChromeOS (Milestone 125)
- **Linux Environment**: Debian GNU/Linux 12 (Bookworm) via Crostini container (`penguin`)
- **Kernel**: Linux 6.6.25 (ChromeOS KVM kernel)

---

## Automated CI/CD Release Pipelines

This repository uses **free GitHub Actions native ARM64 runners** (`ubuntu-24.04-arm` - 4 vCPUs, 16 GB RAM) to automatically compile games in the cloud and publish native `.deb` packages and portable `.tar.gz` archives to GitHub Releases.

### Release & Tracking Schedule

Each game has its own dedicated, isolated workflow in `.github/workflows/`. Schedulers are staggered daily to avoid resource contention and remain 100% within free API and runner limits:

| Game | Workflow File | Trigger Schedule | Upstream Tracking |
| :--- | :--- | :--- | :--- |
| **Cataclysm: Bright Nights** | [`build-cataclysm-bn.yml`](.github/workflows/build-cataclysm-bn.yml) | Daily @ 04:15 UTC | Checks `cataclysmbn/Cataclysm-BN` releases |
| *Game 2 (Upcoming)* | `build-<game2>.yml` | Daily @ 04:30 UTC | Staggered offset (+15m) |
| *Game 3 (Upcoming)* | `build-<game3>.yml` | Daily @ 04:45 UTC | Staggered offset (+30m) |

#### How the Automated Release Detection Works:
1. **Lightweight Check**: Daily at 04:15 UTC, the workflow queries the upstream repository API for the latest published stable release tag (e.g. `v0.13.0`).
2. **Idempotency Gate**: The workflow queries this repository's releases:
   - If a release for that tag **already exists**, the pipeline terminates cleanly in **under 3 seconds** without running a build or consuming resources.
   - If a **new stable release** is detected, the workflow provisions an ARM64 server, compiles the game, packages `.deb` + `.tar.gz`, and attaches them to a new GitHub Release.
3. **Manual Triggering**: You can also trigger a build at any time from the GitHub Actions tab, optionally specifying any custom release tag.

---

## 1. Cataclysm: Bright Nights (Cataclysm-BN)

- **Official Repository**: [cataclysmbn/Cataclysm-BN](https://github.com/cataclysmbn/Cataclysm-BN)
- **Build Configuration**: Tiles (2D graphical) + Audio/Sound, English / Non-translated build (`linux-slim`)
- **Automated Workflow**: [`.github/workflows/build-cataclysm-bn.yml`](.github/workflows/build-cataclysm-bn.yml)

### Local Build Instructions (Debian 12 Bookworm ARM64)

If you prefer to compile manually on the Chromebook instead of downloading the pre-built `.deb`:

#### 1. Install Build Dependencies
```bash
# Compilers, build tools & linkers
sudo apt update && sudo apt install -y --no-install-recommends \
    cmake ninja-build mold clang-22 llvm-22 ccache pkg-config

# X11, Wayland & Audio headers (Required for SDL3 compilation from source)
sudo apt install -y --no-install-recommends \
    libx11-dev libwayland-dev libxkbcommon-dev libxcursor-dev \
    libxi-dev libxrandr-dev libxss-dev libxtst-dev libasound2-dev libpulse-dev

# Compression, font, audio codec and SQLite libraries
sudo apt install -y --no-install-recommends \
    libfreetype-dev zlib1g-dev libvorbis-dev libflac++-dev libsqlite3-dev
```

#### 2. Configure Default Toolchain Alternatives
```bash
sudo update-alternatives --install /usr/bin/clang clang /usr/bin/clang-22 100
sudo update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-22 100
sudo update-alternatives --install /usr/bin/llvm-ar llvm-ar /usr/bin/llvm-ar-22 100
sudo update-alternatives --install /usr/bin/llvm-ranlib llvm-ranlib /usr/bin/llvm-ranlib-22 100
```

#### 3. Build Command
```bash
# Clone source (blobless clone saves bandwidth & disk)
git clone --filter=blob:none https://github.com/cataclysmbn/Cataclysm-BN.git
cd Cataclysm-BN

# Prepare shader placeholders (bypasses x86_64 DirectXShaderCompiler on ARM64)
mkdir -p data/shaders
for hlsl in src/shaders/*.hlsl; do
    base=$(basename "$hlsl" .hlsl)
    touch "data/shaders/${base}.spv"
    touch "data/shaders/${base}.msl"
done

# Configure using linux-slim preset without translations and without Shadercross DXC
cmake --preset linux-slim -DLANGUAGES=none -DBUILD_SHADERCROSS=OFF

# Compile (safe for 4GB RAM with -j 2)
cmake --build --preset linux-slim -j 2
```

#### 4. Run Executable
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
