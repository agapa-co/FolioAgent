class ToastDuration {
  static Duration calculateToastDuration(String text) {
    const baseDuration = 4;
    const additionalTimePerChar = 0.1;
    const threshold = 30;

    if (text.length <= threshold) {
      return const Duration(seconds: baseDuration);
    } else {
      return Duration(seconds: baseDuration + ((text.length - threshold) * additionalTimePerChar).round());
    }
  }
}
