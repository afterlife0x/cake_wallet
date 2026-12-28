/// Fewer distinct shares than the threshold requires.
final class InsufficientSharesException implements Exception {
  const InsufficientSharesException([this.needed, this.supplied]);

  final int? needed;
  final int? supplied;

  @override
  String toString() => needed == null
      ? "InsufficientSharesException: no shares"
      : "InsufficientSharesException: $supplied of $needed required shares";
}

/// A share fails its checksum, or the shares contradict each other.
final class CorruptShareException implements Exception {
  const CorruptShareException([this.position]);

  /// Position in the supplied list. Null when several shares disagree and none
  /// can be blamed without the identity: see `ThresholdRecovery.recoverRobust`.
  final int? position;

  @override
  String toString() => position == null
      ? "CorruptShareException: the shares contradict each other"
      : "CorruptShareException: the share at position $position is damaged";
}

/// Not a share file. [position] is its place in the supplied list.
final class MalformedShareException extends FormatException {
  const MalformedShareException(super.message, this.position);

  final int position;

  @override
  String toString() =>
      "MalformedShareException: $message at position $position";
}

/// The share at [position] belongs to another backup than the first one.
/// Still an ArgumentError for hosts that already catch that type.
final class IncompatibleSharesException extends ArgumentError
    implements Exception {
  IncompatibleSharesException(this.position)
      : super("The share at position $position belongs to another backup");

  final int position;
}

/// The share at [position] repeats the index of an earlier one.
/// Still an ArgumentError for hosts that already catch that type.
final class DuplicateShareException extends ArgumentError implements Exception {
  DuplicateShareException(this.position)
      : super("The share at position $position repeats an earlier index");

  final int position;
}

/// The key does not match the independently supplied identity.
final class IdentityMismatch implements Exception {
  const IdentityMismatch({this.untried = false});

  /// Robust recovery stopped at its limit with combinations left to try, so a
  /// larger `maxAttempts` may still succeed with the same shares.
  final bool untried;

  @override
  String toString() => untried
      ? "IdentityMismatch: no match yet, and some combinations were not tried"
      : "IdentityMismatch: the key does not match the expected identity";
}
