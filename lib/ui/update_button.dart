import 'dart:async';

import 'package:flutter/material.dart';

import '../core/services/update_service.dart';
import '../core/services/vpn_service.dart';

class UpdateButton extends StatefulWidget {
  const UpdateButton({super.key});
  @override
  State<UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<UpdateButton> {
  final _service = UpdateService();
  final _vpn = VpnService.instance;
  Update? _update;
  int? _percent;
  bool _checking = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _vpn.ready.addListener(_lost);
    _timer = Timer(const Duration(seconds: 4), () => _check(false));
  }

  void _lost() {
    if (!_vpn.ready.value) _service.close();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _vpn.ready.removeListener(_lost);
    _service.close();
    super.dispose();
  }

  bool _visible() =>
      mounted &&
      _vpn.ready.value &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      ModalRoute.of(context)?.isCurrent == true;

  void _message(String value) {
    if (_visible())
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _check(bool manual) async {
    if (_checking || _percent != null || !_visible()) return;
    _timer?.cancel();
    setState(() => _checking = true);
    try {
      final update = await _service.check();
      if (!mounted) return;
      _update = update;
      if (manual && update == null) _message('App ist aktuell.');
    } catch (_) {
      if (manual)
        _message('Update-Prüfung fehlgeschlagen. GitHub-Release prüfen.');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _install(Update update) async {
    if (_percent != null || !_visible()) return;
    setState(() => _percent = 0);
    try {
      final started = await _service.install(update, (n) {
        if (mounted && n != _percent) setState(() => _percent = n);
      }, _visible);
      if (!started)
        _message('Installation erlauben, dann erneut Update wählen.');
    } catch (_) {
      _message('Update fehlgeschlagen. Bitte erneut versuchen.');
    } finally {
      if (mounted) setState(() => _percent = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = _update;
    if (_percent != null) return Center(child: Text('$_percent %'));
    return IconButton(
      tooltip: update == null
          ? 'Nach Updates suchen'
          : 'Update 1.0.${update.build} installieren',
      icon: Icon(
        update == null ? Icons.update : Icons.system_update,
        color: update == null ? null : Colors.lightGreenAccent,
      ),
      onPressed: _checking
          ? null
          : update == null
          ? () => _check(true)
          : () => _install(update),
    );
  }
}
