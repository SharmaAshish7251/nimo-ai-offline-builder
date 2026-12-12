/// Detects runaway token repetition loops common on small 0.5B–1.5B quantized models.
class NGramLoopDetector {
  NGramLoopDetector({this.windowSize = 48, this.maxRepeats = 3});

  final int windowSize;
  final int maxRepeats;
  final StringBuffer _tail = StringBuffer();

  void reset() => _tail.clear();

  /// Returns `true` if a repeating chunk loop is detected.
  bool feed(String tokenChunk) {
    _tail.write(tokenChunk);
    final text = _tail.toString();
    if (text.length > windowSize * (maxRepeats + 2)) {
      final kept = text.substring(text.length - windowSize * (maxRepeats + 1));
      _tail
        ..clear()
        ..write(kept);
    }

    final current = _tail.toString();
    if (current.length < windowSize * maxRepeats) return false;

    final needle = current.substring(current.length - windowSize);
    if (needle.trim().length < 12) return false;

    var count = 0;
    var index = 0;
    while (true) {
      final found = current.indexOf(needle, index);
      if (found == -1) break;
      count++;
      index = found + windowSize;
    }
    return count >= maxRepeats;
  }
}
