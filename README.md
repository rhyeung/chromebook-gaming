# ARM64 ChromeOS Game Porting & Build Guide

Automated CI/CD build pipelines, native `.deb` / `.tar.gz` packaging, and Android universal `.apk` conversion for gaming on ARM64 Chromebooks running Linux (Crostini) and Android runtime.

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

This repository uses GitHub Actions to compile games natively for ARM64 and convert official upstream Android App Bundles into universal APKs:

- **Free Native ARM64 Runners** (`ubuntu-24.04-arm` - 4 vCPUs, 16 GB RAM) for compiling Linux `.deb` packages and `.tar.gz` portable archives.
- **Parallel Android Runner** (`ubuntu-latest`) using Google `bundletool` and `aapt2` to convert official `.aab` bundles into ready-to-sideload `.apk` files.
- **Resilient Unified Release**: Packages are published together to GitHub Releases under tag `cataclysm-bn-<version>`. If one platform encounters an unexpected issue, successful builds are still published without blocking the release.

### Workflow Triggering

All pipelines are triggered **on-demand (manually)** via GitHub Actions `workflow_dispatch`:

| Game | Workflow File | Trigger Mode | Outputs |
| :--- | :--- | :--- | :--- |
| **Cataclysm: Bright Nights** | [`build-cataclysm-bn.yml`](.github/workflows/build-cataclysm-bn.yml) | Manual (`workflow_dispatch`) | `.deb` / `.tar.gz` (ARM64 Bookworm & x64 Trixie), `.apk` (Android Universal) |
| **OpenXcom Extended (`oxce-plus`)** | [`build-openxcom.yml`](.github/workflows/build-openxcom.yml) | Manual (`workflow_dispatch`) | `.deb` / `.tar.gz` (x64 Trixie & ARM64 Bookworm) |
| **Jagged Alliance 2 (Stracciatella)** | [`build-ja2.yml`](.github/workflows/build-ja2.yml) | Manual (`workflow_dispatch`) | `.deb` / `.tar.gz` (x64 Trixie & ARM64 Bookworm) |
| **Fallout 1 CE (`fallout1-ce`)** | [`build-fallout1-ce.yml`](.github/workflows/build-fallout1-ce.yml) | Manual (`workflow_dispatch`) | `.deb` / `.tar.gz` (x64 Trixie & ARM64 Bookworm) |
| **Fallout 2 CE (`fallout2-ce`)** | [`build-fallout2-ce.yml`](.github/workflows/build-fallout2-ce.yml) | Manual (`workflow_dispatch`) | `.deb` / `.tar.gz` (x64 Trixie & ARM64 Bookworm) |

#### How to Trigger a Build (GitHub UI):
1. Navigate to the **Actions** tab in this GitHub repository.
2. Select the workflow (**Build Cataclysm-BN**, **Build OpenXcom (oxce-plus)**, or **Build JA2 Stracciatella**).
3. Click **Run workflow**.
4. *(Optional)* Enter a specific tag/branch (or leave blank for the default/latest release).

#### Triggering & Monitoring via `gh` CLI
```bash
# Cataclysm: Bright Nights (latest or specific tag)
gh workflow run build-cataclysm-bn.yml
gh workflow run build-cataclysm-bn.yml -f version_tag=v0.13.0

# OpenXcom Extended (default oxce-plus or specific branch/tag)
gh workflow run build-openxcom.yml
gh workflow run build-openxcom.yml -f ref=v1.0

# JA2 Stracciatella (latest release or specific tag)
gh workflow run build-ja2.yml
gh workflow run build-ja2.yml -f version_tag=v0.21.0

# Fallout 1 CE (latest release or specific tag)
gh workflow run build-fallout1-ce.yml
gh workflow run build-fallout1-ce.yml -f version_tag=v1.1.0

# Fallout 2 CE (latest release or specific tag)
gh workflow run build-fallout2-ce.yml
gh workflow run build-fallout2-ce.yml -f version_tag=v1.3.0

# List recent runs and watch live progress
gh run list --limit 5
gh run watch <run-id>
```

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

## 2. OpenXcom Extended (`oxce-plus`)

- **Official Repository**: [MeridianOXC/OpenXcom (`oxce-plus`)](https://github.com/MeridianOXC/OpenXcom/tree/oxce-plus)
- **Automated Workflow**: [`.github/workflows/build-openxcom.yml`](.github/workflows/build-openxcom.yml)
- **Build Script**: [`scripts/build-openxcom.sh`](scripts/build-openxcom.sh)
- **Targets**: Linux x64 (Debian 13 Trixie) first, then Linux ARM64 (Debian 12 Bookworm).
- **Note**: Requires original *X-COM: UFO Defense* / *Terror from the Deep* game data files in `~/.local/share/openxcom/`.

---

## 3. Jagged Alliance 2 (JA2 Stracciatella)

- **Official Repository**: [ja2-stracciatella/ja2-stracciatella](https://github.com/ja2-stracciatella/ja2-stracciatella)
- **Automated Workflow**: [`.github/workflows/build-ja2.yml`](.github/workflows/build-ja2.yml)
- **Build Script**: [`scripts/build-ja2.sh`](scripts/build-ja2.sh)
- **Targets**: Linux x64 (Debian 13 Trixie) first, then Linux ARM64 (Debian 12 Bookworm) with bundled SDL3 (`-DBUILD_SDL_LIB=ON`).
- **Note**: Requires original *Jagged Alliance 2* game data files. (Android `.apk` is already provided by upstream releases.)

---

## 4. Fallout 1 & 2 CE (`fallout1-ce` / `fallout2-ce`)

- **Official Repositories**: [alexbatalov/fallout1-ce](https://github.com/alexbatalov/fallout1-ce) | [alexbatalov/fallout2-ce](https://github.com/alexbatalov/fallout2-ce)
- **Automated Workflows**: [`.github/workflows/build-fallout1-ce.yml`](.github/workflows/build-fallout1-ce.yml) | [`.github/workflows/build-fallout2-ce.yml`](.github/workflows/build-fallout2-ce.yml)
- **Build Script**: [`scripts/build-fallout-ce.sh`](scripts/build-fallout-ce.sh)
- **Targets**: Linux x64 (Debian 13 Trixie) and Linux ARM64 (Debian 12 Bookworm).
- **Note**: Requires original *Fallout* / *Fallout 2* data files (`master.dat`, `critter.dat`, `data/`). (Android `.apk` is already provided by upstream releases.)

---

## Android AAB to Universal APK Conversion

If running locally on a system with Java and Android SDK tools installed:

```bash
./scripts/convert-android-apk.sh "v0.13.0" "0.13.0"
```

The script fetches Google `bundletool`, creates a signing keystore on the fly, downloads the official upstream `.aab`, and outputs `cataclysm-bn_<version>_android-universal.apk`.

---

## Build Package Cleanup

Once all target games have been compiled and packaged into `.deb` installers, remove all non-runtime build tools and `-dev` header packages using the tracked package list:

```bash
sudo apt purge -y $(grep -v '^#' /home/z/projects/build-packages-log.txt)
sudo apt autoremove --purge -y
```

---

## Post-Install Setup (Debian 13 Trixie ARM64 / Crostini)

After installing the `.deb` packages with `sudo apt install ./<package>.deb`, complete these steps for each game:

### OpenXcom Extended (`openxcom`)
- **Data directories:** `~/.local/share/openxcom/UFO/` and `~/.local/share/openxcom/TFTD/`
- **Launch:** `openxcom`

### Jagged Alliance 2 Stracciatella (`ja2`)
- **Data directory:** `~/Games/ja2/Data/`
- **Config (`~/.ja2/ja2.json`):**
  ```json
  {
    "game_dir": "~/Games/ja2"
  }
  ```
- **Required symlink** (so `/usr/bin/ja2` finds `externalized/`):
  ```bash
  sudo ln -sfn /usr/share/ja2/externalized /usr/bin/externalized
  ```
- **Launch:** `ja2`

### Fallout 1 & 2 CE (`fallout1-ce` / `fallout2-ce`)
- **Data directory:** `~/Games/fallout1/` (ensure `master.dat`, `critter.dat`, and `data/` are lowercase)
- **Launch** (with Crostini relative mouse warp fix):
  ```bash
  cd ~/Games/fallout1 && SDL_MOUSE_RELATIVE_MODE_WARP=1 fallout1-ce
  ```
