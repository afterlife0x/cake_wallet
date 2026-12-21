/// Fetch at most six assets at once, preserving catalogue order. A settings
/// change discards the batch and stops workers taking further items.
Future<List<R>?> marketWidgetBatch<T, R extends Object>(
  List<T> assets, {
  required bool Function() current,
  required Future<R> Function(T) fetch,
}) async {
  final rows = List<R?>.filled(assets.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < assets.length && current()) {
      final index = next++;
      rows[index] = await fetch(assets[index]);
    }
  }

  await Future.wait(List.generate(assets.length.clamp(0, 6), (_) => worker()));
  return current() ? rows.cast<R>() : null;
}
