import Flutter

public class CakeNearbyPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "cake.nearby", binaryMessenger: registrar.messenger())
    let link = NearbyLink(channel: channel)
    channel.setMethodCallHandler { call, result in link.handle(call, result: result) }
    // The coordinator's multi-device side, on its own channel: the
    // single-peer link above is unchanged.
    let hubChannel = FlutterMethodChannel(
      name: "cake.nearby.hub", binaryMessenger: registrar.messenger())
    let hub = NearbyHub(channel: hubChannel)
    hubChannel.setMethodCallHandler { call, result in hub.handle(call, result: result) }

    for isHub in [false, true] {
      let lanChannel = FlutterMethodChannel(
        name: isHub ? "cake.nearby.lan.hub" : "cake.nearby.lan", binaryMessenger: registrar.messenger())
      let driver = NearbyLan(channel: lanChannel, hub: isHub)
      lanChannel.setMethodCallHandler { call, result in driver.handle(call, result: result) }
    }

    // Bluetooth LE (docs/bluetooth.md). Core Bluetooth starts only when a session does.
    for isHub in [false, true] {
      let bleChannel = FlutterMethodChannel(
        name: isHub ? "cake.nearby.ble.hub" : "cake.nearby.ble", binaryMessenger: registrar.messenger())
      let driver = NearbyBle(channel: bleChannel, hub: isHub)
      bleChannel.setMethodCallHandler { call, result in driver.handle(call, result: result) }
    }
  }
}
