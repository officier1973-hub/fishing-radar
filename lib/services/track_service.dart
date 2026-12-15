import 'dart:convert';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/boat_track.dart';
import '../models/fishing_spot.dart';

enum BaseMapType { standard, satellite, hybrid }

enum RingPreset {
  off('Выкл', []),
  shore('Берег (25/50/100 м)', [25.0, 50.0, 100.0]),
  boat('Лодка (50/100/200 м)', [50.0, 100.0, 200.0]),
  openWater('Большая вода (100/250/500 м)', [100.0, 250.0, 500.0]);

  final String label;
  final List<double> radii;

  const RingPreset(this.label, this.radii);
}

enum DepthFilter {
  all('Все глубины'),
  shallow('Мель (< 3 м)'),
  mid('Бровка (3–7 м)'),
  deep('Ямы (> 7 м)');

  final String label;
  const DepthFilter(this.label);

  bool matches(double depth) {
    return switch (this) {
      DepthFilter.all => true,
      DepthFilter.shallow => depth < 3.0,
      DepthFilter.mid => depth >= 3.0 && depth <= 7.0,
      DepthFilter.deep => depth > 7.0,
    };
  }
}

class SavedOverlaySource {
  final String id;
  final String name;
  final String urlTemplate;

  const SavedOverlaySource({
    required this.id,
    required this.name,
    required this.urlTemplate,
  });

  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, 'url_template': urlTemplate};
  }

  factory SavedOverlaySource.fromJson(Map<String, dynamic> json) {
    return SavedOverlaySource(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Слой').toString(),
      urlTemplate: (json['url_template'] ?? '').toString(),
    );
  }
}

class MapLayerSettings {
  static const Set<SpotCategory> allCategories = {
    SpotCategory.fishingSpot,
    SpotCategory.slipway,
    SpotCategory.hazard,
    SpotCategory.forbidden,
  };

  final BaseMapType baseMap;
  final bool showSeamarks;
  final bool onlyMySpots;
  final String fishFilter;
  final RingPreset ringPreset;
  final DepthFilter depthFilter;
  final Set<SpotCategory> visibleCategories;
  final String? activeMbtilesPath;
  final String? overlayMbtilesPath;
  final String? overlayTileUrl;
  final double overlayOpacity;

  const MapLayerSettings({
    this.baseMap = BaseMapType.standard,
    this.showSeamarks = false,
    this.onlyMySpots = false,
    this.fishFilter = '',
    this.ringPreset = RingPreset.boat,
    this.depthFilter = DepthFilter.all,
    this.visibleCategories = allCategories,
    this.activeMbtilesPath,
    this.overlayMbtilesPath,
    this.overlayTileUrl,
    this.overlayOpacity = 0.70,
  });

  bool get hasAnyOverlay =>
      (overlayMbtilesPath != null && overlayMbtilesPath!.isNotEmpty) ||
      (overlayTileUrl != null && overlayTileUrl!.trim().isNotEmpty);

  bool get hasCategoryFilter => visibleCategories.length < SpotCategory.values.length;

  MapLayerSettings copyWith({
    BaseMapType? baseMap,
    bool? showSeamarks,
    bool? onlyMySpots,
    String? fishFilter,
    RingPreset? ringPreset,
    DepthFilter? depthFilter,
    Set<SpotCategory>? visibleCategories,
    String? activeMbtilesPath,
    bool clearActiveMbtiles = false,
    String? overlayMbtilesPath,
    bool clearOverlayMbtiles = false,
    String? overlayTileUrl,
    bool clearOverlayTileUrl = false,
    double? overlayOpacity,
  }) {
    return MapLayerSettings(
      baseMap: baseMap ?? this.baseMap,
      showSeamarks: showSeamarks ?? this.showSeamarks,
      onlyMySpots: onlyMySpots ?? this.onlyMySpots,
      fishFilter: fishFilter ?? this.fishFilter,
      ringPreset: ringPreset ?? this.ringPreset,
      depthFilter: depthFilter ?? this.depthFilter,
      visibleCategories: visibleCategories != null ? Set<SpotCategory>.unmodifiable(visibleCategories) : this.visibleCategories,
      activeMbtilesPath: clearActiveMbtiles ? null : (activeMbtilesPath ?? this.activeMbtilesPath),
      overlayMbtilesPath: clearOverlayMbtiles ? null : (overlayMbtilesPath ?? this.overlayMbtilesPath),
      overlayTileUrl: clearOverlayTileUrl ? null : (overlayTileUrl ?? this.overlayTileUrl),
      overlayOpacity: (overlayOpacity ?? this.overlayOpacity).clamp(0.1, 1.0).toDouble(),
    );
  }
}

class TrackService {
  static const String _tracksKey = 'saved_boat_tracks_v1';
  static const String _settingsKey = 'map_layer_settings_v3';
  static const String _overlaySourcesKey = 'custom_overlay_sources_v1';

  Future<List<BoatTrack>> loadTracks() async {
    // Сначала загружаем локальные данные
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tracksKey);
    List<BoatTrack> localTracks = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        localTracks = list.map((e) => BoatTrack.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      } catch (_) {}
    }
    
    // Если пользователь не авторизован, возвращаем локальные
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      return localTracks;
    }
    
    // Пытаемся загрузить из облака
    try {
      final response = await Supabase.instance.client
          .from('user_tracks')
          .select()
          .eq('user_id', user.id)
          .order('started_at', ascending: false);
      
      final list = response as List<dynamic>;
      if (list.isEmpty) {
        // Если в облаке пусто, возвращаем локальные
        return localTracks;
      }
      
      final cloudTracks = list.map((e) {
        final map = Map<String, dynamic>.from(e);
        final pointsList = (map['points'] as List<dynamic>).map((p) {
          final pointMap = Map<String, dynamic>.from(p);
          return LatLng(
            (pointMap['lat'] as num).toDouble(),
            (pointMap['lon'] as num).toDouble(),
          );
        }).toList();
        
        return BoatTrack(
          id: map['id'],
          name: map['name'],
          startedAt: DateTime.parse(map['started_at']),
          endedAt: DateTime.parse(map['ended_at']),
          distanceMeters: (map['distance_meters'] ?? 0).toDouble(),
          maxSpeedKmh: (map['max_speed_kmh'] ?? 0).toDouble(),
          points: pointsList,
        );
      }).toList();
      
      // Сохраняем облачные данные в локальный кеш
      await _persistTracks(cloudTracks);
      return cloudTracks;
    } catch (_) {
      // Если ошибка сети, возвращаем локальные
      return localTracks;
    }
  }

  Future<void> saveTrack(BoatTrack track) async {
    // Сначала сохраняем локально
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tracksKey);
    List<BoatTrack> current = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        current = list.map((e) => BoatTrack.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      } catch (_) {}
    }
    current.insert(0, track);
    await _persistTracks(current);

    // Пытаемся синхронизировать с облаком
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      try {
        final pointsJson = track.points.map((p) => {'lat': p.latitude, 'lon': p.longitude}).toList();
        await Supabase.instance.client.from('user_tracks').upsert({
          'id': track.id,
          'user_id': user.id,
          'name': track.name,
          'started_at': track.startedAt.toIso8601String(),
          'ended_at': track.endedAt.toIso8601String(),
          'distance_meters': track.distanceMeters,
          'max_speed_kmh': track.maxSpeedKmh,
          'points': pointsJson,
        });
      } catch (_) {
        // Если облако недоступно, данные уже сохранены локально
      }
    }
  }

  Future<int> saveTracksBatch(List<BoatTrack> incoming) async {
    if (incoming.isEmpty) return 0;
    final current = await loadTracks();
    var added = 0;

    for (final track in incoming.reversed) {
      final duplicate = current.any((existing) {
        if (existing.id == track.id) return true;
        final sameName = existing.name.trim().toLowerCase() == track.name.trim().toLowerCase();
        final sameCount = existing.points.length == track.points.length;
        final closeStart = existing.startedAt.difference(track.startedAt).inSeconds.abs() <= 5;
        return sameName && sameCount && closeStart;
      });
      if (!duplicate) {
        current.insert(0, track);
        added++;
      }
    }

    if (added > 0) {
      await _persistTracks(current);
    }
    return added;
  }

  Future<void> deleteTrack(String id) async {
    // Удаляем локально
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tracksKey);
    List<BoatTrack> current = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        current = list.map((e) => BoatTrack.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      } catch (_) {}
    }
    current.removeWhere((t) => t.id == id);
    await _persistTracks(current);

    // Пытаемся удалить из облака
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      try {
        await Supabase.instance.client.from('user_tracks').delete().eq('id', id).eq('user_id', user.id);
      } catch (_) {}
    }
  }

  Future<void> _persistTracks(List<BoatTrack> tracks) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tracksKey, jsonEncode(tracks.map((t) => t.toJson()).toList()));
  }

  Future<MapLayerSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_settingsKey);
    if (raw == null || raw.isEmpty) return const MapLayerSettings();
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final baseIdx = (map['base_map'] as num?)?.toInt() ?? 0;
    final ringIdx = (map['ring_preset'] as num?)?.toInt() ?? 2;
    final depthIdx = (map['depth_filter'] as num?)?.toInt() ?? 0;
    final rawOpacity = (map['overlay_opacity'] as num?)?.toDouble() ?? 0.70;
    final rawOverlayUrl = map['overlay_tile_url']?.toString().trim();

    final rawCats = map['visible_categories'];
    var visibleCategories = MapLayerSettings.allCategories;
    if (rawCats is List) {
      visibleCategories = Set<SpotCategory>.unmodifiable(rawCats.map((e) => SpotCategory.fromId(e?.toString())).toSet());
    }

    return MapLayerSettings(
      baseMap: BaseMapType.values[baseIdx.clamp(0, BaseMapType.values.length - 1)],
      showSeamarks: map['show_seamarks'] == true,
      onlyMySpots: map['only_my_spots'] == true,
      fishFilter: (map['fish_filter'] ?? '').toString(),
      ringPreset: RingPreset.values[ringIdx.clamp(0, RingPreset.values.length - 1)],
      depthFilter: DepthFilter.values[depthIdx.clamp(0, DepthFilter.values.length - 1)],
      visibleCategories: visibleCategories,
      activeMbtilesPath: map['active_mbtiles_path']?.toString(),
      overlayMbtilesPath: map['overlay_mbtiles_path']?.toString(),
      overlayTileUrl: (rawOverlayUrl == null || rawOverlayUrl.isEmpty) ? null : rawOverlayUrl,
      overlayOpacity: rawOpacity.clamp(0.1, 1.0).toDouble(),
    );
  }

  Future<void> saveSettings(MapLayerSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_settingsKey, jsonEncode({
      'base_map': settings.baseMap.index,
      'show_seamarks': settings.showSeamarks,
      'only_my_spots': settings.onlyMySpots,
      'fish_filter': settings.fishFilter,
      'ring_preset': settings.ringPreset.index,
      'depth_filter': settings.depthFilter.index,
      'visible_categories': settings.visibleCategories.map((c) => c.id).toList(),
      'active_mbtiles_path': settings.activeMbtilesPath,
      'overlay_mbtiles_path': settings.overlayMbtilesPath,
      'overlay_tile_url': settings.overlayTileUrl,
      'overlay_opacity': settings.overlayOpacity,
    }));
  }

  Future<List<SavedOverlaySource>> loadCustomOverlaySources() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_overlaySourcesKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => SavedOverlaySource.fromJson(Map<String, dynamic>.from(e as Map))).where((s) => s.urlTemplate.trim().isNotEmpty).toList();
  }

  Future<void> saveCustomOverlaySource(SavedOverlaySource source) async {
    final list = await loadCustomOverlaySources();
    list.removeWhere((s) => s.id == source.id || s.urlTemplate == source.urlTemplate);
    list.insert(0, source);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_overlaySourcesKey, jsonEncode(list.map((s) => s.toJson()).toList()));
  }

  Future<void> deleteCustomOverlaySource(String id) async {
    final list = await loadCustomOverlaySources();
    list.removeWhere((s) => s.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_overlaySourcesKey, jsonEncode(list.map((s) => s.toJson()).toList()));
  }
}
