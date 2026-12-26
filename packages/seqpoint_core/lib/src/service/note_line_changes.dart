import '../model/note.dart';

/// Match unchanged edges first, then unique moved lines. Ambiguous or replaced
/// lines leave their old items independent instead of assigning them a new task.
///
/// Old lines listed in [similar] may also match a new line that is a light
/// in-place edit of them (a typo fixed, a word added), taken in order.
Map<int, int> movedNoteLines(List<String> before, List<String> after,
    {Set<int> similar = const {}}) {
  final oldTitles = before.map(Note.lineTitle).toList();
  final newTitles = after.map(Note.lineTitle).toList();
  final result = <int, int>{};
  var first = 0;
  while (first < oldTitles.length &&
      first < newTitles.length &&
      oldTitles[first] == newTitles[first]) {
    result[first] = first;
    first++;
  }
  var oldEnd = oldTitles.length;
  var newEnd = newTitles.length;
  while (first < oldEnd && first < newEnd && oldTitles[oldEnd - 1] == newTitles[newEnd - 1]) {
    result[--oldEnd] = --newEnd;
  }
  Map<String, int> unique(List<String> titles, int end) {
    final indexes = <String, int>{};
    for (var i = first; i < end; i++) {
      indexes.update(titles[i], (_) => -1, ifAbsent: () => i);
    }
    return indexes;
  }

  final destinations = unique(newTitles, newEnd);
  for (final entry in unique(oldTitles, oldEnd).entries) {
    final target = destinations[entry.key];
    if (entry.value >= 0 && target != null && target >= 0) result[entry.value] = target;
  }

  final taken = result.values.toSet();
  for (var i = first; i < oldEnd; i++) {
    if (!similar.contains(i) || result.containsKey(i) || oldTitles[i].isEmpty) continue;
    // 在所有未占用的新行中按相似度与位置查找唯一轻改候选，支持两行对调顺序后仍稳定追踪。
    int? bestIndex;
    double bestScore = 0;
    for (var j = first; j < newEnd; j++) {
      if (taken.contains(j)) continue;
      final score = _similarityScore(oldTitles[i], newTitles[j]);
      if (score >= 0.6 && score > bestScore) {
        bestScore = score;
        bestIndex = j;
      }
    }
    if (bestIndex != null) {
      result[i] = bestIndex;
      taken.add(bestIndex);
    }
  }
  return result;
}

/// 返回两行 LCS 相似度（0.0..1.0），低于 0.6 时不视为轻改。
double _similarityScore(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final x = a.runes.toList();
  final y = b.runes.toList();
  final total = x.length + y.length;
  final shorter = x.length < y.length ? x.length : y.length;
  if (shorter * 2 * 5 < total * 3) return 0;
  var previous = List<int>.filled(y.length + 1, 0);
  for (final c in x) {
    final row = List<int>.filled(y.length + 1, 0);
    for (var k = 0; k < y.length; k++) {
      row[k + 1] = c == y[k]
          ? previous[k] + 1
          : (row[k] > previous[k + 1] ? row[k] : previous[k + 1]);
    }
    previous = row;
  }
  return previous[y.length] * 2 / total;
}
