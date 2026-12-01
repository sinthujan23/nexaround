/// Keeps Home's automatic pop-ups apart: the survey (TellUsButton) and the
/// NearBuzz card never come up on top of each other or one right after the
/// other. Whichever pops first notes it here; the other waits.
class HomePopups {
  HomePopups._();

  static DateTime? _lastAt;

  /// Quiet time after one pop-up before another may come up by itself.
  static const gap = Duration(minutes: 10);

  /// Another automatic pop-up is showing or came up within [gap].
  static bool get busy =>
      _lastAt != null && DateTime.now().difference(_lastAt!) < gap;

  /// An automatic pop-up is coming up now.
  static void note() => _lastAt = DateTime.now();
}
