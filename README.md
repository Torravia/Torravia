<div align="center">
  <a href="https://torravia.com/">
    <img src="docs/assets/torravia-icon.webp" alt="Torravia app icon" width="108" height="108">
  </a>

  <h1>Torravia</h1>

  <p><strong>Native, open-source macOS torrent client powered by libtorrent.</strong></p>

  <p>
    <a href="https://github.com/Torravia/Torravia/releases/latest"><img src="https://img.shields.io/github/v/release/Torravia/Torravia?label=Release&color=0071e3" alt="Latest release"></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-1d1d1f" alt="macOS 14 or newer">
    <img src="https://img.shields.io/badge/Arch-Apple%20silicon%20%26%20Intel-1d1d1f" alt="Apple silicon and Intel">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-34c759" alt="MIT License"></a>
  </p>

  <p>
    <a href="https://torravia.com/">Website</a> ·
    <a href="https://github.com/Torravia/Torravia/releases/latest/download/Torravia.dmg">Download DMG</a> ·
    <a href="https://github.com/Torravia/Torravia-Providers">Community Providers</a> ·
    <a href="https://torravia.com/privacy/">Privacy</a>
  </p>

  <br>

  <img src="docs/assets/torravia-academic-search.webp" alt="Torravia searching CIFAR datasets on Academic Torrents" width="840">
</div>

---

[Torravia](https://torravia.com/) is a native Swift/SwiftUI torrent client for macOS with search providers you choose. **Academic Torrents** is the only bundled provider. Enable community-maintained providers from the separate catalog, open `.torrent` files and magnet links, download with `libtorrent`, and seed files you already have.

Requires **macOS 14 (Sonoma)** or newer. Universal binary supporting **Apple silicon** and **Intel** Macs. *(Windows support is not available yet.)*

## Install for macOS

1. [**Download Torravia.dmg**](https://github.com/Torravia/Torravia/releases/latest/download/Torravia.dmg) from the [latest release](https://github.com/Torravia/Torravia/releases/latest).
2. Open the disk image and drag **Torravia** to **Applications**.
3. Launch Torravia, search Academic Torrents, or drop a `.torrent` file / magnet link into the window.

## Features

- **Native macOS experience:** Built in Swift and SwiftUI on top of `libtorrent` — fast, lightweight, and universal across Apple silicon and Intel.
- **Modular search:** Academic Torrents included out of the box; optional community catalog providers with source links and tracker availability checks.
- **Full transfer control:** `.torrent` files, magnet links, drag-and-drop queueing, pause/resume, and granular bandwidth limits.
- **Seeding & creation:** Create new torrents, seed existing local files, and configure ratio/time seeding limits.
- **Automation & remote control:** RSS download rules and authenticated local browser control with optional HTTPS.

> **Network & privacy transparency:** Search contacts Academic Torrents and any community providers you explicitly enable. External providers run Python code and can make their own network requests. Torrent transfers contact trackers, peers, and DHT nodes from the torrent or magnet metadata. Local browser control stays disabled until turned on in **Settings** (Torravia must remain running). See the [Privacy Policy](https://torravia.com/privacy/).

## Screenshots

| Academic Torrents Search | Quick Search & Drag-and-Drop |
| :---: | :---: |
| <img src="docs/assets/torravia-academic-search.webp" alt="Torravia Academic Torrents search results for CIFAR" width="440"> | <img src="docs/assets/torravia-search.webp" alt="Torravia quick search bar and drag-and-drop torrent target" width="440"> |

## Community search providers

In **Settings → Search**, providers published in the separate [Torravia-Providers](https://github.com/Torravia/Torravia-Providers) repository automatically appear as disabled entries. Use the switches to enable the ones you want.

- The client discovers catalog metadata at startup and every six hours (**Refresh** checks immediately).
- Enabling a community provider requires explicit approval and retrieves its hash-pinned code.
- Changed community code requires renewed approval; if the catalog is unreachable, Torravia retains the last valid cache.
- Python 3 is required only for community providers. There are no arbitrary file/URL import controls.

Only Academic Torrents ships with the app and starts enabled. Provider contributions and publishing happen outside client releases — see the [provider guide](docs/search-providers.md) for usage and implementation details.

## Building from source

Most users should install the prebuilt [macOS `.dmg` release](https://github.com/Torravia/Torravia/releases/latest/download/Torravia.dmg) above. Expand below for local build and validation instructions.

<details>
<summary><strong>Build, run, and validate from source</strong></summary>

### Build and run

Clone the public source:

```sh
git clone https://github.com/Torravia/Torravia.git
cd Torravia
```

Install **Xcode 26** or newer (Swift 6.2+), select it with `xcode-select`, and install **Python 3.12+** (`brew install python`). Open `Torravia.xcodeproj`, choose the **Torravia** scheme, and run — or build from the terminal:

```sh
./build.sh
```

The build installs and launches `/Applications/Torravia.app`. Quit the app before running tests. Local builds use ad-hoc signing; no Apple developer account or private package is needed. For signed distribution, supply your own development team and signing identity in Xcode. Do not distribute a development-signed build.

Matching universal `libtorrent`/OpenSSL libraries and Boost headers are bundled. The build checks the latest stable `libtorrent` release (network access required). If dependencies need updating, install CMake and Boost (`brew install cmake boost`) and follow `scripts/update_libtorrent.py` diagnostics.

### Validate

```sh
python3 scripts/update_libtorrent.py --refresh
xcodebuild test -project Torravia.xcodeproj -scheme Torravia \
  -destination 'platform=macOS' -derivedDataPath .build/DerivedData
python3 Tests/NativeTorrentHelper/UniversalCompatibilityTests.py
```

Native compatibility checks verify the bundle signature, universal slices, local transfers against piece hashes, tracker behavior, and resume state. They run on the host's native architecture by default. Test on physical Apple silicon and Intel Macs for both architectures; Rosetta is optional and requires an explicit `--all-architectures` argument.

</details>

## Project layout

| Path | Responsibility |
| --- | --- |
| `Sources/Torravia` | Native macOS SwiftUI app and bundled Academic Torrents provider |
| `Packages/TorraviaSearch` | Shared provider contracts, result models, and parsing utilities |
| `Sources/NativeTorrentHelper` | Native `libtorrent` engine bridge |
| `docs/` | Provider architecture and usage documentation |

The public project has no private package dependency. Optional private extensions can live in a separately versioned `Private/` checkout, ignored by this repository; public builds and tests do not require it.

## License and contributions

Public Torravia source is MIT licensed. See [LICENSE](LICENSE), [third-party notices](THIRD_PARTY_NOTICES.md), [contributing](CONTRIBUTING.md), and [security reporting](SECURITY.md). Third-party code retains its own license.

Created by [David Arnal](https://davidarnal.tech/) · [torravia.com](https://torravia.com/)
