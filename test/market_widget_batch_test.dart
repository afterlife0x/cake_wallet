import "dart:async";

import "package:cake_wallet/reactions/market_widget_batch.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("quotes keep catalogue order with at most six workers", () async {
    final ids = List.generate(50, (index) => index);
    final pending = List.generate(50, (_) => Completer<int>());
    var active = 0;
    var peak = 0;
    final result = marketWidgetBatch(
      ids,
      current: () => true,
      fetch: (id) async {
        active++;
        if (active > peak) {
          peak = active;
        }
        final value = await pending[id].future;
        active--;
        return value;
      },
    );
    for (final id in ids.reversed) {
      pending[id].complete(id);
    }
    expect(await result, ids);
    expect(peak, 6);
  });

  test("a settings change discards results and stops pending work", () async {
    var current = true;
    var started = 0;
    final pause = Completer<void>();
    final result = marketWidgetBatch(
      List.generate(50, (index) => index),
      current: () => current,
      fetch: (id) async {
        started++;
        await pause.future;
        return id;
      },
    );
    current = false;
    pause.complete();
    expect(await result, isNull);
    expect(started, 6);
  });
}
