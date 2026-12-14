# OpenHaylou for iOS & macOS

[![build](https://img.shields.io/github/actions/workflow/status/thebakercat/openhaylou-ios/ci.yml?style=flat-square&label=build)](https://github.com/TheBakerCat/openhaylou-ios/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/thebakercat/openhaylou-ios?style=flat-square&color=555)](https://github.com/TheBakerCat/openhaylou-ios/releases)
[![license](https://img.shields.io/badge/license-BSD--3--Clause-555?style=flat-square)](LICENSE)
[![Telegram](https://telegram-badge.vercel.app/api/telegram-badge?channelId=@thebakerc_at&style=flat-square)](https://t.me/thebakerc_at)

> [!NOTE]
> Most of this codebase was written with AI. If you find this unacceptable and are experiencing butthurt, feel free to leave this repository and write your own absolutely true implementation.

Native Swift companion app for stock Haylou headphones/earbuds and devices running [phon-fw](https://github.com/TheBakerCat/phon-fw), backed by [libphon](https://github.com/TheBakerCat/libphon).

## Structure

- `OpenHaylouKit` — Bluetooth LE (`CoreBluetooth`) and Classic (`ExternalAccessory`) transport, device state store, and OTA orchestration via `CPhon`.
- `OpenHaylouUI` — SwiftUI interface for iOS and macOS.
- `OpenHaylouApp` — Xcode app target (`OpenHaylou.xcodeproj`).
- `deps/libphon` — Git submodule providing `CPhon` and `phon-proto`.

## Download

Prebuilt archives are available on the [Releases](https://github.com/TheBakerCat/openhaylou-ios/releases) page.

## Build & test

```bash
git clone --recursive https://github.com/TheBakerCat/openhaylou-ios.git
cd openhaylou-ios

swift test --no-parallel

xcodebuild -project OpenHaylou.xcodeproj \
  -scheme OpenHaylouApp \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

## Related projects

- Firmware: [phon-fw](https://github.com/TheBakerCat/phon-fw) · Library: [libphon](https://github.com/TheBakerCat/libphon)
- Other platforms: [Android](https://github.com/TheBakerCat/openhaylou-android) · [Desktop](https://github.com/TheBakerCat/openhaylou-desktop)

## License

BSD-3-Clause. See [`LICENSE`](LICENSE).
