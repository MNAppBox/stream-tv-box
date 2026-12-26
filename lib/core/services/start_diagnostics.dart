/// All native timestamps are offsets from one attempt's monotonic clock.
class StartDiagnostics {
  static String phase({
    required int setup,
    required int manifest,
    required int media,
    required int frame,
    required int total,
  }) {
    if (frame < 0) {
      if (setup < 0) return 'Player wird vorbereitet';
      if (manifest < 0 && media < 0) return 'Warte auf HLS-Liste';
      if (media < 0) return 'Warte auf Medienanforderung';
      return 'Warte auf erstes Bild';
    }
    if (setup < 0 || manifest < setup || media < manifest || frame < media) {
      return 'Startphasen unvollständig';
    }
    if (total < 2500) return 'Schneller Start';
    final stages = <(String, int)>[
      ('Player-Setup', setup),
      ('HLS-Liste', manifest - setup),
      ('Medienanforderung', media - manifest),
      ('Abruf / Decoder', frame - media),
      ('App / Neuversuche', (total - frame).clamp(0, 1 << 30).toInt()),
    ];
    stages.sort((a, b) => b.$2.compareTo(a.$2));
    final longest = stages.first;
    return 'Startanteil: ${longest.$1} · ${(longest.$2 / 1000).toStringAsFixed(2)} s';
  }
}
