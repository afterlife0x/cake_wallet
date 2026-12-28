/// Serialized v1 shares with mandatory verification against a trusted identity.
library;

export "src/engine.dart"
    show PublicKeyDeriver, ShareInfo, ThresholdRecovery, maxLabelBytes;
export "src/exceptions.dart";
export "src/memory.dart" show zeroize;
