import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/playback_recovery.dart';

void main() {
  test('same playback owner cannot recover concurrently', () {
    final gate = RecoveryGate();
    expect(gate.enter(1), isTrue);
    expect(gate.enter(1), isFalse);
    gate.leave(1);
    expect(gate.enter(1), isTrue);
  });

  test('late completion cannot unlock a newer owner', () {
    final gate = RecoveryGate();
    expect(gate.enter(1), isTrue);
    expect(gate.enter(2), isTrue);
    gate.leave(1);
    expect(gate.enter(2), isFalse);
    gate.leave(2);
    expect(gate.enter(2), isTrue);
  });

  test('invalid playback owners cannot acquire recovery', () {
    final gate = RecoveryGate();
    expect(gate.enter(0), isFalse);
    expect(gate.enter(-1), isFalse);
    expect(gate.enter(1), isTrue);
  });
}
