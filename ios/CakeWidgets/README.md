# Cake market widgets

The current extension targets iOS 17. The Runner app has its own minimum
deployment target. The widget bundle registers CakeAssetPrice, CakePrice
(for existing installations) and CakeWatchlist. Prices support small and
medium families and inline and rectangular accessories. The watchlist shows
up to three or six assets. Selection uses App Intents. XMR is the default
single asset.

## Contract with the app

- The Flutter app sends configuration and public price snapshots through
  `com.cake_wallet/market_widgets`. The bridge in `Runner/AppDelegate.swift`
  writes the App Group cache and asks WidgetKit to reload timelines.
- `WidgetShared/MarketSnapshot.swift` defines the portable App Group cache.
  `WidgetShared/MarketFeed.swift` adds the Cake price service and refresh policy.
  The version 1
  snapshot carries fiat, mode and up to 50 public assets. Keep balances,
  wallet names, addresses and recovery material out of these records.
- In enabled mode the separate service record includes the price API key.
  The extension can request spot prices and 24-hour history itself. Use
  a service credential suitable for distribution to clients. The App Group
  shares it with its members. Check service terms before reuse elsewhere.
- Tor-only mode uses prices supplied by the app. The extension skips direct
  requests in that mode. Disabled mode clears visible data. Neither restricted
  mode stores the service key in the current configuration.
- The app limits a refresh to six asset workers. The extension requests at
  most six distinct symbols. Failure can retain the prior price and original
  timestamp for the same fiat. A failed quote or a quote at least 15 minutes
  old is stale. WidgetKit controls refresh timing.
- The host handles market links through the normal authentication flow.
  Adapt the link scheme, price adapter, asset catalogue and branding when
  reusing this integration. Configure the same CAKE_WIDGET_APP_GROUP for both
  targets and provision each target for it.

## Local checks

Run these commands from the Flutter project directory with Xcode selected.

```sh
xcodebuild -project ios/Runner.xcodeproj -scheme CakeWidgets -configuration Debug \
  -sdk iphoneos -derivedDataPath /tmp/cake-widgets CODE_SIGNING_ALLOWED=NO build
swiftc ios/WidgetShared/MarketSnapshot.swift ios/CakeWidgets/Tests/MarketSnapshotTests.swift -o /tmp/cake-snapshot
/tmp/cake-snapshot
swiftc ios/WidgetShared/*.swift test/native/market_feed_check.swift -o /tmp/cake-feed
/tmp/cake-feed
swiftc ios/WidgetShared/*.swift test/native/market_store_check.swift -o /tmp/cake-store
/tmp/cake-store
flutter test test/market_widget_batch_test.dart test/core/root_resume_auth_test.dart
```

The feed test uses a stub URL protocol. An unsigned build cannot exercise
App Group entitlements. On a signed installation check multiple configurations,
currency changes during a refresh, disabling the service, Tor-only, offline
relaunch, stale transitions, and deep links with a locked and unlocked app.
