# Reference checks

Run these checks in a disposable checkout. A result from a different commit does not verify this revision. Use the README in each independent package for prerequisites.

## Local build

```sh
python3 packages/threshold_recovery/tool/verify.py
python3 packages/nearby_protocol/tool/verify.py
python3 packages/monero_multisig/tool/verify.py
```

Run Flutter tests after generating the application configuration and [compiling the iOS vector assets](../builds/IOS.md#8-prepare-flutter). Use the selected flavor’s provisioned bundle identifiers and local service configuration.

## Device acceptance

* Use isolated application identifiers. Never install a reference build over a real wallet.
* Include an iPhone SE. Check lock and resume, larger type, VoiceOver and interruption during each step.
* Open a wallet and check that Send, Receive, Swap, Scan and the bottom navigation render their icons. Tap each visible action and verify the corresponding screen opens.
* Recover an independently known synthetic identity from enough shares. Refuse an incomplete set and cancel without saving.
* Use two physical devices. Complete the symbol comparison on both, repeat with cancellation, interrupt discovery and reconnect. Verify the receipt after reopening the receiving app.
* For the stagenet walkthrough, use an isolated development build with `--dart-define=hasDevOptions=true`. Open Multisig settings and confirm **Create groups on stagenet** is enabled before creating the test group.
* Run `python3 tool/regtest.py` from the independent SDK following `tool/verify.py`. Use three separate test participants for a 2-of-3 ceremony. Exercise a rejected payment, a restart during signing and a successful test payment.
* Confirm the same identifier on all devices after reconciliation. Check for duplicate reservations and preserve outstanding reservations across a rollback.
* Test the widget families and links on iOS 17 or newer. Change fiat during a refresh, enable Tor-only mode and disable prices. Verify that old responses do not reappear.

Record revision, platform, outcome and unresolved failures. Leave secrets, device identifiers, wallet labels and private logs out of reports.
