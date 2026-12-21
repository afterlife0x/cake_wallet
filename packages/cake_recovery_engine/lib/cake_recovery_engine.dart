/// Compatibility names for existing Guardian integrations.
library;

import "package:threshold_recovery/engine.dart";

// MobX code generation needs the declared type in scope for action parameters.
export "package:threshold_recovery/engine.dart" hide RecoveryEngine;

typedef CakeRecoveryEngine = RecoveryEngine;
typedef CakeShare = RecoveryShare;
