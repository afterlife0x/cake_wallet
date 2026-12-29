# Guardians in Cake Wallet

Guardians is a recovery feature in the [afterlife0x Cake Wallet fork](https://github.com/afterlife0x/cake_wallet/tree/main). Start from `main` for the complete app example. The fork contains both the Dart SDK and Cake Wallet's compatibility adapter.

## Create and restore a backup

Use an unfunded, disposable software Monero wallet. The reference app exposes Guardians on supported mainnet wallets and requires at least three shares to recover. It reads both [share formats](format.md) and still writes format 1, because older versions of Cupcake refuse format 2.

1. In Cake Wallet, open **Settings → Guardians**. Set **Guardians** and **Required to recover** to **3**, then tap **Create guardian shares**.
2. Export each share separately using the protection offered by the app. Keep the three exports in separate test locations.
3. On a clean test installation, open **Restore → Guardians** and import two distinct shares through **Choose .cake files**. Confirm that recovery is unavailable. Import the third, complete the restore, and compare the restored wallet's address with the address recorded before the test.

<p>
  <img src="https://github.com/afterlife0x/cake_wallet/blob/main/docs/community/04-choose-recovery-threshold.png?raw=true" width="220" alt="Cake Wallet Guardians setup with three Guardians and all three required to recover">
  <img src="https://github.com/afterlife0x/cake_wallet/blob/main/docs/community/12-import-recovery-shares.png?raw=true" width="220" alt="Cake Wallet recovery options including Choose .cake files">
</p>

Screens of the Cake Wallet fork. See the [Guardians gallery](https://github.com/afterlife0x/cake_wallet/tree/main#guardians).

```mermaid
flowchart LR
    A["Cake Wallet creates a backup"] --> B["SDK splits the recovery secret"]
    B --> C["Three separately stored shares"]
    C --> D["Cake Wallet imports three distinct shares"]
    D --> E["SDK reconstructs the secret"]
    E --> F["Cake Wallet verifies the wallet identity before restoring"]
```

## Read the integration

| What to follow | Source |
|---|---|
| Share creation and reconstruction as called by Cake Wallet | [Compatibility adapter](https://github.com/afterlife0x/cake_wallet/tree/main/packages/cake_recovery_engine) |
| Wallet-specific key derivation and identity check | [GuardianKeys](https://github.com/afterlife0x/cake_wallet/blob/main/lib/core/guardian_recovery/guardian_keys.dart) |
| Export protection, file and QR flows, and optional Cupcake custody | [Guardians implementation notes](https://github.com/afterlife0x/cake_wallet/blob/main/docs/guardians.md) |

For a standalone integration, start with the [Dart example](../example/recover.dart), which supplies a synthetic identity to `ThresholdRecovery`. Cake Wallet uses the compatibility adapter and makes its wallet identity check at the app layer.
