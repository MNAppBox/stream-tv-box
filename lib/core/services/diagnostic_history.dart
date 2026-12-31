import 'dart:convert';

/// Report export is bounded separately from the five on-disk sessions.
/// Keep the headings (including exit reasons) and latest events of each.
const diagnosticExportLimit = 200000;
const _timeline = '\nZEITVERLAUF';
// Leave room for JSON escaping and journal metadata on Android.
const diagnosticJournalLimit = 100000;

String diagnosticJournalSnapshot(String current) {
  // Native storage also has a 180 KB serialized JSON limit. Reserve space
  // for Android JSON escaping and metadata, not just UTF-16 code units.
  var limit = diagnosticJournalLimit;
  while (true) {
    final snapshot = _clip(
      current,
      limit,
      notice: '\nZEITVERLAUF\n[Ältere Detailzeilen für Journal gekürzt]\n',
    );
    if (utf8.encode(jsonEncode(snapshot)).length <= 150000) return snapshot;
    limit ~/= 2;
  }
}

String composeDiagnosticReport(
  String current,
  List<String> previous, {
  required bool persisted,
}) {
  final state = persisted
      ? 'Journal: lokal gespeichert'
      : 'Journal: Speicherung nicht bestätigt (aktueller Bericht nur im Speicher)';
  final sections = previous.take(4).toList();
  final summary = StringBuffer(state);
  for (var i = 0; i < sections.length; i++) {
    final lines = _firstThreeLines(sections[i]);
    for (final line in lines) {
      if (line.startsWith('Beendigungsgrund:') ||
          line.startsWith('Java/Kotlin:') ||
          line.startsWith('Dart/Flutter Fehlerhinweis')) {
        summary.write(
          '\nSitzung -${i + 1}: ${line.length > 500 ? line.substring(0, 500) : line}',
        );
      }
    }
  }
  final report = _clip(current, 110000);
  final firstLine = report.indexOf('\n');
  final prefix = firstLine < 0
      ? '$report\n$summary'
      : '${report.substring(0, firstLine)}\n$summary${report.substring(firstLine)}';
  if (sections.isEmpty) return prefix;
  final budget = diagnosticExportLimit - prefix.length - 200;
  if (budget <= 0) return prefix;
  final result = StringBuffer(prefix);
  // Allocate fairly, reusing spare capacity from short sessions.
  var remaining = budget;
  for (var i = 0; i < sections.length; i++) {
    final available = remaining ~/ (sections.length - i);
    final part = _clip(sections[i], available);
    result.write('\n\n--- VORHERIGE SITZUNG ${i + 1} ---\n$part');
    remaining -= part.length;
  }
  return result.toString();
}

/// Avoid allocating a list and a substring for every line of a historical
/// report when only its first three header lines are inspected.
Iterable<String> _firstThreeLines(String text) sync* {
  var start = 0;
  for (var i = 0; i < 3; i++) {
    final end = text.indexOf('\n', start);
    if (end < 0) {
      yield text.substring(start);
      return;
    }
    yield text.substring(start, end);
    start = end + 1;
  }
}

String _clip(String text, int limit, {
  String notice = '\n[Ältere Detailzeilen für Export gekürzt]\n',
}) {
  if (limit <= 0) return '';
  if (text.length <= limit) return text;
  if (limit <= notice.length + 2) return text.substring(0, limit);
  final timeline = text.indexOf(_timeline);
  final headBudget = (limit - notice.length) ~/ 2;
  final headEnd = timeline >= 0 && timeline < headBudget
      ? timeline
      : text.lastIndexOf('\n', headBudget);
  final head = text.substring(0, headEnd > 0 ? headEnd : headBudget);
  final tailStart = text.length - (limit - head.length - notice.length);
  final nextLine = text.indexOf('\n', tailStart);
  final tail = nextLine < 0
      ? text.substring(tailStart)
      : text.substring(nextLine + 1);
  return '$head$notice$tail';
}

/// Only source locations in our own Dart package, never arbitrary stack text.
String? diagnosticDartFrame(StackTrace? stack) {
  if (stack == null) return null;
  final match = RegExp(
    r'\(package:stream_box_tv/([a-zA-Z0-9_/]{1,160}\.dart):(\d{1,7}):\d{1,7}\)',
  ).firstMatch(stack.toString());
  if (match == null) return null;
  return '${match[1]}:${match[2]}';
}
