import 'package:flutter/material.dart';

/// Indexes the original report without materializing a list of page strings.
/// Only the current page is passed to the text renderer.
class DiagnosticReportPages {
  DiagnosticReportPages(this.report, {int maxCodeUnits = 4096}) {
    if (maxCodeUnits < 2) {
      throw ArgumentError.value(maxCodeUnits, 'maxCodeUnits', 'must be >= 2');
    }
    var start = 0;
    while (start < report.length) {
      var end = (start + maxCodeUnits).clamp(0, report.length).toInt();
      if (end < report.length) {
        // Scan only this page's latter half, not earlier report content.
        final minimum = start + maxCodeUnits ~/ 2 - 1;
        var newline = end - 1;
        while (newline >= minimum && report.codeUnitAt(newline) != 10) {
          newline--;
        }
        if (newline >= minimum) end = newline + 1;
        // Never split a UTF-16 surrogate pair or a CRLF sequence.
        final before = report.codeUnitAt(end - 1);
        final after = report.codeUnitAt(end);
        if ((before >= 0xD800 && before <= 0xDBFF &&
                after >= 0xDC00 && after <= 0xDFFF) ||
            (before == 13 && after == 10)) {
          end--;
        }
      }
      _ends.add(end);
      start = end;
    }
  }

  final String report;
  final _ends = <int>[];

  int get count => _ends.length;

  String page(int index) {
    RangeError.checkValidIndex(index, _ends, 'index');
    return report.substring(index == 0 ? 0 : _ends[index - 1], _ends[index]);
  }
}

/// TV/mobile-friendly bounded preview. The full report remains in its owner,
/// with the original copy, share and export actions selecting the whole report.
class DiagnosticReportPreview extends StatefulWidget {
  const DiagnosticReportPreview({super.key, required this.report});

  final String report;

  @override
  State<DiagnosticReportPreview> createState() =>
      _DiagnosticReportPreviewState();
}

class _DiagnosticReportPreviewState extends State<DiagnosticReportPreview> {
  late DiagnosticReportPages _pages;
  int _index = 0;
  final _scroll = ScrollController();
  final _previousFocus = FocusNode(debugLabel: 'report previous page');
  final _nextFocus = FocusNode(debugLabel: 'report next page');

  @override
  void initState() {
    super.initState();
    _pages = DiagnosticReportPages(widget.report);
  }

  @override
  void didUpdateWidget(covariant DiagnosticReportPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report != widget.report) {
      _pages = DiagnosticReportPages(widget.report);
      _index = 0;
      final pages = _pages;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_pages, pages) && _index == 0 &&
            _scroll.hasClients) {
          _scroll.jumpTo(0);
        }
      });
    }
  }

  void _move(int delta) {
    final target = _index + delta;
    if (target < 0 || target >= _pages.count) return;
    final transferToPrevious =
        target == _pages.count - 1 && _nextFocus.hasFocus;
    final transferToNext = target == 0 && _previousFocus.hasFocus;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _index = target);
    if (transferToPrevious || transferToNext) {
      // The other button may become enabled only on the next build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _index != target || _pages.count < 2) return;
        if (transferToPrevious && _index == _pages.count - 1) {
          _previousFocus.requestFocus();
        } else if (transferToNext && _index == 0) {
          _nextFocus.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _previousFocus.dispose();
    _nextFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_pages.count == 0) return const SizedBox.shrink();
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Column(
      children: [
        if (_pages.count > 1)
          Row(
            children: [
              IconButton(
                key: const ValueKey('report-page-previous'),
                focusNode: _previousFocus,
                tooltip: 'Vorherige Seite',
                onPressed: _index == 0 ? null : () => _move(-1),
                icon: Icon(rtl ? Icons.chevron_right : Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  'Seite ${_index + 1} von ${_pages.count}',
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                key: const ValueKey('report-page-next'),
                focusNode: _nextFocus,
                tooltip: 'Nächste Seite',
                onPressed: _index == _pages.count - 1 ? null : () => _move(1),
                icon: Icon(rtl ? Icons.chevron_left : Icons.chevron_right),
              ),
            ],
          ),
        const Text('Vorschau · Kopieren/Teilen exportiert den ganzen Bericht.'),
        const SizedBox(height: 4),
        Expanded(
          child: Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              child: SelectableText(
                _pages.page(_index),
                // Do not carry a text selection into another page.
                key: ValueKey((_pages, _index)),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
