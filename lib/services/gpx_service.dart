import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:latlong2/latlong.dart';
import '../models/boat_track.dart';
import '../models/fishing_spot.dart';

class GpxParseResult {
  final List<BoatTrack> tracks;
  final List<FishingSpot> spots;

  const GpxParseResult({
    this.tracks = const [],
    this.spots = const [],
  });

  bool get isEmpty => tracks.isEmpty && spots.isEmpty;
}

class GpxService {
  final Distance _distanceCalc = const Distance();

  static String sanitizeFileName(
    String raw, {
    String fallback = 'fishradar_export',
  }) {
    var clean = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|\s_]+'), '_');
    clean = clean.replaceAll(RegExp(r'^_+|_+$'), '');
    if (clean.isEmpty || clean.toLowerCase() == '.gpx') {
      clean = fallback;
    }
    if (!clean.toLowerCase().endsWith('.gpx')) {
      clean = '$clean.gpx';
    }
    return clean;
  }

  /// Формирует валидный GPX 1.1 XML для треков лодки, точек клёва и объектов инфраструктуры.
  /// При передаче [currentUserId] чужие приватные точки экспортируются
  /// со смещёнными координатами (без раскрытия секретного места автора).
  String buildGpx({
    List<BoatTrack> tracks = const [],
    List<FishingSpot> spots = const [],
    String? currentUserId,
    String documentName = 'FishRadar Export',
  }) {
    final buf = StringBuffer();
    final nowIso = DateTime.now().toUtc().toIso8601String();

    buf.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    buf.writeln(
      '<gpx version="1.1" creator="FishRadar" '
      'xmlns="http://www.topografix.com/GPX/1/1" '
      'xmlns:fishradar="https://fishingradar.ru/gpx/1">',
    );
    buf.writeln('  <metadata>');
    buf.writeln('    <name>${_escapeXml(documentName)}</name>');
    buf.writeln('    <time>$nowIso</time>');
    buf.writeln('  </metadata>');

    for (final spot in spots) {
      final pt = spot.displayPointFor(currentUserId);
      final title = spot.isInfrastructure
          ? (spot.depthMeters > 0
              ? '${spot.fishSpecies} • ${spot.depthMeters.toStringAsFixed(1)} м'
              : spot.fishSpecies)
          : '${spot.fishSpecies} • ${spot.depthMeters.toStringAsFixed(1)} м';

      final descParts = <String>[
        if (spot.isInfrastructure) 'Категория: ${spot.category.label}',
        if (!spot.isInfrastructure || spot.depthMeters > 0)
          'Глубина: ${spot.depthMeters.toStringAsFixed(1)} м',
        if (spot.bottomType.trim().isNotEmpty)
          '${spot.isInfrastructure ? 'Тип' : 'Дно'}: ${spot.bottomType.trim()}',
        if (!spot.isInfrastructure) 'Рыба: ${spot.fishSpecies}',
        if (spot.fishWeightKg != null) 'Вес: ${spot.fishWeightKg} кг',
        if (spot.comment.trim().isNotEmpty) spot.comment.trim(),
      ];

      buf.writeln(
        '  <wpt lat="${pt.latitude.toStringAsFixed(6)}" '
        'lon="${pt.longitude.toStringAsFixed(6)}">',
      );
      buf.writeln('    <time>${spot.createdAt.toUtc().toIso8601String()}</time>');
      buf.writeln('    <name>${_escapeXml(title)}</name>');
      buf.writeln('    <desc>${_escapeXml(descParts.join(' | '))}</desc>');
      buf.writeln(
        '    <type>${_escapeXml(spot.isInfrastructure ? spot.category.label : spot.fishSpecies)}</type>',
      );
      buf.writeln('    <extensions>');
      buf.writeln(
        '      <fishradar:category>${_escapeXml(spot.category.id)}</fishradar:category>',
      );
      buf.writeln(
        '      <fishradar:depth_m>${spot.depthMeters.toStringAsFixed(2)}</fishradar:depth_m>',
      );
      buf.writeln(
        '      <fishradar:bottom_type>${_escapeXml(spot.bottomType)}</fishradar:bottom_type>',
      );
      buf.writeln(
        '      <fishradar:fish_species>${_escapeXml(spot.fishSpecies)}</fishradar:fish_species>',
      );
      if (spot.fishWeightKg != null) {
        buf.writeln(
          '      <fishradar:fish_weight_kg>${spot.fishWeightKg}</fishradar:fish_weight_kg>',
        );
      }
      if (spot.comment.trim().isNotEmpty) {
        buf.writeln(
          '      <fishradar:comment>${_escapeXml(spot.comment.trim())}</fishradar:comment>',
        );
      }
      buf.writeln('    </extensions>');
      buf.writeln('  </wpt>');
    }

    for (final track in tracks) {
      if (track.points.isEmpty) continue;
      buf.writeln('  <trk>');
      buf.writeln('    <name>${_escapeXml(track.name)}</name>');
      buf.writeln(
        '    <desc>${_escapeXml('Дистанция: ${track.distanceMeters.round()} м | Макс. скорость: ${track.maxSpeedKmh.toStringAsFixed(1)} км/ч')}</desc>',
      );
      buf.writeln('    <trkseg>');

      final totalDurationMs = track.endedAt
          .difference(track.startedAt)
          .inMilliseconds
          .clamp(0, 1000000000);
      final count = track.points.length;

      for (var i = 0; i < count; i++) {
        final p = track.points[i];
        DateTime ptTime;
        if (count <= 1 || totalDurationMs == 0) {
          ptTime = track.startedAt;
        } else {
          final offsetMs = ((totalDurationMs * i) / (count - 1)).round();
          ptTime = track.startedAt.add(Duration(milliseconds: offsetMs));
        }

        buf.writeln(
          '      <trkpt lat="${p.latitude.toStringAsFixed(6)}" '
          'lon="${p.longitude.toStringAsFixed(6)}">',
        );
        buf.writeln('        <time>${ptTime.toUtc().toIso8601String()}</time>');
        buf.writeln('      </trkpt>');
      }

      buf.writeln('    </trkseg>');
      buf.writeln('  </trk>');
    }

    buf.writeln('</gpx>');
    return buf.toString();
  }

  /// Разбирает содержимое GPX-файла (точки `<wpt>`, треки `<trk>`, маршруты `<rte>`).
  GpxParseResult parseGpx(
    String xmlContent, {
    bool importPrivateByDefault = true,
  }) {
    if (xmlContent.trim().isEmpty) {
      return const GpxParseResult();
    }

    final now = DateTime.now();
    final metadataBlock = _extractFirstTag(xmlContent, 'metadata');
    final metadataTime = metadataBlock != null
        ? _parseDateTime(_extractFirstTag(metadataBlock, 'time'))
        : null;

    final spots = <FishingSpot>[];
    final wptMatches = RegExp(
      r'<wpt\b([^>]*?)(?:/>|>([\s\S]*?)</wpt>)',
      caseSensitive: false,
    ).allMatches(xmlContent);

    var wptIndex = 0;
    for (final m in wptMatches) {
      final attrs = m.group(1) ?? '';
      final body = m.group(2) ?? '';
      final lat = _parseAttrDouble(attrs, 'lat');
      final lon = _parseAttrDouble(attrs, 'lon');
      if (lat == null ||
          lon == null ||
          lat < -90 ||
          lat > 90 ||
          lon < -180 ||
          lon > 180) {
        continue;
      }

      final name = _extractFirstTag(body, 'name') ?? '';
      final desc = _extractFirstTag(body, 'desc') ?? '';
      final cmt = _extractFirstTag(body, 'cmt') ?? '';
      final typeTag = _extractFirstTag(body, 'type') ?? '';
      final createdAt =
          _parseDateTime(_extractFirstTag(body, 'time')) ?? metadataTime ?? now;

      final extCategory = _extractFirstTag(body, 'fishradar:category');
      final extDepth = _parseDoubleText(
        _extractFirstTag(body, 'fishradar:depth_m'),
      );
      final extBottom = _extractFirstTag(body, 'fishradar:bottom_type');
      final extSpecies = _extractFirstTag(body, 'fishradar:fish_species');
      final extWeight = _parseDoubleText(
        _extractFirstTag(body, 'fishradar:fish_weight_kg'),
      );
      final extComment = _extractFirstTag(body, 'fishradar:comment');

      final category = _inferCategory(
        extCategory: extCategory,
        typeTag: typeTag,
        name: name,
      );

      final depthMeters = extDepth ??
          _extractDepthFromText('$name\n$desc\n$cmt') ??
          0.0;
      final weightKg = extWeight ?? _extractWeightFromText('$desc\n$cmt');

      var fishSpecies = (extSpecies != null && extSpecies.isNotEmpty)
          ? extSpecies
          : (typeTag.isNotEmpty && !category.isInfrastructure ? typeTag : '');
      if (fishSpecies.isEmpty && name.isNotEmpty) {
        if (name.contains('•')) {
          fishSpecies = name.split('•').first.trim();
        } else if (name.length <= 40) {
          fishSpecies = name;
        }
      }
      if (fishSpecies.isEmpty) {
        fishSpecies =
            category.isInfrastructure ? category.label : 'Точка GPX';
      }

      final bottomType = (extBottom != null && extBottom.isNotEmpty)
          ? extBottom
          : 'Импорт GPX';

      var comment = extComment ?? '';
      if (comment.isEmpty) {
        final commentParts = <String>[];
        if (name.isNotEmpty &&
            name != fishSpecies &&
            !name.startsWith('$fishSpecies •') &&
            !desc.contains(name)) {
          commentParts.add(name);
        }
        if (desc.isNotEmpty) {
          commentParts.add(desc);
        } else if (cmt.isNotEmpty) {
          commentParts.add(cmt);
        }
        comment = commentParts.join(' — ');
      }

      spots.add(
        FishingSpot(
          id: 'local-gpx-${now.millisecondsSinceEpoch}-$wptIndex',
          category: category,
          latitude: lat,
          longitude: lon,
          depthMeters: depthMeters,
          bottomType: bottomType,
          fishSpecies: fishSpecies,
          fishWeightKg: weightKg,
          comment: comment,
          isPrivateCircle:
              category.isInfrastructure ? false : importPrivateByDefault,
          isSynced: false,
          createdAt: createdAt,
        ),
      );
      wptIndex++;
    }

    final tracks = <BoatTrack>[];
    final trkMatches = RegExp(
      r'<trk\b[^>]*>([\s\S]*?)</trk>',
      caseSensitive: false,
    ).allMatches(xmlContent);

    var trkIndex = 0;
    for (final m in trkMatches) {
      final body = m.group(1) ?? '';
      final headerOnly = body.replaceAll(
        RegExp(r'<trkseg\b[^>]*>[\s\S]*?</trkseg>', caseSensitive: false),
        '',
      );
      final name = _extractFirstTag(headerOnly, 'name');
      final track = _buildTrackFromPointTag(
        body: body,
        pointTag: 'trkpt',
        fallbackName: (name != null && name.isNotEmpty)
            ? name
            : 'Импорт GPX ${trkIndex + 1}',
        fallbackTime: metadataTime ?? now,
        idSeed: '${now.millisecondsSinceEpoch}-trk-$trkIndex',
      );
      if (track != null) {
        tracks.add(track);
        trkIndex++;
      }
    }

    final rteMatches = RegExp(
      r'<rte\b[^>]*>([\s\S]*?)</rte>',
      caseSensitive: false,
    ).allMatches(xmlContent);

    var rteIndex = 0;
    for (final m in rteMatches) {
      final body = m.group(1) ?? '';
      final headerOnly = body.replaceAll(
        RegExp(
          r'<rtept\b[^>]*?(?:/>|>[\s\S]*?</rtept>)',
          caseSensitive: false,
        ),
        '',
      );
      final name = _extractFirstTag(headerOnly, 'name');
      final track = _buildTrackFromPointTag(
        body: body,
        pointTag: 'rtept',
        fallbackName: (name != null && name.isNotEmpty)
            ? name
            : 'Маршрут GPX ${rteIndex + 1}',
        fallbackTime: metadataTime ?? now,
        idSeed: '${now.millisecondsSinceEpoch}-rte-$rteIndex',
      );
      if (track != null) {
        tracks.add(track);
        rteIndex++;
      }
    }

    return GpxParseResult(tracks: tracks, spots: spots);
  }

  SpotCategory _inferCategory({
    required String? extCategory,
    required String typeTag,
    required String name,
  }) {
    if (extCategory != null && extCategory.trim().isNotEmpty) {
      return SpotCategory.fromId(extCategory);
    }
    final probe = '${typeTag.toLowerCase()} ${name.toLowerCase()}';
    if (probe.contains('слип') || probe.contains('slipway')) {
      return SpotCategory.slipway;
    }
    if (probe.contains('запрет') || probe.contains('forbidden')) {
      return SpotCategory.forbidden;
    }
    if (probe.contains('топляк') ||
        probe.contains('опасн') ||
        probe.contains('hazard') ||
        typeTag.toLowerCase().contains('мель')) {
      return SpotCategory.hazard;
    }
    return SpotCategory.fishingSpot;
  }

  /// Открывает системный диалог сохранения GPX-файла.
  /// Возвращает `true`, если файл сохранён, и `false`, если пользователь отменил выбор.
  Future<bool> saveGpxFile({
    required String fileName,
    required String gpxContent,
    String dialogTitle = 'Сохранить GPX-файл',
  }) async {
    final safeName = sanitizeFileName(fileName);
    final bytes = Uint8List.fromList(utf8.encode(gpxContent));
    final uri = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: safeName,
      bytes: bytes,
    );
    return uri != null;
  }

  /// Открывает проводник для выбора `.gpx` файла и разбирает его содержимое.
  /// Возвращает `null`, если пользователь отменил выбор.
  Future<(String fileName, GpxParseResult result)?> pickAndParseGpxFile() async {
    final picked = await FilePicker.pickFile();
    if (picked == null) return null;

    final bytes = await picked.readAsBytes();
    final content = utf8.decode(bytes, allowMalformed: true);
    final ext = (picked.extension ?? '').toLowerCase();
    final lowerName = picked.name.toLowerCase();
    final looksLikeGpx = ext == 'gpx' ||
        lowerName.endsWith('.gpx') ||
        content.toLowerCase().contains('<gpx');

    if (!looksLikeGpx) {
      throw const FormatException(
        'Выбранный файл не является GPX-треком или набором точек (.gpx)',
      );
    }

    final result = parseGpx(content);
    return (picked.name, result);
  }

  BoatTrack? _buildTrackFromPointTag({
    required String body,
    required String pointTag,
    required String fallbackName,
    required DateTime fallbackTime,
    required String idSeed,
  }) {
    final ptRegex = RegExp(
      '<$pointTag\\b([^>]*?)(?:/>|>([\\s\\S]*?)</$pointTag>)',
      caseSensitive: false,
    );

    final points = <LatLng>[];
    final times = <DateTime?>[];

    for (final m in ptRegex.allMatches(body)) {
      final attrs = m.group(1) ?? '';
      final ptBody = m.group(2) ?? '';
      final lat = _parseAttrDouble(attrs, 'lat');
      final lon = _parseAttrDouble(attrs, 'lon');
      if (lat == null ||
          lon == null ||
          lat < -90 ||
          lat > 90 ||
          lon < -180 ||
          lon > 180) {
        continue;
      }
      points.add(LatLng(lat, lon));
      times.add(_parseDateTime(_extractFirstTag(ptBody, 'time')));
    }

    if (points.length < 2) return null;

    var totalMeters = 0.0;
    var maxSpeedKmh = 0.0;
    for (var i = 1; i < points.length; i++) {
      final segMeters = _distanceCalc.as(
        LengthUnit.Meter,
        points[i - 1],
        points[i],
      );
      totalMeters += segMeters;

      final tPrev = times[i - 1];
      final tCurr = times[i];
      if (tPrev != null && tCurr != null) {
        final dtSec = tCurr.difference(tPrev).inMilliseconds / 1000.0;
        if (dtSec >= 1.0) {
          final speedKmh = (segMeters / dtSec) * 3.6;
          if (speedKmh <= 120.0 && speedKmh > maxSpeedKmh) {
            maxSpeedKmh = speedKmh;
          }
        }
      }
    }

    final validTimes = times.whereType<DateTime>().toList();
    final startedAt = validTimes.isNotEmpty ? validTimes.first : fallbackTime;
    final endedAt = validTimes.isNotEmpty ? validTimes.last : startedAt;

    return BoatTrack(
      id: 'gpx-$idSeed',
      name: fallbackName,
      startedAt: startedAt,
      endedAt: endedAt.isBefore(startedAt) ? startedAt : endedAt,
      distanceMeters: totalMeters,
      maxSpeedKmh: maxSpeedKmh,
      points: points,
    );
  }

  double? _parseAttrDouble(String attrs, String attrName) {
    final match = RegExp(
      '(?:^|\\s)$attrName\\s*=\\s*["\']([^"\']+)["\']',
      caseSensitive: false,
    ).firstMatch(attrs);
    if (match == null) return null;
    return _parseDoubleText(match.group(1));
  }

  double? _parseDoubleText(String? raw) {
    if (raw == null) return null;
    return double.tryParse(raw.trim().replaceAll(',', '.'));
  }

  DateTime? _parseDateTime(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    return DateTime.tryParse(raw.trim())?.toLocal();
  }

  double? _extractDepthFromText(String text) {
    final explicit = RegExp(
      r'(?:глубина|depth|гл\.?)\s*[:=]?\s*(\d+(?:[.,]\d+)?)\s*(?:м|m)?',
      caseSensitive: false,
    ).firstMatch(text);
    if (explicit != null) {
      return _parseDoubleText(explicit.group(1));
    }
    final meters = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*м\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (meters != null) {
      return _parseDoubleText(meters.group(1));
    }
    return null;
  }

  double? _extractWeightFromText(String text) {
    final match = RegExp(
      r'(?:вес|weight)\s*[:=]?\s*(\d+(?:[.,]\d+)?)\s*(?:кг|kg)?',
      caseSensitive: false,
    ).firstMatch(text);
    return match != null ? _parseDoubleText(match.group(1)) : null;
  }

  String? _extractFirstTag(String xml, String tagName) {
    final escapedTag = RegExp.escape(tagName);
    final match = RegExp(
      '<$escapedTag\\b[^>]*>([\\s\\S]*?)</$escapedTag>',
      caseSensitive: false,
    ).firstMatch(xml);
    if (match == null) return null;
    return _unescapeXml(match.group(1) ?? '');
  }

  String _escapeXml(String input) {
    final cleaned = input.replaceAll(
      RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'),
      '',
    );
    return cleaned
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  String _unescapeXml(String input) {
    var text = input.trim();
    text = text.replaceAllMapped(
      RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>'),
      (m) => m.group(1) ?? '',
    );
    return text
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&')
        .trim();
  }
}
