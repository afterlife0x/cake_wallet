import "dart:math" show Random;

/// Ways to pick [k] of [n]. Exact below 2^40 and approximate above it.
double combinations(int n, int k) {
  if (k > n - k) k = n - k;
  var ways = 1.0;
  for (var i = 0; i < k; i++) {
    ways = ways * (n - i) / (i + 1);
  }
  return ways;
}

/// Up to [limit] ways to pick [k] of [n] positions. All of them when they fit,
/// otherwise random ones: with few bad shares a random pick is often clean.
/// They differ on every call, so nobody can plan which shares to forge.
Iterable<List<int>> choices(int n, int k, int limit) sync* {
  if (combinations(n, k) <= limit) {
    final pick = List.generate(k, (i) => i);
    while (true) {
      yield pick;
      var i = k - 1;
      while (i >= 0 && pick[i] == n - k + i) {
        i--;
      }
      if (i < 0) return;
      pick[i]++;
      for (var j = i + 1; j < k; j++) {
        pick[j] = pick[j - 1] + 1;
      }
    }
  }
  final random = Random(); // Positions are not secret.
  final order = List.generate(n, (i) => i);
  for (var attempt = 0; attempt < limit; attempt++) {
    order.shuffle(random);
    yield order.sublist(0, k);
  }
}
