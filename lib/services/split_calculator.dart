/// Even split of a bill in cents across N sections.
///
/// The base is `floor(total / parts)`; the leftover cents are handed to the
/// first sections, which is exactly the convention the user asked for:
///   RM10 / 3  -> 3.34, 3.33, 3.33
///   RM20 / 3  -> 6.67, 6.67, 6.66
class SplitCalculator {
  SplitCalculator._();

  static List<double> evenSplit(int totalCents, int parts) {
    if (parts <= 0) return const [];
    final base = totalCents ~/ parts;
    final extra = totalCents - base * parts;
    return List<double>.generate(
      parts,
      (i) => (base + (i < extra ? 1 : 0)) / 100,
    );
  }
}
