<p align="center">
  <img src="Cyanide/Assets.xcassets/AppIcon.appiconset/icon-ios-1024x1024.png" alt="Penumbra icon: a dark disc with a glowing crescent" width="128">
</p>

<h1 align="center">Penumbra</h1>

<p align="center">A semi-jailbreak for iOS 27.0 to 27.2.1.</p>

<p align="center">
  <a href="https://github.com/TararaDotJoshua/penumbra/releases/latest"><img src="https://img.shields.io/github/v/release/TararaDotJoshua/penumbra" alt="Latest release"></a>
  <a href="https://github.com/TararaDotJoshua/penumbra/actions/workflows/build-ipa.yml"><img src="https://github.com/TararaDotJoshua/penumbra/actions/workflows/build-ipa.yml/badge.svg?branch=main" alt="Build status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License: AGPL-3.0"></a>
</p>

<p align="center">English | <a href="README.zh-CN.md">简体中文</a></p>

Penumbra pairs the [Terminus](https://github.com/Revealer-team/Terminus) kernel
read/write primitive with the
[Cyanide](https://github.com/kolbicz/Cyanide-terminus) tweak layer. You get
SpringBoard tweaks, file tools and system tools in a native SwiftUI app.

> [!WARNING]
> A run can crash or restart your device, and some tools change system files
> that stay changed after a restart. Back up first, and use it only on a device
> you own.

## What it does and doesn't do

| Works on iOS 27 | Not available |
| --- | --- |
| Kernel read/write for the current boot | SPTM/PPL bypass |
| One-shot SpringBoard tweaks, such as App Switcher Grid | Running unsigned code |
| Process Viewer, System Info and File Browser | Bootstrap or package manager |
| OTA update blocking | Writing to the system volume |

A respring or restart ends the session, and you activate again.

Some features are visible but turned off on iOS 27, and the app shows why:

- **Live tweaks:** StatBar, NSBar, NiceBar Lite, Axon Lite, Gravity Lite,
  Themer, SnowBoard Lite, LiveWP, Dynamic Stage Lite, FastLockX Lite,
  QuickLoader and RepoTweaks
- **Features that need another system process:** Force Quit, Location
  Simulator, Powercuff, CarPlay without Siri, JIT Enabler and App Decrypt
- **Not adapted yet:** iPad Dock and SpringBoard Tools

## Compatibility

Both the model and the exact iOS build must match a built-in profile. To find
your build, go to Settings → General → About and tap iOS Version.

| Device | iOS | Status |
| --- | --- | --- |
| iPhone 16 (`iPhone17,3`) | 27.0.1 (`24A446`) | Tested with Penumbra |
| Other iPhone 13 to 18 models, iPhone Duo | 27.0 to 27.2.1, depending on the model | Follows upstream; see the [Beta 4 device list](docs/releases/RELEASE_NOTES_BETA_4.md#supported-iphones-on-ios-27) |
| iPhone 11 family, iPhone SE (2nd generation) | 27.2, 27.2.1 | Tweaks don't work yet; some file tools may |
| iPhone 12 family | Any | Turned off, because kernel access fails |
| iPad | Any | Not supported |
| Any device | 27.3 and later | Not supported; Apple fixed the bug |

## Install

1. Download the IPA from the
   [latest release](https://github.com/TararaDotJoshua/penumbra/releases/latest).
2. The IPA is unsigned. Install it with AltStore or Sideloadly, or sign it with
   your own certificate.
3. Open Penumbra and tap **Activate**.

You can also add this source to AltStore:

```text
https://raw.githubusercontent.com/TararaDotJoshua/penumbra/main/source.json
```

## Build

You need a Mac and Xcode with the iOS 27 SDK.

```sh
git clone https://github.com/TararaDotJoshua/penumbra.git
cd penumbra
./build.sh
```

This writes an unsigned arm64e IPA to `build/Penumbra-<version>.ipa`. To build
in Xcode instead, open `Cyanide.xcodeproj` and use the **Cyanide** scheme.

Run the tests with `./scripts/run-tests.sh`. They don't need a device.

## Project layout

| Path | Contents |
| --- | --- |
| `Cyanide/` | App, tweaks and tools |
| `Cyanide/Penumbra/` | Penumbra's SwiftUI interface |
| `Cyanide/terminus/` | Embedded Terminus kernel read/write and device profiles |
| `Cyanide/kexploit/` | Kernel access glue and the Terminus backend |
| `CyanideControls/` | Control Center extension |
| `scripts/`, `tests/` | Build and release scripts, and host-side tests |
| `docs/` | Past release notes and the upstream README |

The Xcode project and folders keep the Cyanide name so upstream changes are
easier to merge.

## Contributing

Bug reports and device test results are welcome. See
[CONTRIBUTING.md](CONTRIBUTING.md), and [SECURITY.md](SECURITY.md) for private
reports.

## Credits

Penumbra builds on other people's work:

- [Terminus](https://github.com/Revealer-team/Terminus) by the Revealer team:
  kernel read/write
- [Cyanide-terminus](https://github.com/kolbicz/Cyanide-terminus) by Kolbicz:
  tweak layer and iOS 27 support
- [Cyanide](https://github.com/zeroxjf/cyanide) by zeroxjf: the original app
- [SemiJB27](https://github.com/mingzi88066/SemiJB27) by mingzi88066: the
  project Penumbra started from
- [Mariaax/penumbra](https://github.com/Mariaax/penumbra): the upstream
  Penumbra repository, with work by soci-art and others

The [upstream README](docs/upstream/README.md) and the
[Beta 4 notes](docs/releases/RELEASE_NOTES_BETA_4.md#credits) credit the authors
of individual tweaks and tools.

## License

Penumbra is licensed under [AGPL-3.0](LICENSE). The parts derived from Terminus
are under [GPL-3.0](Cyanide/terminus/LICENSE-Terminus-GPL-3.0.txt), as described
in the [Terminus notice](Cyanide/terminus/NOTICE-Terminus.txt). Other
third-party components keep their own licenses.
