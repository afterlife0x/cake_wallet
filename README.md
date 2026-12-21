# Cake Wallet · Community integrations

**Development preview for review.** Use disposable wallets, synthetic recovery material and local test chains. Independent cryptographic review, signed device validation and production approval are pending.

This is an unofficial reference fork by [@afterlife0x](https://github.com/afterlife0x). [Cupcake example](https://github.com/afterlife0x/cupcake/tree/main) · [Upstream README](UPSTREAM.md) · [Verification guide](docs/community/TESTING.md)

The images below show earlier laboratory builds. They illustrate the interaction. They are separate from test results for this revision.

![Two phones progressing from discovery to symbol comparison and custody confirmation](docs/community/nearby.gif)

[Text description of Nearby](#nearby) · [Open the animation separately](docs/community/nearby.gif)

| Component | Independent project | Source snapshot |
|---|---|---|
| Guardians | [Dart SDK](https://github.com/afterlife0x/threshold_recovery) | [`cdbc9424978b`](https://github.com/afterlife0x/threshold_recovery/commit/cdbc9424978bc7af7c8eb7fff9c97bdd64f4fccd) |
| Nearby | [Dart SDK](https://github.com/afterlife0x/nearby_protocol) | [`7601c01a5b2f`](https://github.com/afterlife0x/nearby_protocol/commit/7601c01a5b2f4a0dcf3de16f959c02715c3b5a5f) |
| Monero multisig | [Dart SDK](https://github.com/afterlife0x/monero_multisig) | [`028a70244a61`](https://github.com/afterlife0x/monero_multisig/commit/028a70244a611d483f48bc1354b6d8dc51fbffd3) |
| Market widgets for iOS | [Swift integration](https://github.com/afterlife0x/market_widgets_ios) | [`59260f4283ef`](https://github.com/afterlife0x/market_widgets_ios/commit/59260f4283ef7dbd4c5aa193c21521177023ea62) |

## Build the reference

Use the [upstream instructions](UPSTREAM.md) for the application flavor and native dependencies. The Dart packages under `packages/` are source snapshots, so building a feature does not download the three community repositories. Keep the adjacent SDK and adapter directories together.

The [Flutter 3.50.1 lockfiles](docs/community/locks/README.md) record the Monero and multi-currency resolutions used for local validation.

## Guardians

Create a threshold backup in Cake Wallet, hand separate shares to custodians and recover only after verifying the wallet identity. Cupcake can retain a protected share while offline.

[Recovery adapter](packages/cake_recovery_engine) · [Guardian flow](docs/guardians.md)

<p align="center">
  <img src="docs/community/04-choose-recovery-threshold.png" width="205" alt="Cake Wallet · Choose the threshold">
  <img src="docs/community/06-export-protection.png" width="205" alt="Protect an export">
</p>

<p align="center">
  <img src="docs/community/10-cupcake-offline-guardians.png" width="205" alt="Cupcake · Manage custody">
  <img src="docs/community/12-import-recovery-shares.png" width="205" alt="Cake Wallet · Restore from shares">
</p>

## Nearby

The two devices discover each other, display the comparison symbols and exchange a receipt. Both people must compare every symbol on their respective screens before confirming.

[iOS adapter](packages/cake_nearby) · [Custody exchange](docs/guardian_nearby.md)

<p align="center">
  <img src="docs/community/14-nearby-touch-owner.png" width="205" alt="Cake Wallet · Connect">
  <img src="docs/community/16-nearby-symbols-owner.png" width="205" alt="Owner · Compare all symbols">
</p>

<p align="center">
  <img src="docs/community/17-nearby-symbols-custodian.png" width="205" alt="Custodian · Compare all symbols">
  <img src="docs/community/19-nearby-confirmation-custodian.png" width="205" alt="Cupcake · Confirm custody">
</p>

## Monero multisig

Create a test group, verify the membership on every device and ask another member to review a payment. Each signer must review the destination, amount, fee and network before consenting.

[Flutter adapter](packages/cake_multisig) · [Integration notes](docs/multisig.md)

<p align="center">
  <img src="docs/community/m08-create-group.png" width="205" alt="Cake Wallet · Create a group">
  <img src="docs/community/c04-cupcake-offline.png" width="205" alt="Cupcake · Choose network policy">
  <img src="docs/community/c08-cupcake-join.png" width="205" alt="Cupcake · Review membership">
</p>

<p align="center">
  <img src="docs/community/m13-created.png" width="205" alt="Cake Wallet · Group created">
  <img src="docs/community/m22-waiting-approval.png" width="205" alt="Cake Wallet · Request approval">
  <img src="docs/community/c14-cupcake-signed.png" width="205" alt="Cupcake · Return a signature">
</p>

## Market widgets for iOS

The app publishes public market snapshots to WidgetKit. The extension supports an asset price and a watchlist. Keep holdings, receiving addresses and wallet names out of the App Group.

[WidgetKit extension](ios/CakeWidgets) · [Shared store](ios/WidgetShared)

## Project boundaries

This fork is independent of Cake Labs and the Monero project. Product names and icons identify the reference applications. The original source license and third-party notices apply. The standalone SDK repositories contain no application screenshots or brand assets.
