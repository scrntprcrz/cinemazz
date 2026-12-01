# cinemazz

A native Apple TV app for discovering and watching movies and TV shows, with personalized recommendations powered by on-device AI.

Built with SwiftUI, designed for tvOS and the Siri Remote.

## Features

- Movie and TV show discovery across multiple catalogs.
- Search, filters and new releases.
- Personalized recommendations using Laya and Core ML.
- Direct and torrent streaming with AVPlayer and VLC.
- Automatic source fallback.
- Audio and subtitle selection with manual synchronization.
- Favorites, viewing history and genre preferences.
- Local AI processing without a separate server.

## Screenshots

| Home | New Releases |
| --- | --- |
| ![Home](assets/screenshots/tab-home.png) | ![New Releases](assets/screenshots/tab-new.png) |

| Search | Library |
| --- | --- |
| ![Search](assets/screenshots/search-rick-morty.png) | ![Library](assets/screenshots/tab-library.png) |

| Recommendations | Player |
| --- | --- |
| ![Recommendations](assets/screenshots/preguntas.png) | ![Player](assets/screenshots/player-coyote.png) |

## Getting Started

The project requires an Apple Silicon Mac, Xcode, Python 3 and tvOS 18 or later.

Clone the repository and run the model preparation script located at `Scripts/prepare-laya.py`. It downloads and prepares the Laya model locally.

Open `cinemazz.xcodeproj`, configure your development team and bundle identifiers for the app and test targets, select your Apple TV and run the project.

The playback frameworks are already included.

## Built With

- Swift and SwiftUI
- AVPlayer and VLCKit
- libtorrent
- Laya and Core ML
- XCTest

## About

cinemazz is an experimental project exploring native media playback, content discovery and local AI recommendations on Apple TV.

Recommendations are processed on the device. Catalog and playback availability depend on external providers.

The project does not host media content. Use sources you are authorized to access.

## Acknowledgments

Thanks to the open-source projects behind cinemazz, including Laya, libtorrent, VLCKit, Boost and Magnetio.

See [third-party notices](Vendor/THIRD-PARTY-NOTICES.md) for component licenses and attribution. No repository-wide license has been selected.
