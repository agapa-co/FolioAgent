/// Pure-Dart progress percentage helpers that floor incomplete progress values
/// so an in-flight task (e.g. `2497 / 2500` files) displays `99%` rather than
/// prematurely rounding up to `100%`.
library;

/// Safe upper bound for integer `completed * scale` without overflowing 53-bit
/// JS safe integers or 64-bit Dart VM integers (supports up to 90 TB at scale 100
/// and 9 TB at scale 1000 before falling back to [BigInt]).
const int _maxSafeInt = 9007199254740991;

/// Returns a floored integer percentage in `0..100` for [completed] out of [total].
///
/// Guarantees that whenever `completed < total` (strictly incomplete), the result
/// never exceeds `99`, and exact ratios (such as `29 / 100`) never suffer from
/// IEEE-754 floating-point downward drift.
int flooredProgressPercentFromCounts(int completed, int total) {
  return flooredScaledProgress(completed, total, scale: 100);
}

/// Returns a floored integer percentage in `0..100` from a normalized `0.0..1.0`
/// [fraction].
///
/// Guarantees that any strictly incomplete fraction (`fraction < 1.0`) never
/// returns `100`.
int flooredProgressPercent(double fraction) {
  if (fraction.isNaN || fraction <= 0.0) return 0;
  if (fraction >= 1.0) return 100;
  // A tiny epsilon corrects IEEE-754 representation drift on exact decimals
  // (e.g. `29 / 100 * 100 == 28.999999999999996`), while `.clamp(0, 99)` ensures
  // any fraction strictly less than 1.0 never hits 100%.
  return ((fraction * 100.0) + 1e-9).floor().clamp(0, 99);
}

/// Scales [completed] / [total] onto `0..scale` (default `0..1000`) using exact
/// integer floor division, guaranteeing that an incomplete task (`completed < total`)
/// never hits [scale].
int flooredScaledProgress(int completed, int total, {int scale = 1000}) {
  if (scale <= 0 || total <= 0 || completed <= 0) return 0;
  if (completed >= total) return scale;
  final int value;
  if (completed <= _maxSafeInt ~/ scale) {
    value = (completed * scale) ~/ total;
  } else {
    value = ((BigInt.from(completed) * BigInt.from(scale)) ~/ BigInt.from(total)).toInt();
  }
  return value.clamp(0, scale - 1);
}
