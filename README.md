# OpenHaylou iOS & macOS Companion

Native Swift 6 / SwiftUI companion application for **OpenHaylou** stock headphones and **Phon** open firmware devices, designed with Apple Human Interface Guidelines and Liquid Glass surfaces.

## Architecture

- **`OpenHaylouKit`**: Bluetooth LE (`CoreBluetooth`) and Classic (`ExternalAccessory`) transport layer, device state store, telemetry decoding, and `.phonota` firmware update orchestration backed directly by `CPhon` from [`libphon`](../libphon).
- **`OpenHaylouUI`**: Native SwiftUI views using Liquid Glass styling (`GlassEffectContainer`, semantic system materials) across iOS and macOS.
- **`OpenHaylouApp`**: Xcode project (`OpenHaylou.xcodeproj`, bundle ID `org.openhaylou.ios`).
- **`deps/libphon`**: Git submodule providing the native SwiftPM `CPhon` target (recursively pulling `deps/phon-proto`).

## Building & Testing

```bash
git clone --recursive <repo-url>
cd openhaylou-ios

# Run SwiftPM unit & simulated peer tests
swift test --no-parallel

# Build iOS Simulator target
xcodebuild -project OpenHaylou.xcodeproj \
  -scheme OpenHaylouApp \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

## License

Licensed under the [3-Clause BSD License](LICENSE).
