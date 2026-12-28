/// Offline Shamir secret sharing of 32-byte wallet secrets over GF(256), for
/// hosts with their own identity policy. Prefer `threshold_recovery.dart`,
/// which always checks the identity.
library;

export "src/engine.dart"
    show PublicKeyDeriver, RecoveryEngine, RecoveryShare, maxLabelBytes;
export "src/exceptions.dart";
export "src/memory.dart" show zeroize;
