# LATENT · 潜影

**SpektraLab for HarmonyOS NEXT** — a film darkroom in your pocket.

[中文](README.md) · **English** · [Contributing](CONTRIBUTING.md)

LATENT is a native HarmonyOS imaging app written in ArkTS / ArkUI. It brings the open-source
[SpektraLab](https://github.com/JamesQiu2005/SpektraLab) film and paper simulation engine to
HarmonyOS: import a RAW file, pick a film and a paper, and seconds later you get an image modelled
after the physical process — 81 wavelengths travelling through the dye layers, with grain, halation
and coupler effects computed at the micron scale of the frame, instead of a LUT being mapped on top.

- Version: **0.59.36** (bundle `com.latentfilm.app`)
- Target: HarmonyOS NEXT (HarmonyOS 6.1.1 / API 24)
- License: **GPL-3.0**

## Screenshots

| Library | Editor (Materials · split view) | Market (film wall) | Presets |
|:--:|:--:|:--:|:--:|
| <img src="docs/screenshots/01-home.jpg" width="200" alt="Library"> | <img src="docs/screenshots/02-editor.jpg" width="200" alt="Editor"> | <img src="docs/screenshots/03-market.jpg" width="200" alt="Market"> | <img src="docs/screenshots/04-recipe.jpg" width="200" alt="Presets"> |

## Features

### Import and decoding

- **RAW**: `.DNG` `.CR2` `.CR3` `.NEF` `.ARW` `.SRF` `.SR2` `.ORF` `.RAF` `.RW2` `.PEF` `.SRW`
  — decoded natively by LibRaw, 2×2 Bayer and linear DNG supported; non-RAW files fall back to
  the system Image Kit
- **Bitmaps**: `.JPG` `.TIFF` imported directly
- Two import paths (photo picker / file browser); the print illumination solve (`spk_solve`) runs on
  import, so you can swap images at any time without restarting

### Materials (films and papers)

- **34 official profiles** across seven physical categories: **colour negative / colour reversal /
  black-and-white negative / motion picture negative / colour paper / black-and-white paper /
  print film**
- Material detail page: curves, speed and recommended usage for each profile
- A "no film" mode that runs the paper chain only, for pure black-and-white printing

### Four editor tabs: Materials · Print · Capture · Grade

- **Print**: exposure, exposure compensation, latitude, local contrast, development gamma, pre-flash,
  coupling amount, highlight rolloff, shadow lift, black/white point correction, layered grain and
  grain amount, halation (amount / diffusion / anti-halation removal), flare, scanner defocus /
  scanner aperture, filters, light source
- **Capture**: frame format and film-edge scale, lens-related parameters
- **Grade**: HSL three-way, brightness, saturation, local contrast and other conventional grading controls
- **Local adjustments**: linear and radial gradient masks, each with its own exposure / brightness /
  saturation / angle / range / feather

### Framing, borders and edge printing

- **10 frame formats**: 135 full frame, 135 half frame, 645, 6×6, 6×7, 6×8, 6×9, XPAN, 6×12, 6×17,
  with film edges proportioned to the real frame
- Crop, rotate, horizontal flip
- Borders: several film-edge styles (including the 135 half-frame diptych), adjustable margins
- Edge printing: position, size, brightness and format (shooting parameters) are configurable

### Presets

- Official presets and my presets: named saving, applying, deleting
- Preset import / export at file level, shareable between devices
- **Batch apply**: select one preset and apply it to a whole batch in one tap

### Export and batch print

- **JPEG · q95 · sRGB**, three output tiers: Share 3400 (3400 px long edge, fastest) /
  Standard original size / High resolution 24MP
- Time and size are estimated before rendering; when GPU memory is short the app falls back to
  3400 px and says so in the UI
- Sharing reuses the already rendered image instead of rendering again
- **Batch print**: export a whole batch as 3400 px long-edge JPEG; cancel means "stop after the
  current item finishes"

### System integration

- Haptic feedback (`ohos.permission.VIBRATE`)
- Automatic grip detection (`ohos.permission.DETECT_GESTURE`)
- Storage management page: clean up sessions, caches and exported files
- Diagnostics page, built-in user guide, privacy statement and about page

## Architecture

```
ArkTS / ArkUI (app/)                 pages, components, view models, services
        │  NAPI wrapper
        ▼
C++ bridge (app/entry/src/main/cpp/) LibRaw decoding + session / render scheduling
        │  static link
        ▼
Vulkan engine (engine-ohos/)         pipeline, film simulation, colour and IO (GPL-3.0)
```

The engine is cross-compiled to OHOS as static libraries (`libspektralab_engine.a` /
`libspektralab_core.a` / `libspk_volk.a`, plus 45 matching SPIR-V shaders) and linked by the NAPI
layer into `liblatent.so`. ArkTS talks to it through native interfaces and view models; the UI never
touches engine memory directly.

## Repository layout

| Path | Contents |
|---|---|
| `app/` | HarmonyOS project: ArkTS pages and components, view models, services, resources (film profiles / LUTs / fonts), app configuration |
| `app/entry/src/main/cpp/` | NAPI bridge and LibRaw integration (`third_party/libraw` is an unmodified LGPL-2.1 import) |
| `engine-ohos/upstream/engine/` | Render engine C++ sources (GPL-3.0): Vulkan pipeline, film simulation, colour and IO |
| `engine-ohos/scripts/` | OHOS cross-compilation, packaging, signing and verification scripts |
| `engine-ohos/patches/` | OHOS port patches for the engine |
| `engine-ohos/tests/` | Engine and ArkTS test suites and gates |
| `docs/screenshots/` | README screenshots (640 px wide JPEG) |

## Building

**Requirements**: DevEco Studio 6.1.1+ (HarmonyOS SDK 6.1.1 / API 24), NDK 6.1.1, JDK 17, and
Git Bash on Windows (all scripts are bash).

```bash
# 1. Locate DevEco / SDK / NDK (defaults can be overridden with same-name environment variables)
source engine-ohos/scripts/env.sh

# 2. Cross-compile engine static libraries and SPIR-V → engine-ohos/build-verify/arm64/
bash engine-ohos/scripts/build-engine.sh --abi arm64

# 3. Build the HAP
bash engine-ohos/scripts/build-hap.sh --app --no-sign   # unsigned: verify it compiles first
bash engine-ohos/scripts/build-hap.sh --app             # signed (configure your own signing first)
```

Alternatively, open `app/` in DevEco Studio, configure automatic signing and press Run.

`app/entry/src/main/cpp/CMakeLists.txt` links `libspektralab_engine.a`, `libspektralab_core.a` and
`libspk_volk.a` from `engine-ohos/build-verify/<abi>/engine/` and includes headers from
`engine-ohos/upstream/engine`, so step 2 is mandatory.

Common scripts:

```bash
bash engine-ohos/scripts/build-engine.sh --abi arm64|x86_64|all   # engine
bash engine-ohos/scripts/build-hap.sh --app --abi x86_64 --no-sign # emulator build (no Vulkan)
bash engine-ohos/scripts/build-hap.sh --app --rebuild-engine       # rebuild engine together
bash engine-ohos/tests/arkts/run.sh                                # ArkTS unit tests
python engine-ohos/scripts/check-invisibles.py .                   # invisible character check
python engine-ohos/scripts/check-ui-compliance.py                  # static UI compliance check
```

## Signing

Use your own certificate: in DevEco Studio open **Project Structure → Signing Configs**, enable
automatic signing or import your own `.p12` / `.cer` / `.p7b`. Signing configuration stays local and
is never committed. For command-line signing, see how `engine-ohos/scripts/build-hap.sh` and
`verify-release.sh` invoke `hap-sign-tool`.

## Privacy

- **No network access**: `ohos.permission.INTERNET` is not requested; images and presets are never uploaded
- Only two normal permissions, both granted at install time:
  `ohos.permission.DETECT_GESTURE` (automatic grip), `ohos.permission.VIBRATE` (haptics)
- No personal data is collected or reported; editing, batch printing and export all happen on device

## Origin and related projects

> This is a community port, not an official upstream release. The render engine comes from
> [andreavolpato/spektrafilm](https://github.com/andreavolpato/spektrafilm); the app shape and
> parameter system follow [SpektraLab](https://github.com/JamesQiu2005/SpektraLab).

| Project | URL | Role in LATENT |
|---|---|---|
| **SpektraLab** | <https://github.com/JamesQiu2005/SpektraLab> | Upstream desktop app: source of film/paper profiles, parameter system and interactions |
| **SpektraLab_library** | <https://github.com/JamesQiu2005/SpektraLab_library> | Upstream shared library: reference implementation for colour, profiles and print chain |
| **spektrafilm** | <https://github.com/andreavolpato/spektrafilm> | Render engine (Vulkan): physical models for film, grain, halation and coupling |
| **SpektraLab for Android** | <https://github.com/SAINTTaiYi/SpektraLab-Android> | Sister port: the Android counterpart, useful as a cross-reference |
| **LibRaw** | <https://github.com/LibRaw/LibRaw> | RAW decoding (LGPL-2.1, vendored as-is) |

## License

This project is released under the **GNU General Public License v3.0**; the full text is in
[`LICENSE`](LICENSE). The render engine is GPL-3.0 as well (see `engine-ohos/upstream/license/`).
The app links it statically, so GPL-3.0 applies to the project as a whole.

### Third-party components

| Component | Location | License |
|---|---|---|
| LibRaw 0.22.2 (vendored) | `app/entry/src/main/cpp/third_party/libraw` | LGPL-2.1 (see `LICENSE.LGPL` in that directory) |
| volk / Vulkan-Headers | `engine-ohos/upstream/engine/third_party` | MIT / Apache-2.0 OR MIT |
| Film profiles, LUTs, fonts and other resources | `app/entry/src/main/resources/rawfile/spk/` | See each source and the upstream projects |

## Credits

- [SpektraLab](https://github.com/JamesQiu2005/SpektraLab) and
  [spektrafilm](https://github.com/andreavolpato/spektrafilm) — film rendering core and parameter system
- [SpektraLab for Android](https://github.com/SAINTTaiYi/SpektraLab-Android) — cross-reference for the port
- [LibRaw](https://github.com/LibRaw/LibRaw) — RAW decoding
- [volk](https://github.com/zeux/volk) — Vulkan function loader

## Feedback

Issues and pull requests are welcome at
[Issues](https://github.com/JIULEEE/LATENT/issues).
