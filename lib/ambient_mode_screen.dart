import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'lyrics_service.dart';

class AmbientSongInfo {
  final String id;
  final String title;
  final String artist;
  final String album;
  final String imageUrl;
  final int durationSeconds;

  const AmbientSongInfo({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.imageUrl,
    this.durationSeconds = 0,
  });
}

class AmbientModeScreen extends StatefulWidget {
  final AmbientSongInfo Function() getCurrentSong;
  final Stream<Duration> positionStream;
  final Stream<Duration?> durationStream;
  final Stream<bool> playingStream;
  final Duration initialPosition;
  final Duration initialDuration;
  final bool initialPlaying;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final ValueChanged<Duration> onSeek;
  final ValueNotifier<int> songChangeNotifier;

  const AmbientModeScreen({
    super.key,
    required this.getCurrentSong,
    required this.positionStream,
    required this.durationStream,
    required this.playingStream,
    required this.initialPosition,
    required this.initialDuration,
    required this.initialPlaying,
    required this.onPlayPause,
    required this.onNext,
    required this.onPrevious,
    required this.onSeek,
    required this.songChangeNotifier,
  });

  @override
  State<AmbientModeScreen> createState() => _AmbientModeScreenState();
}

class _AmbientModeScreenState extends State<AmbientModeScreen> {
  final ScrollController _lyricsScrollController = ScrollController();

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<bool>? _playSub;

  late AmbientSongInfo _song;
  late Duration _position;
  late Duration _duration;
  late bool _isPlaying;

  LyricsData? _lyrics;
  bool _isLoadingLyrics = true;
  int _activeLineIndex = -1;
  bool _forceLandscape = true;
  double _dragDeltaX = 0;

  @override
  void initState() {
    super.initState();
    _song = widget.getCurrentSong();
    _position = widget.initialPosition;
    _duration = widget.initialDuration;
    _isPlaying = widget.initialPlaying;

    _enterAmbientOrientation();
    _loadLyricsForCurrentSong();

    widget.songChangeNotifier.addListener(_onSongChanged);

    _posSub = widget.positionStream.listen((pos) {
      if (!mounted) return;
      _position = pos;
      final lyrics = _lyrics;
      if (lyrics != null && lyrics.lines.isNotEmpty) {
        final effectiveDur = _duration.inSeconds > 0
            ? _duration
            : Duration(seconds: _song.durationSeconds);
        final nextIdx = LyricsService.instance
            .getActiveLineIndex(lyrics, pos, effectiveDur);
        if (nextIdx != _activeLineIndex) {
          setState(() => _activeLineIndex = nextIdx);
          _scrollToActiveLine(nextIdx);
          return;
        }
      }
      setState(() {});
    });

    _durSub = widget.durationStream.listen((dur) {
      if (mounted && dur != null && dur.inSeconds > 0) {
        setState(() => _duration = dur);
      }
    });

    _playSub = widget.playingStream.listen((playing) {
      if (mounted) setState(() => _isPlaying = playing);
    });
  }

  void _enterAmbientOrientation() {
    if (kIsWeb) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(
      _forceLandscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [
              DeviceOrientation.portraitUp,
              DeviceOrientation.portraitDown,
            ],
    );
  }

  void _toggleOrientation() {
    setState(() => _forceLandscape = !_forceLandscape);
    _enterAmbientOrientation();
  }

  void _onSongChanged() {
    if (!mounted) return;
    final nextSong = widget.getCurrentSong();
    if (nextSong.id != _song.id) {
      setState(() {
        _song = nextSong;
        _activeLineIndex = -1;
        _position = Duration.zero;
      });
      _loadLyricsForCurrentSong();
    }
  }

  Future<void> _loadLyricsForCurrentSong() async {
    final targetId = _song.id;
    setState(() {
      _isLoadingLyrics = true;
      _lyrics = null;
      _activeLineIndex = -1;
    });

    final result = await LyricsService.instance.fetchLyrics(
      songId: _song.id,
      title: _song.title,
      artist: _song.artist,
      album: _song.album,
      durationSeconds: _song.durationSeconds,
    );

    if (!mounted || _song.id != targetId) return;
    setState(() {
      _lyrics = result;
      _isLoadingLyrics = false;
      if (result != null && result.lines.isNotEmpty) {
        final effectiveDur = _duration.inSeconds > 0
            ? _duration
            : Duration(seconds: _song.durationSeconds);
        _activeLineIndex = LyricsService.instance
            .getActiveLineIndex(result, _position, effectiveDur);
      }
    });
    if (_activeLineIndex > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToActiveLine(_activeLineIndex);
      });
    }
  }

  void _scrollToActiveLine(int index) {
    if (!_lyricsScrollController.hasClients || index < 0) return;
    final maxScroll = _lyricsScrollController.position.maxScrollExtent;
    const approxItemHeight = 52.0;
    final viewport = _lyricsScrollController.position.viewportDimension;
    final target = ((index * approxItemHeight) - (viewport * 0.35))
        .clamp(0.0, maxScroll);
    _lyricsScrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    widget.songChangeNotifier.removeListener(_onSongChanged);
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();
    _lyricsScrollController.dispose();
    if (!kIsWeb) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onHorizontalDragStart: (_) => _dragDeltaX = 0,
        onHorizontalDragUpdate: (d) => _dragDeltaX += d.delta.dx,
        onHorizontalDragEnd: (_) {
          if (_dragDeltaX > 90) {
            widget.onPrevious();
          } else if (_dragDeltaX < -90) {
            widget.onNext();
          }
          _dragDeltaX = 0;
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Low-opacity heavily blurred album thumbnail background
            if (_song.imageUrl.isNotEmpty)
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
                  child: Opacity(
                    opacity: 0.22,
                    child: Image.network(
                      _song.imageUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            // Subtle dark ambient gradient scrim for crisp readability
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xCC0A0A0C),
                      Color(0xB3000000),
                      Color(0xE0050507),
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  _buildTopBar(),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isLandscape = kIsWeb
                            ? (_forceLandscape && constraints.maxWidth > 600)
                            : constraints.maxWidth > constraints.maxHeight;
                        return isLandscape
                            ? _buildLandscapeLayout()
                            : _buildPortraitLayout();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white70),
            tooltip: 'Exit Ambient Mode',
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 4),
          const Text(
            'AMBIENT MODE',
            style: TextStyle(
              color: Colors.white60,
              fontSize: 11,
              letterSpacing: 3,
              fontFamily: 'monospace',
            ),
          ),
          if (_lyrics != null) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _lyrics!.isSynced ? 'SYNCED · ${_lyrics!.source}' : _lyrics!.source,
                style: const TextStyle(color: Colors.white54, fontSize: 10),
              ),
            ),
          ],
          const Spacer(),
          IconButton(
            icon: Icon(
              _forceLandscape
                  ? Icons.screen_lock_portrait_rounded
                  : Icons.screen_lock_landscape_rounded,
              color: Colors.white70,
            ),
            tooltip: _forceLandscape ? 'Switch to Portrait' : 'Switch to Landscape',
            onPressed: _toggleOrientation,
          ),
        ],
      ),
    );
  }

  Widget _buildLandscapeLayout() {
    return Row(
      children: [
        Expanded(
          flex: 4,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 20, 20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(child: _buildArtwork(maxSize: 260)),
                const SizedBox(height: 18),
                _buildSongTitleBlock(centered: true),
                const SizedBox(height: 14),
                _buildProgressBar(),
                const SizedBox(height: 6),
                _buildPlaybackControls(),
              ],
            ),
          ),
        ),
        Expanded(
          flex: 6,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 28, 16),
            child: _buildLyricsPanel(),
          ),
        ),
      ],
    );
  }

  Widget _buildPortraitLayout() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        children: [
          Row(
            children: [
              _buildArtwork(maxSize: 78),
              const SizedBox(width: 14),
              Expanded(child: _buildSongTitleBlock(centered: false)),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(child: _buildLyricsPanel()),
          const SizedBox(height: 10),
          _buildProgressBar(),
          const SizedBox(height: 4),
          _buildPlaybackControls(),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildArtwork({required double maxSize}) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxSize, maxHeight: maxSize),
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: _song.imageUrl.isNotEmpty
                ? Image.network(
                    _song.imageUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => _artworkPlaceholder(),
                  )
                : _artworkPlaceholder(),
          ),
        ),
      ),
    );
  }

  Widget _artworkPlaceholder() {
    return Container(
      color: const Color(0xFF1C1C1E),
      child: const Center(
        child: Icon(Icons.music_note_rounded, color: Colors.white38, size: 42),
      ),
    );
  }

  Widget _buildSongTitleBlock({required bool centered}) {
    return Column(
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _song.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : TextAlign.left,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _song.artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : TextAlign.left,
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 13,
          ),
        ),
      ],
    );
  }

  Widget _buildProgressBar() {
    final totalMs = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds
        : (_song.durationSeconds * 1000);
    final safeMax = totalMs > 0 ? totalMs.toDouble() : 1.0;
    final currentVal = _position.inMilliseconds.toDouble().clamp(0.0, safeMax);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white24,
            thumbColor: Colors.white,
          ),
          child: Slider(
            min: 0,
            max: safeMax,
            value: currentVal,
            onChanged: (v) => widget.onSeek(Duration(milliseconds: v.round())),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _formatDuration(_position),
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
              Text(
                _formatDuration(Duration(milliseconds: totalMs)),
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPlaybackControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 32),
          onPressed: widget.onPrevious,
        ),
        const SizedBox(width: 14),
        Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
          child: IconButton(
            icon: Icon(
              _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: Colors.black,
              size: 30,
            ),
            onPressed: widget.onPlayPause,
          ),
        ),
        const SizedBox(width: 14),
        IconButton(
          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 32),
          onPressed: widget.onNext,
        ),
      ],
    );
  }

  Widget _buildLyricsPanel() {
    if (_isLoadingLyrics) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white54, strokeWidth: 2),
      );
    }

    final lyrics = _lyrics;
    if (lyrics == null || lyrics.lines.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined, color: Colors.white30, size: 42),
            SizedBox(height: 12),
            Text(
              'No lyrics available for this song',
              style: TextStyle(color: Colors.white54, fontSize: 15),
            ),
          ],
        ),
      );
    }

    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.1, 0.88, 1.0],
      ).createShader(bounds),
      blendMode: BlendMode.dstIn,
      child: ListView.builder(
        controller: _lyricsScrollController,
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 8),
        itemCount: lyrics.lines.length,
        itemBuilder: (context, index) {
          final line = lyrics.lines[index];
          final isActive = index == _activeLineIndex;
          final isPast = _activeLineIndex >= 0 && index < _activeLineIndex;

          return GestureDetector(
            onTap: line.timestamp != null
                ? () => widget.onSeek(line.timestamp!)
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOut,
                style: TextStyle(
                  color: isActive
                      ? Colors.white
                      : isPast
                          ? Colors.white.withValues(alpha: 0.32)
                          : Colors.white.withValues(alpha: 0.45),
                  fontSize: isActive ? 24 : 18,
                  fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                  height: 1.35,
                  shadows: isActive
                      ? [
                          Shadow(
                            color: Colors.white.withValues(alpha: 0.35),
                            blurRadius: 16,
                          ),
                        ]
                      : null,
                ),
                child: Text(line.text),
              ),
            ),
          );
        },
      ),
    );
  }
}
