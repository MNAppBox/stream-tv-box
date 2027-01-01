import 'package:flutter_test/flutter_test.dart';
import 'package:stream_box_tv/core/services/frame_attribution.dart';

void calibrate(FrameAttribution tracker) {
  tracker.probe(15);
  tracker.probe(35);
  tracker.probe(55);
  tracker.confirm(10, 20);
  tracker.confirm(30, 40);
  tracker.confirm(50, 60);
  expect(tracker.clockVerified, isTrue);
}

void main() {
  test('clock requires strictly contained probes in distinct frames', () {
    final t = FrameAttribution()..boundary(1, FrameArea.home);
    t.probe(15);
    t.probe(35);
    t.probe(55);
    t.confirm(15, 20); // exactly start: not proof
    t.confirm(30, 35); // exactly finish: not proof
    t.confirm(55, 55); // reused scene: not proof
    t.confirm(1000, 1100); // completely different clock
    expect(t.confirmedProbes, 0);
    expect(t.areaAt(60, 70), FrameArea.unknown);
    t.confirm(50, 60); // out-of-order timing batch
    t.confirm(10, 20);
    t.confirm(10, 20);
    expect(t.confirmedProbes, 2);
    expect(t.clockVerified, isFalse);
    t.confirm(30, 40);
    expect(t.clockVerified, isTrue);
    expect(t.areaAt(5, 6), FrameArea.unknown);
    expect(t.beforeCalibration, 1);
    expect(t.areaAt(60, 70), FrameArea.home);
    expect(t.attributed, 1);
    expect(t.unverifiedClock, 1);
  });

  test('a frame spanning even a rapid A-B-A change stays transition', () {
    final t = FrameAttribution()..boundary(1, FrameArea.home);
    calibrate(t);
    t.boundary(100, FrameArea.drawer);
    t.boundary(101, FrameArea.home);
    t.boundary(200, FrameArea.transition);
    t.boundary(300, FrameArea.player);
    expect(t.areaAt(90, 99), FrameArea.home);
    expect(t.areaAt(90, 100), FrameArea.transition);
    expect(t.areaAt(99, 102), FrameArea.transition);
    expect(t.areaAt(100, 100), FrameArea.unknown);
    expect(t.areaAt(101, 105), FrameArea.transition);
    expect(t.areaAt(102, 110), FrameArea.home);
    expect(t.areaAt(210, 220), FrameArea.transition);
    expect(t.areaAt(299, 300), FrameArea.transition);
    expect(t.areaAt(301, 310), FrameArea.player);
    // Delayed raster from before navigation.
    t.boundary(400, FrameArea.settings);
    expect(t.areaAt(310, 320), FrameArea.player);
    expect(t.transitions, 5);
    expect(t.overlaps, 4);
    expect(t.noBuild, 1);
  });

  test('bounded pending probes, ambiguous intervals and missing history', () {
    final t = FrameAttribution(capacity: 2)..boundary(1, FrameArea.home);
    for (var i = 1; i <= 20; i++) {
      t.probe(i * 10);
    }
    expect(t.pendingProbes, FrameAttribution.probeCapacity);
    expect(t.droppedProbes, 4);
    t.confirm(49, 61);
    expect(t.ambiguousProbes, 2);
    expect(t.confirmedProbes, 0);
    t.confirm(69, 71);
    t.confirm(79, 81);
    t.confirm(89, 91);
    expect(t.clockVerified, isTrue);
    expect(t.pendingProbes, 0);
    t.boundary(100, FrameArea.player);
    t.boundary(200, FrameArea.settings);
    expect(t.droppedChanges, 1);
    expect(t.areaAt(80, 90), FrameArea.unknown);
    expect(t.missingHistory, 1);
    expect(t.areaAt(200, 201), FrameArea.transition);
    t.boundary(300, FrameArea.unknown);
    expect(t.areaAt(301, 310), FrameArea.unknown);
    expect(t.unknownArea, 1);
    expect(t.areaAt(310, 309), FrameArea.unknown);
    expect(t.invalidInterval, 1);
  });

  test('clock regression fails closed instead of applying an offset', () {
    final t = FrameAttribution()..boundary(1, FrameArea.home);
    calibrate(t);
    t.boundary(100, FrameArea.player);
    t.boundary(99, FrameArea.home);
    expect(t.clockFault, isTrue);
    expect(t.clockVerified, isFalse);
    expect(t.areaAt(120, 130), FrameArea.unknown);
    expect(t.rejectedMarkers, 1);
  });

  test('background and repeated route transitions account for every frame', () {
    final t = FrameAttribution()..boundary(1, FrameArea.home);
    calibrate(t);
    t.boundary(100, FrameArea.transition);
    t.boundary(150, FrameArea.player);
    t.boundary(200, FrameArea.transition);
    t.boundary(250, FrameArea.home);
    t.boundary(300, FrameArea.unknown);
    t.boundary(400, FrameArea.transition);
    t.boundary(450, FrameArea.home);
    expect(t.areaAt(110, 120), FrameArea.transition);
    expect(t.areaAt(151, 160), FrameArea.player);
    expect(t.areaAt(201, 210), FrameArea.transition);
    expect(t.areaAt(251, 260), FrameArea.home);
    expect(t.areaAt(301, 310), FrameArea.unknown);
    expect(t.areaAt(401, 410), FrameArea.transition);
    expect(t.areaAt(451, 460), FrameArea.home);
    expect(t.areaAt(500, 500), FrameArea.unknown);
    expect(t.areaAt(0, 1), FrameArea.unknown);
    expect(t.attributed + t.transitions + t.unverifiedClock +
        t.beforeCalibration + t.missingHistory + t.unknownArea +
        t.noBuild + t.invalidInterval, 9);
  });
}
