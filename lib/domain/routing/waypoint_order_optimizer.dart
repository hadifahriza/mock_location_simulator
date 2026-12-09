/// The result of [WaypointOrderOptimizer.optimize].
class OrderOptimization {
  /// Creates a result.
  const OrderOptimization({
    required this.order,
    required this.cost,
    required this.exact,
  });

  /// Visiting order as indices into the cost matrix. Always starts with `0`
  /// and ends with `n - 1`.
  final List<int> order;

  /// Total cost of [order].
  final double cost;

  /// Whether [order] is guaranteed optimal. `false` for heuristic results.
  final bool exact;
}

/// Chooses the visiting order of intermediate stops that minimises total
/// cost, keeping the first and last stop fixed.
///
/// Up to [exactLimit] intermediate stops are solved exactly with the
/// Held-Karp dynamic programme (at most 2^10 × 10 × 10 steps). Larger inputs
/// use nearest neighbour followed by 2-opt improvement, which is approximate.
/// The result is never worse than the input order.
abstract final class WaypointOrderOptimizer {
  /// Largest number of intermediate stops solved exactly.
  static const exactLimit = 10;

  /// Cost used for missing (unreachable) matrix entries.
  static const unreachableCost = 1e12;

  /// Optimises the order for the square [cost] matrix, where `cost[i][j]` is
  /// the cost of going from stop `i` to stop `j`. `null` entries mean
  /// unreachable. Stop `0` is the start and stop `n - 1` the end.
  static OrderOptimization optimize(List<List<double?>> cost) {
    final n = cost.length;
    final c = [
      for (final row in cost) [for (final v in row) v ?? unreachableCost],
    ];
    final identity = List<int>.generate(n, (i) => i);
    final identityCost = pathCost(c, identity);
    if (n <= 3) {
      return OrderOptimization(
        order: identity,
        cost: identityCost,
        exact: true,
      );
    }
    final m = n - 2;
    final exact = m <= exactLimit;
    final candidate = exact ? _heldKarp(c) : _twoOpt(c, _nearestNeighbour(c));
    final candidateCost = pathCost(c, candidate);
    // Ties keep the user's order.
    return candidateCost < identityCost - 1e-9
        ? OrderOptimization(order: candidate, cost: candidateCost, exact: exact)
        : OrderOptimization(order: identity, cost: identityCost, exact: exact);
  }

  /// Total cost of visiting [order] in [c].
  static double pathCost(List<List<double>> c, List<int> order) {
    var total = 0.0;
    for (var i = 1; i < order.length; i++) {
      total += c[order[i - 1]][order[i]];
    }
    return total;
  }

  static List<int> _heldKarp(List<List<double>> c) {
    final n = c.length;
    final m = n - 2; // Intermediate stops are 1..m.
    final full = (1 << m) - 1;
    final dp = List.generate(
      1 << m,
      (_) => List<double>.filled(m, double.infinity),
    );
    final parent = List.generate(1 << m, (_) => List<int>.filled(m, -1));
    for (var j = 0; j < m; j++) {
      dp[1 << j][j] = c[0][j + 1];
    }
    for (var mask = 1; mask <= full; mask++) {
      for (var j = 0; j < m; j++) {
        if (mask & (1 << j) == 0) continue;
        final here = dp[mask][j];
        if (here == double.infinity) continue;
        for (var k = 0; k < m; k++) {
          if (mask & (1 << k) != 0) continue;
          final next = mask | (1 << k);
          final cost = here + c[j + 1][k + 1];
          if (cost < dp[next][k]) {
            dp[next][k] = cost;
            parent[next][k] = j;
          }
        }
      }
    }
    var best = double.infinity, last = 0;
    for (var j = 0; j < m; j++) {
      final cost = dp[full][j] + c[j + 1][n - 1];
      if (cost < best) {
        best = cost;
        last = j;
      }
    }
    final middle = <int>[];
    var mask = full, j = last;
    while (j != -1) {
      middle.add(j + 1);
      final p = parent[mask][j];
      mask &= ~(1 << j);
      j = p;
    }
    return [0, ...middle.reversed, n - 1];
  }

  static List<int> _nearestNeighbour(List<List<double>> c) {
    final n = c.length;
    final remaining = {for (var i = 1; i < n - 1; i++) i};
    final order = [0];
    while (remaining.isNotEmpty) {
      final from = order.last;
      var best = remaining.first;
      for (final r in remaining) {
        if (c[from][r] < c[from][best]) best = r;
      }
      order.add(best);
      remaining.remove(best);
    }
    return order..add(n - 1);
  }

  /// Reverses sub-sequences of the intermediate stops while that lowers the
  /// total cost. Works with asymmetric costs because each candidate is
  /// re-evaluated in full.
  static List<int> _twoOpt(List<List<double>> c, List<int> start) {
    var order = List<int>.of(start);
    var best = pathCost(c, order);
    var improved = true;
    var passes = 0;
    while (improved && passes++ < 50) {
      improved = false;
      for (var i = 1; i < order.length - 2; i++) {
        for (var k = i + 1; k < order.length - 1; k++) {
          final candidate = [
            ...order.sublist(0, i),
            ...order.sublist(i, k + 1).reversed,
            ...order.sublist(k + 1),
          ];
          final cost = pathCost(c, candidate);
          if (cost < best - 1e-9) {
            order = candidate;
            best = cost;
            improved = true;
          }
        }
      }
    }
    return order;
  }
}
