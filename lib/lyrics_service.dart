import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class LyricLine {
  final Duration? timestamp;
  final String text;

  const LyricLine({this.timestamp, required this.text});
}

class LyricsData {
  final List<LyricLine> lines;
  final bool isSynced;
  final String source;

  const LyricsData({
    required this.lines,
    required this.isSynced,
    required this.source,
  });

  bool get isEmpty => lines.isEmpty;
}

class LyricsService {
  LyricsService._();
  static final LyricsService instance = LyricsService._();

  static const String _jioSaavnApiUrl = 'https://jiosaavn-api.vercel.app';
  final Map<String, LyricsData?> _cache = {};

  Future<LyricsData?> fetchLyrics({
    required String songId,
    required String title,
    required String artist,
    String album = '',
    int durationSeconds = 0,
  }) async {
    final cacheKey = songId.isNotEmpty ? songId : '$title|$artist';
    if (_cache.containsKey(cacheKey)) {
      return _cache[cacheKey];
    }

    // 1. Try LRCLIB first for exact timestamped LRC lyrics
    final lrcData = await _fetchFromLrcLib(
      title: title,
      artist: artist,
      album: album,
      durationSeconds: durationSeconds,
    );
    if (lrcData != null && lrcData.lines.isNotEmpty) {
      _cache[cacheKey] = lrcData;
      return lrcData;
    }

    // 2. Fallback to prono69/jio-savan-api /lyrics?id=
    if (songId.isNotEmpty) {
      final saavnData = await _fetchFromJioSaavn(songId);
      if (saavnData != null && saavnData.lines.isNotEmpty) {
        _cache[cacheKey] = saavnData;
        return saavnData;
      }
    }

    _cache[cacheKey] = null;
    return null;
  }

  Future<LyricsData?> _fetchFromLrcLib({
    required String title,
    required String artist,
    String album = '',
    int durationSeconds = 0,
  }) async {
    final cleanTitle = _cleanTitle(title);
    final primaryArtist = artist.split(',').first.trim();
    if (cleanTitle.isEmpty) return null;

    try {
      final queryParams = <String, String>{
        'track_name': cleanTitle,
        if (primaryArtist.isNotEmpty && primaryArtist != 'Unknown Artist')
          'artist_name': primaryArtist,
        if (album.isNotEmpty && album != 'Unknown Album') 'album_name': album,
        if (durationSeconds > 0) 'duration': durationSeconds.toString(),
      };
      final uri = Uri.https('lrclib.net', '/api/get', queryParams);
      final response = await http
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final synced = data['syncedLyrics']?.toString() ?? '';
        if (synced.trim().isNotEmpty) {
          final parsed = parseLrc(synced);
          if (parsed.isNotEmpty) {
            return LyricsData(lines: parsed, isSynced: true, source: 'LRCLIB');
          }
        }
        final plain = data['plainLyrics']?.toString() ?? '';
        if (plain.trim().isNotEmpty) {
          final parsed = _parsePlainLines(plain);
          if (parsed.isNotEmpty) {
            return LyricsData(lines: parsed, isSynced: false, source: 'LRCLIB');
          }
        }
      }
    } catch (e) {
      debugPrint('LRCLIB lyrics fetch failed: $e');
    }
    return null;
  }

  Future<LyricsData?> _fetchFromJioSaavn(String songId) async {
    try {
      final uri = Uri.parse(
        '$_jioSaavnApiUrl/lyrics?id=${Uri.encodeComponent(songId)}',
      );
      final response = await http
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['lyrics'] != null) {
          final raw = data['lyrics'].toString();
          final cleaned = raw
              .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
              .replaceAll(RegExp(r'<[^>]*>'), '')
              .replaceAll('&amp;', '&')
              .replaceAll('&quot;', '"')
              .replaceAll('&#039;', "'")
              .replaceAll('&lt;', '<')
              .replaceAll('&gt;', '>');
          final lines = _parsePlainLines(cleaned);
          if (lines.isNotEmpty) {
            return LyricsData(
              lines: lines,
              isSynced: false,
              source: 'JioSaavn',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('JioSaavn lyrics fetch failed: $e');
    }
    return null;
  }

  List<LyricLine> parseLrc(String lrc) {
    final regex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)');
    final lines = <LyricLine>[];

    for (final rawLine in lrc.split('\n')) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      final match = regex.firstMatch(trimmed);
      if (match != null) {
        final minutes = int.tryParse(match.group(1)!) ?? 0;
        final seconds = int.tryParse(match.group(2)!) ?? 0;
        final fracStr = match.group(3) ?? '0';
        final millis = fracStr.length == 1
            ? int.parse(fracStr) * 100
            : fracStr.length == 2
                ? int.parse(fracStr) * 10
                : int.parse(fracStr.substring(0, 3));
        final text = (match.group(4) ?? '').trim();
        if (text.isNotEmpty) {
          lines.add(LyricLine(
            timestamp: Duration(
              minutes: minutes,
              seconds: seconds,
              milliseconds: millis,
            ),
            text: text,
          ));
        }
      }
    }

    lines.sort((a, b) => (a.timestamp ?? Duration.zero)
        .compareTo(b.timestamp ?? Duration.zero));
    return lines;
  }

  List<LyricLine> _parsePlainLines(String raw) {
    final lines = <LyricLine>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        lines.add(LyricLine(text: trimmed));
      }
    }
    return lines;
  }

  String _cleanTitle(String title) {
    return title
        .replaceAll(RegExp(r'\s*\([^)]*\)'), '')
        .replaceAll(RegExp(r'\s*\[[^\]]*\]'), '')
        .trim();
  }

  int getActiveLineIndex(
    LyricsData data,
    Duration position,
    Duration duration,
  ) {
    if (data.lines.isEmpty) return -1;

    if (data.isSynced) {
      int active = 0;
      for (int i = 0; i < data.lines.length; i++) {
        final ts = data.lines[i].timestamp;
        if (ts != null && position >= ts) {
          active = i;
        } else {
          break;
        }
      }
      return active;
    }

    // Smooth proportional estimate for unsynced plain lyrics
    if (duration.inMilliseconds <= 0) return 0;
    final ratio = (position.inMilliseconds / duration.inMilliseconds)
        .clamp(0.0, 0.999);
    return (ratio * data.lines.length).floor().clamp(0, data.lines.length - 1);
  }
}
