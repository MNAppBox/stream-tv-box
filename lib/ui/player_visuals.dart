import 'package:flutter/material.dart';

import 'catalog_channel_tile.dart';
import 'tv_design_tokens.dart';

/// Retains the exact video widget while purely visual overlay state changes.
/// The caller supplies all properties that affect the real surface identity.
class StablePlayerSurface extends StatefulWidget {
  const StablePlayerSurface({
    super.key,
    required this.identity,
    required this.child,
  });

  final Object identity;
  final Widget child;

  @override
  State<StablePlayerSurface> createState() => _StablePlayerSurfaceState();
}

class _StablePlayerSurfaceState extends State<StablePlayerSurface> {
  late Widget _surface = widget.child;

  @override
  void didUpdateWidget(covariant StablePlayerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.identity != oldWidget.identity) {
      _surface = widget.child;
    }
  }

  @override
  Widget build(BuildContext context) => _surface;
}

/// Uses only a decoded catalog image already in Flutter's image cache.
/// It never starts or schedules a network request during playback.
class PlayerChannelMark extends StatefulWidget {
  const PlayerChannelMark({
    super.key,
    required this.name,
    required this.logoUrl,
    required this.size,
  });

  final String name;
  final String? logoUrl;
  final double size;

  @override
  State<PlayerChannelMark> createState() => _PlayerChannelMarkState();
}

class _PlayerChannelMarkState extends State<PlayerChannelMark> {
  ImageInfo? _image;
  ImageStreamCompleter? _completer;
  ImageStreamListener? _listener;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _readCache();
  }

  @override
  void didUpdateWidget(covariant PlayerChannelMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.logoUrl != widget.logoUrl) _readCache();
  }

  void _detach() {
    final listener = _listener;
    final completer = _completer;
    _listener = null;
    _completer = null;
    if (listener != null && completer != null) {
      completer.removeListener(listener);
    }
  }

  Future<void> _readCache() async {
    final revision = ++_revision;
    _detach();
    _image?.dispose();
    _image = null;
    final url = widget.logoUrl;
    if (url == null || url.isEmpty) return;
    try {
      // The exact resize key used by both German and regional catalog grids.
      final provider = ResizeImage.resizeIfNeeded(160, null, NetworkImage(url));
      final key = await provider.obtainKey(ImageConfiguration.empty);
      if (!mounted || revision != _revision) return;
      final cache = PaintingBinding.instance.imageCache;
      if (!cache.statusForKey(key).keepAlive) return;
      // Cache hit only; a cache miss cannot start an image load.
      final completer = cache.putIfAbsent(
        key,
        () => throw StateError('Player logo cache miss'),
        onError: (_, __) {},
      );
      if (completer == null) return;
      final listener = ImageStreamListener(
        (info, _) {
          if (!mounted || revision != _revision || _image != null) {
            info.dispose();
            return;
          }
          setState(() => _image = info);
          // Keep the first decoded frame; no ongoing animated-logo work.
          _detach();
        },
        onError: (_, __) => _detach(),
      );
      _completer = completer;
      _listener = listener;
      completer.addListener(listener);
    } catch (_) {
      // A malformed URL/cache miss cannot affect video playback.
    }
  }

  @override
  void dispose() {
    ++_revision;
    _detach();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.size,
    height: widget.size,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF1F3037),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xFF3B515A)),
      ),
      child: Padding(
        padding: EdgeInsets.all(widget.size >= 52 ? 7 : 4),
        child: _image == null
            ? FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  CatalogLogoFallback.initials(widget.name),
                  style: TextStyle(
                    color: TvDesignTokens.secondaryText,
                    fontSize: widget.size * .31,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              )
            : RawImage(image: _image!.image, fit: BoxFit.contain),
      ),
    ),
  );
}
