import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:mbtiles/mbtiles.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'api_service.dart';

class LocalMbtilesInfo {
  final String path;
  final String fileName;
  final int sizeBytes;

  const LocalMbtilesInfo({
    required this.path,
    required this.fileName,
    required this.sizeBytes,
  });
}

class CloudMbtilesInfo {
  final String name;
  final int sizeBytes;
  final String downloadUrl;

  const CloudMbtilesInfo({
    required this.name,
    required this.sizeBytes,
    required this.downloadUrl,
  });
}

class RegionLayerCacheInfo {
  final String layerId;
  final int tileCount;
  final int sizeBytes;

  const RegionLayerCacheInfo({
    required this.layerId,
    required this.tileCount,
    required this.sizeBytes,
  });
}

class RegionDownloadResult {
  final int downloadedCount;
  final int skippedExistingCount;
  final int failedCount;
  final int downloadedBytes;
  final bool cancelled;

  const RegionDownloadResult({
    required this.downloadedCount,
    required this.skippedExistingCount,
    required this.failedCount,
    required this.downloadedBytes,
    required this.cancelled,
  });
}

class OfflineMapService {
  static const String standardUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String satelliteUrlTemplate =
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  static const String hybridTransportUrlTemplate =
      'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}';
  static const String hybridLabelsUrlTemplate =
      'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}';
  static const String seamarkUrlTemplate =
      'https://tiles.openseamap.org/seamark/{z}/{x}/{y}.png';
  static const String seamarkFallbackUrlTemplate =
      'https://t1.openseamap.org/seamark/{z}/{x}/{y}.png';
  static const String topoReliefUrlTemplate =
      'https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png';

  static const int maxRegionTilesPerDownload = 2500;

  static const String layerIdStandard = 'base_standard';
  static const String layerIdSatellite = 'base_satellite';
  static const String layerIdSeamarks = 'seamarks';

  static String overlayLayerIdForUrl(String url) {
    var hash = 0x811c9dc5;
    for (final code in url.trim().codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return 'overlay_${hash.toRadixString(16)}';
  }

  static String layerLabel(String layerId) {
    if (layerId == layerIdStandard) return 'Карта';
    if (layerId == layerIdSatellite) return 'Спутник';
    if (layerId == layerIdSeamarks) return 'Водные знаки';
    if (layerId.startsWith('overlay_')) return 'Доп. слой (URL)';
    return layerId;
  }

  BuiltInMapCachingProvider _cachingProvider =
      BuiltInMapCachingProvider.getOrCreateInstance(
    overrideFreshAge: const Duration(days: 30),
  );

  String? _regionTilesBasePath;
  final Set<String> _layersWithTiles = {};

  NetworkTileProvider createTileProvider() {
    return NetworkTileProvider(
      cachingProvider: _cachingProvider,
      silenceExceptions: true,
      headers: <String, String>{
        'User-Agent': 'FishingRadar/0.3.0 (ru.fishingradar.app)',
      },
    );
  }

  TileProvider createLayeredTileProvider({required String layerId}) {
    return _OfflineRegionTileProvider(
      offlineService: this,
      layerId: layerId,
      networkFallback: createTileProvider(),
    );
  }

  TileProvider createMbtilesTileProvider(String path) {
    return MbTilesTileProvider.fromPath(path: path);
  }

  Future<void> clearCache() async {
    await _cachingProvider.destroy(deleteCache: true);
    _cachingProvider = BuiltInMapCachingProvider.getOrCreateInstance(
      overrideFreshAge: const Duration(days: 30),
    );
  }

  static String formatFileSize(int bytes) {
    if (bytes <= 0) return '0 КБ';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).round()} КБ';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';
  }

  static int _lonToTileX(double lon, int zoom) {
    final n = 1 << zoom;
    final x = ((lon + 180.0) / 360.0 * n).floor();
    return x.clamp(0, n - 1);
  }

  static int _latToTileY(double lat, int zoom) {
    final n = 1 << zoom;
    final clampedLat = lat.clamp(-85.05112878, 85.05112878);
    final latRad = clampedLat * math.pi / 180.0;
    final mercN = math.log(math.tan(latRad) + 1.0 / math.cos(latRad));
    final y = ((1.0 - mercN / math.pi) / 2.0 * n).floor();
    return y.clamp(0, n - 1);
  }

  static int countTilesInBounds(
    LatLngBounds bounds,
    int minZoom,
    int maxZoom,
  ) {
    if (minZoom > maxZoom) return 0;
    var total = 0;
    for (var z = minZoom; z <= maxZoom; z++) {
      final xMin = _lonToTileX(bounds.west, z);
      final xMax = _lonToTileX(bounds.east, z);
      final yMin = _latToTileY(bounds.north, z);
      final yMax = _latToTileY(bounds.south, z);
      if (xMax >= xMin && yMax >= yMin) {
        total += (xMax - xMin + 1) * (yMax - yMin + 1);
      }
    }
    return total;
  }

  static List<({int z, int x, int y})> buildTileGrid(
    LatLngBounds bounds,
    int minZoom,
    int maxZoom,
  ) {
    final list = <({int z, int x, int y})>[];
    if (minZoom > maxZoom) return list;
    for (var z = minZoom; z <= maxZoom; z++) {
      final xMin = _lonToTileX(bounds.west, z);
      final xMax = _lonToTileX(bounds.east, z);
      final yMin = _latToTileY(bounds.north, z);
      final yMax = _latToTileY(bounds.south, z);
      if (xMax < xMin || yMax < yMin) continue;
      for (var x = xMin; x <= xMax; x++) {
        for (var y = yMin; y <= yMax; y++) {
          list.add((z: z, x: x, y: y));
        }
      }
    }
    return list;
  }

  /// Подставляет {z}, {x}, {y}, {-y} (TMS) и {s} (поддомен).
  static String resolveTileUrl(
    String template,
    int z,
    int x,
    int y, {
    List<String> subdomains = const ['a', 'b', 'c'],
  }) {
    final tmsY = (1 << z) - 1 - y;
    var url = template
        .replaceAll('{z}', '$z')
        .replaceAll('{x}', '$x')
        .replaceAll('{y}', '$y')
        .replaceAll('{-y}', '$tmsY');
    if (url.contains('{s}') && subdomains.isNotEmpty) {
      final sub = subdomains[(x + y).abs() % subdomains.length];
      url = url.replaceAll('{s}', sub);
    }
    return url;
  }

  Future<Directory> _getRegionTilesDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/offline_region_tiles');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _regionTilesBasePath = dir.path;
    return dir;
  }

  Future<void> initRegionTileIndex() async {
    try {
      final dir = await _getRegionTilesDir();
      final children = await dir.list().toList();
      _layersWithTiles.clear();
      for (final entity in children) {
        if (entity is Directory) {
          final id = entity.uri.pathSegments
              .where((s) => s.isNotEmpty)
              .lastOrNull;
          if (id != null && id.isNotEmpty) {
            _layersWithTiles.add(id);
          }
        }
      }
    } catch (_) {}
  }

  File? findRegionTileFile({
    required String layerId,
    required int z,
    required int x,
    required int y,
  }) {
    final base = _regionTilesBasePath;
    if (base == null || !_layersWithTiles.contains(layerId)) return null;
    final file = File('$base/$layerId/$z/$x/$y.tile');
    return file.existsSync() ? file : null;
  }

  Future<RegionDownloadResult> downloadRegionTiles({
    required String layerId,
    required String urlTemplate,
    required LatLngBounds bounds,
    required int minZoom,
    required int maxZoom,
    required void Function(int processed, int total, int bytes) onProgress,
    required bool Function() isCancelled,
  }) async {
    final coords = buildTileGrid(bounds, minZoom, maxZoom);
    if (coords.isEmpty) {
      return const RegionDownloadResult(
        downloadedCount: 0,
        skippedExistingCount: 0,
        failedCount: 0,
        downloadedBytes: 0,
        cancelled: false,
      );
    }
    if (coords.length > maxRegionTilesPerDownload) {
      throw FormatException(
        'Слишком большая область (${coords.length} тайлов, лимит $maxRegionTilesPerDownload)',
      );
    }

    final rootDir = await _getRegionTilesDir();
    _layersWithTiles.add(layerId);

    var cursor = 0;
    var processed = 0;
    var downloaded = 0;
    var skipped = 0;
    var failed = 0;
    var totalBytes = 0;

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);

    Future<void> worker() async {
      while (true) {
        if (isCancelled()) return;
        final idx = cursor++;
        if (idx >= coords.length) return;

        final c = coords[idx];
        final tileFile = File(
          '${rootDir.path}/$layerId/${c.z}/${c.x}/${c.y}.tile',
        );

        try {
          if (await tileFile.exists() && await tileFile.length() > 0) {
            skipped++;
          } else {
            final url = resolveTileUrl(urlTemplate, c.z, c.x, c.y);
            final req = await client
                .getUrl(Uri.parse(url))
                .timeout(const Duration(seconds: 10));
            req.headers.set(
              'User-Agent',
              'FishingRadar/0.3.0 (ru.fishingradar.app)',
            );
            final res =
                await req.close().timeout(const Duration(seconds: 12));
            if (res.statusCode >= 200 && res.statusCode < 300) {
              final bytes = <int>[];
              await for (final chunk in res) {
                bytes.addAll(chunk);
              }
              if (bytes.isNotEmpty) {
                await tileFile.parent.create(recursive: true);
                await tileFile.writeAsBytes(bytes, flush: false);
                downloaded++;
                totalBytes += bytes.length;
              } else {
                failed++;
              }
            } else {
              await res.drain<void>();
              failed++;
            }
          }
        } catch (_) {
          failed++;
        }

        processed++;
        if (processed % 5 == 0 || processed == coords.length) {
          onProgress(processed, coords.length, totalBytes);
        }
      }
    }

    try {
      await Future.wait(List.generate(4, (_) => worker()));
      onProgress(processed, coords.length, totalBytes);
      return RegionDownloadResult(
        downloadedCount: downloaded,
        skippedExistingCount: skipped,
        failedCount: failed,
        downloadedBytes: totalBytes,
        cancelled: isCancelled(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<List<RegionLayerCacheInfo>> listRegionCaches() async {
    final rootDir = await _getRegionTilesDir();
    final entities = await rootDir.list().toList();
    final result = <RegionLayerCacheInfo>[];

    for (final entity in entities) {
      if (entity is! Directory) continue;
      final layerId =
          entity.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
      if (layerId == null || layerId.isEmpty) continue;

      var count = 0;
      var bytes = 0;
      await for (final item in entity.list(recursive: true, followLinks: false)) {
        if (item is File) {
          count++;
          bytes += await item.length();
        }
      }
      if (count > 0) {
        result.add(
          RegionLayerCacheInfo(
            layerId: layerId,
            tileCount: count,
            sizeBytes: bytes,
          ),
        );
      }
    }

    result.sort((a, b) => a.layerId.compareTo(b.layerId));
    return result;
  }

  Future<void> deleteRegionCache(String layerId) async {
    final rootDir = await _getRegionTilesDir();
    final dir = Directory('${rootDir.path}/$layerId');
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    _layersWithTiles.remove(layerId);
  }

  Future<Directory> _getMbtilesDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/offline_maps');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<List<LocalMbtilesInfo>> listLocalMbtiles() async {
    final dir = await _getMbtilesDir();
    final entities = await dir.list().toList();
    final items = <LocalMbtilesInfo>[];

    for (final entity in entities) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.toLowerCase().endsWith('.mbtiles')) continue;
      final stat = await entity.stat();
      items.add(
        LocalMbtilesInfo(
          path: entity.path,
          fileName: name,
          sizeBytes: stat.size,
        ),
      );
    }

    items.sort((a, b) => a.fileName.compareTo(b.fileName));
    return items;
  }

  Future<LocalMbtilesInfo> importPickedMbtiles(PlatformFile picked) async {
    var rawName = picked.name.trim();
    if (rawName.isEmpty) {
      rawName = 'imported_${DateTime.now().millisecondsSinceEpoch}.mbtiles';
    }
    final lower = rawName.toLowerCase();
    if (!lower.endsWith('.mbtiles')) {
      if (rawName.contains('.')) {
        throw FormatException('Выберите файл .mbtiles (выбран: $rawName)');
      }
      rawName = '$rawName.mbtiles';
    }

    final dir = await _getMbtilesDir();
    final safeName = rawName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final destPath = '${dir.path}/$safeName';
    final destFile = File(destPath);

    try {
      final localPath = picked.path;
      if (localPath != null &&
          localPath.isNotEmpty &&
          File(localPath).existsSync()) {
        await File(localPath).openRead().pipe(destFile.openWrite());
      } else {
        final sink = destFile.openWrite();
        try {
          await for (final chunk in picked.readAsByteStream()) {
            sink.add(chunk);
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
      }
    } catch (e) {
      if (await destFile.exists()) await destFile.delete();
      throw FormatException('Не удалось прочитать файл с устройства: $e');
    }

    try {
      _validateMbtilesFile(destPath);
    } catch (e) {
      if (await destFile.exists()) await destFile.delete();
      rethrow;
    }

    final stat = await destFile.stat();
    return LocalMbtilesInfo(
      path: destPath,
      fileName: safeName,
      sizeBytes: stat.size,
    );
  }

  Future<LocalMbtilesInfo?> downloadMbtilesFromUrl({
    required String url,
    required String fileName,
    required void Function(int receivedBytes, int totalBytes) onProgress,
    required bool Function() isCancelled,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('Некорректная ссылка на файл');
    }

    final cleanName =
        fileName.trim().isEmpty ? 'region.mbtiles' : fileName.trim();
    final finalName = cleanName.toLowerCase().endsWith('.mbtiles')
        ? cleanName
        : '$cleanName.mbtiles';
    final safeName = finalName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

    final dir = await _getMbtilesDir();
    final destPath = '${dir.path}/$safeName';
    final partFile = File('$destPath.part');
    if (await partFile.exists()) await partFile.delete();

    final client = HttpClient();
    IOSink? sink;
    try {
      final request = await client.getUrl(uri);
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Сервер вернул ошибку ${response.statusCode}',
          uri: uri,
        );
      }

      final total = response.contentLength;
      var received = 0;
      var lastReported = 0;
      final writeSink = partFile.openWrite();
      sink = writeSink;

      await for (final chunk in response) {
        if (isCancelled()) {
          await writeSink.close();
          sink = null;
          if (await partFile.exists()) await partFile.delete();
          return null;
        }
        writeSink.add(chunk);
        received += chunk.length;
        if (received - lastReported >= 65536 || received == total) {
          lastReported = received;
          onProgress(received, total);
        }
      }

      await writeSink.flush();
      await writeSink.close();
      sink = null;

      onProgress(received, total);
      _validateMbtilesFile(partFile.path);

      final destFile = File(destPath);
      if (await destFile.exists()) await destFile.delete();
      await partFile.rename(destPath);

      final stat = await destFile.stat();
      return LocalMbtilesInfo(
        path: destPath,
        fileName: safeName,
        sizeBytes: stat.size,
      );
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      if (await partFile.exists()) await partFile.delete();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<CloudMbtilesInfo>> listCloudMbtiles() async {
    final api = ApiService();
    if (!api.isBackendConfigured) return [];
    try {
      final objects = await Supabase.instance.client.storage
          .from('offline-maps')
          .list();

      final list = <CloudMbtilesInfo>[];
      for (final obj in objects) {
        if (!obj.name.toLowerCase().endsWith('.mbtiles')) continue;
        final url = Supabase.instance.client.storage
            .from('offline-maps')
            .getPublicUrl(obj.name);
        final size = (obj.metadata?['size'] as num?)?.toInt() ?? 0;
        list.add(
          CloudMbtilesInfo(
            name: obj.name,
            sizeBytes: size,
            downloadUrl: url,
          ),
        );
      }
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> deleteLocalMbtiles(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  void _validateMbtilesFile(String path) {
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() < 16) {
      throw const FormatException('Файл пустой или слишком мал для .mbtiles');
    }

    final raf = file.openSync(mode: FileMode.read);
    try {
      final headerBytes = raf.readSync(15);
      final headerText = String.fromCharCodes(headerBytes);
      if (headerText != 'SQLite format 3') {
        throw const FormatException(
          'Файл не является базой SQLite .mbtiles (возможно, это архив или HTML)',
        );
      }
    } finally {
      raf.closeSync();
    }

    MbTiles? db;
    try {
      db = MbTiles(path: path);
      try {
        db.getMetadata();
      } catch (_) {
        // Некоторые экспорты (SAS.Planet / MobAC) имеют нестандартную metadata,
        // поэтому проверяем читаемость таблицы тайлов напрямую.
        db.getTile(z: 0, x: 0, y: 0);
      }
    } catch (e) {
      throw FormatException('Не удалось открыть .mbtiles: $e');
    } finally {
      try {
        db?.close();
      } catch (_) {}
    }
  }
}

class _OfflineRegionTileProvider extends TileProvider {
  final OfflineMapService offlineService;
  final String layerId;
  final TileProvider networkFallback;

  _OfflineRegionTileProvider({
    required this.offlineService,
    required this.layerId,
    required this.networkFallback,
  }) : super(headers: Map<String, String>.from(networkFallback.headers));

  @override
  bool get supportsCancelLoading => networkFallback.supportsCancelLoading;

  @override
  ImageProvider getImage(
    TileCoordinates coordinates,
    TileLayer options,
  ) {
    final file = offlineService.findRegionTileFile(
      layerId: layerId,
      z: coordinates.z,
      x: coordinates.x,
      y: coordinates.y,
    );
    if (file != null) {
      return FileImage(file);
    }
    return networkFallback.getImage(coordinates, options);
  }

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) {
    final file = offlineService.findRegionTileFile(
      layerId: layerId,
      z: coordinates.z,
      x: coordinates.x,
      y: coordinates.y,
    );
    if (file != null) {
      return FileImage(file);
    }
    return networkFallback.getImageWithCancelLoadingSupport(
      coordinates,
      options,
      cancelLoading,
    );
  }

  @override
  void dispose() {
    networkFallback.dispose();
    super.dispose();
  }
}
