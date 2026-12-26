import 'dart:convert';
import 'dart:io';

import '../lib/core/services/de_provider.dart';
import '../lib/core/services/vpn_network.dart';

/// Validate public profiles before including them in a personal build.
/// Repack only the supported profile fields. Never include a login password.
Future<void> main() async {
  final file = File(VpnBook.asset);
  final entries = jsonDecode(file.readAsStringSync()) as List;
  final cleaned = <Map<String, dynamic>>[];
  for (final entry in entries) {
    final accepted = VpnBook.parse(jsonEncode([entry]), '');
    if (accepted.isEmpty) continue;
    final text = accepted.single.profile;
    final item = {'host': entry['host'], 'port': entry['port'], 'text': text};
    if (VpnBook.parse(jsonEncode([item]), '').isEmpty) continue;
    cleaned.add(item);
  }
  file.writeAsStringSync(jsonEncode(cleaned));
  if (cleaned.isEmpty) {
    stderr.writeln('B02: No supported public profile from VPNBook.');
    exitCode = 1;
    return;
  }
  final summary =
      'VPNBook DE: ${cleaned.length} compatible profiles from '
      '${cleaned.map((r) => r["host"]).toSet().length} hosts (format only).';
  print(summary);
  var login = 'Provider page format was not tested.';
  if (Platform.environment['GITHUB_ACTIONS'] == 'true') {
    try {
      final html = await VpnNetwork.fetch(VpnBook.page);
      VpnBook.publishedPassword(html);
      login =
          'B03 check: public login format recognized. No tunnel was started.';
    } catch (_) {
      login = 'B03 warning: public login format unavailable on runner. The app will check on the device.';
      print('::warning::$login');
    }
  }
  final path = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (path != null) {
    File(path).writeAsStringSync('$summary\n\n$login\n', mode: FileMode.append);
  }
}
