import 'package:material_ui/material_ui.dart';

/// Formats a byte count into a compact human-readable string (e.g. `4.2 MB`).
String formatByteSize(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex += 1;
  }
  final formatted = unitIndex == 0 ? value.toInt().toString() : value.toStringAsFixed(value >= 100 ? 0 : 1);
  return '$formatted ${units[unitIndex]}';
}

/// Formats an optional remaining duration into a concise ETA string (e.g. `~2m 15s left`).
String formatEtaDuration(Duration? eta) {
  if (eta == null) return 'Estimating...';
  final secs = eta.inSeconds;
  if (secs <= 0) return '< 5s left';
  if (secs < 10) return '< 10s left';
  if (secs < 60) return '~${secs}s left';
  final minutes = secs ~/ 60;
  final remSecs = secs % 60;
  if (minutes < 60) {
    return remSecs == 0 ? '~${minutes}m left' : '~${minutes}m ${remSecs}s left';
  }
  final hours = minutes ~/ 60;
  final remMins = minutes % 60;
  return remMins == 0 ? '~${hours}h left' : '~${hours}h ${remMins}m left';
}

/// Formats a UTC or local timestamp into a concise relative or ISO date label.
String formatTimestamp(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) return 'Never';
  final local = timestamp.toLocal();
  final reference = (now ?? DateTime.now()).toLocal();
  final diff = reference.difference(local);

  if (diff.inSeconds < 60 && !diff.isNegative) return 'Just now';
  if (diff.inMinutes < 60 && !diff.isNegative) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24 && !diff.isNegative) return '${diff.inHours}h ago';
  if (diff.inDays < 7 && !diff.isNegative) return '${diff.inDays}d ago';

  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}

/// Returns a short readable type badge label for a document (e.g. `PDF`, `MD`).
String formatFileTypeBadge(String fileName, String mimeType) {
  final dot = fileName.lastIndexOf('.');
  if (dot > 0 && dot < fileName.length - 1) {
    final ext = fileName.substring(dot + 1).toUpperCase();
    if (ext.length <= 6) return ext;
  }
  if (mimeType == 'application/pdf') return 'PDF';
  if (mimeType.startsWith('image/')) return 'IMG';
  if (mimeType.startsWith('text/')) return 'TXT';
  return 'FILE';
}

/// Returns an Ink-compliant rounded Material icon for a document format.
IconData iconForDocumentFormat(String fileName, String mimeType) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.pdf') || mimeType == 'application/pdf') {
    return Icons.picture_as_pdf_rounded;
  }
  if (lower.endsWith('.csv') || lower.endsWith('.tsv') || lower.endsWith('.xlsx') || lower.endsWith('.xlsm') || lower.endsWith('.xls')) {
    return Icons.table_chart_rounded;
  }
  if (lower.endsWith('.pptx') || lower.endsWith('.ppt')) {
    return Icons.slideshow_rounded;
  }
  if (lower.endsWith('.epub')) {
    return Icons.menu_book_rounded;
  }
  if (mimeType.startsWith('image/') ||
      lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.bmp') ||
      lower.endsWith('.tif') ||
      lower.endsWith('.tiff')) {
    return Icons.image_rounded;
  }
  if (lower.endsWith('.md') ||
      lower.endsWith('.markdown') ||
      lower.endsWith('.txt') ||
      lower.endsWith('.docx') ||
      lower.endsWith('.doc') ||
      mimeType.startsWith('text/')) {
    return Icons.description_rounded;
  }
  return Icons.insert_drive_file_rounded;
}
