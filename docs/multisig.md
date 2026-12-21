# Monero multisig in Cake Wallet

**Development preview for disposable test groups.** This implementation has no production approval. The laboratory has earlier demonstrations and design notes. Verify each revision independently before making claims about cryptography, interoperability or device behavior.

## Where the code lives

| Responsibility | Starting point |
|---|---|
| Native protocol, group lifecycle, chain state and payment coordination | [Monero Multisig SDK](../packages/monero_multisig/README.md) |
| Device storage, user consent, screens and coordination between phones | [Flutter adapter](../packages/cake_multisig/README.md) |
| Link discovery and comparison of verification symbols | [Nearby](guardian_nearby.md) |
| Monero node, proxy policy and app authentication | [Application host](../lib/multisig/multisig_host.dart) |
| Pending and confirmed balances, actions and history | [Wallet views](../lib/new-ui/widgets/coins_page/multisig) |
| Feature availability | [Feature flags](../lib/utils/feature_flag.dart) |

## What to check

Open the multisig section in a Monero wallet on iOS. Use a disposable 2-of-3 group. Compare the membership, quorum and group identifier on all three devices. Keep a separate backup for each participant and test that each backup restores the intended membership.

Review a test payment on both signing devices. Reject one proposal, interrupt another during signing and reopen both stores. Confirm that outstanding operations still have their reservations, including after a chain rollback. Complete an approved payment on a local test chain and reconcile the non-signing participant. Check pending and confirmed balances separately.

Each host owns its network policy. Cake Wallet supplies its node and proxy settings. The Cupcake host has its own network consent. A nearby link alone does not sync a member with the chain. Signing produces transaction bytes. Track submission and confirmation as separate events.

## Verification levels

* Run `python3 tool/verify.py` inside the standalone SDK to exercise the SDK contracts, native tests and a synthetic chain. See the [SDK guide](../packages/monero_multisig/README.md) for prerequisites.
* With `monerod` installed and local sockets available, run `python3 tool/regtest.py` from that same directory. It creates a disposable offline chain. Keep it separate from production nodes and data directories.
* From the Flutter adapter with its matching native library, run `flutter test test/node_connection_test.dart` on a host permitting local sockets. To exercise `test/group_signing_test.dart` and `test/regtest_test.dart`, point `MONEROD_URL` to a dedicated local regtest process. Only use disposable data. A skipped suite is pending.
* Follow the [device acceptance guide](community/TESTING.md). Check a device restart, explicit user cancellation, authority to spend, local network permissions, a second device and an independent restore.

An independent review must cover both the core and its host assumptions. No assurance about the current revision follows from earlier screenshots, synthetic checks or earlier internal reviews.
