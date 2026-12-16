import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import '../models/boat_track.dart';
import '../models/fishing_spot.dart';
import '../services/api_service.dart';
import '../services/geocoding_service.dart';
import '../services/gpx_service.dart';
import '../services/location_service.dart';
import '../services/offline_map_service.dart';
import '../services/track_service.dart';
import '../services/waterway_service.dart';
import '../services/weather_service.dart';
import '../widgets/map_sheets.dart';
import '../widgets/weather_sheet.dart';
import 'auth_page.dart';
import 'chat_page.dart';
import 'diary_page.dart';
import 'features_tour_page.dart';
import 'report_page.dart';

class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  static const String _standardFallbackUrl =
      'https://tile.openstreetmap.de/{z}/{x}/{y}.png';
  static const String _satelliteFallbackUrl =
      'https://services.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  static const String _hybridTransportFallbackUrl =
      'https://services.arcgisonline.com/ArcGIS/rest/services/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}';
  static const String _hybridLabelsFallbackUrl =
      'https://services.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}';

  final MapController _mapController = MapController();
  final ApiService _apiService = ApiService();
  final LocationService _locationService = LocationService();
  final TrackService _trackService = TrackService();
  final GpxService _gpxService = GpxService();
  final OfflineMapService _offlineService = OfflineMapService();
  final WeatherService _weatherService = WeatherService();
  final WaterwayService _waterwayService = WaterwayService();
  final GeocodingService _geocodingService = GeocodingService();
  final Distance _distanceCalc = const Distance();

  TileProvider? _activeMbtilesProvider;
  String? _activeMbtilesPathLoaded;
  TileProvider? _overlayMbtilesProvider;
  String? _overlayMbtilesPathLoaded;
  int _cacheEpoch = 0;

  LatLng _currentCenter = const LatLng(53.2001, 50.1500);
  double _currentZoom = 13.0;
  LatLng? _myPosition;
  double? _myHeadingDeg;
  double _speedKmh = 0.0;
  double _mapRotationDeg = 0.0;
  bool _isMapReady = false;

  List<FishingSpot> _spots = [];
  MapLayerSettings _settings = const MapLayerSettings();
  bool _showOverlayOpacityBar = false;

  WaterwayOverlayData _waterwayData = WaterwayOverlayData.empty;
  bool _isLoadingWaterways = false;
  String? _waterwayStatus;
  Timer? _localWaterwayCacheDebounce;
  int _waterwayRequestSeq = 0;

  final List<LatLng> _trackPoints = [];
  StreamSubscription<Position>? _trackSub;
  bool _isTracking = false;
  DateTime? _trackStartTime;
  double _trackDistanceMeters = 0.0;
  double _trackMaxSpeedKmh = 0.0;

  BoatTrack? _loadedTrack;

  LatLng? _navTargetPoint;
  String? _navTargetLabel;

  bool _isRulerMode = false;
  final List<LatLng> _rulerPoints = [];

  bool _isLoading = true;
  int _pendingSyncCount = 0;
  String? _syncStatusNote;

  Timer? _boundsDebounceTimer;

  @override
  void initState() {
    super.initState();
    ApiService.backendReadyNotifier.addListener(_onBackendReady);
    ApiService.pendingCountNotifier.addListener(_onStatusChanged);
    ApiService.lastErrorNotifier.addListener(_onStatusChanged);
    _initData();
  }

  void _syncMbtilesProviders(MapLayerSettings next) {
    if (next.activeMbtilesPath != _activeMbtilesPathLoaded) {
      _activeMbtilesProvider?.dispose();
      _activeMbtilesProvider = null;
      _activeMbtilesPathLoaded = null;

      final p = next.activeMbtilesPath;
      if (p != null && File(p).existsSync()) {
        try {
          _activeMbtilesProvider = _offlineService.createMbtilesTileProvider(p);
          _activeMbtilesPathLoaded = p;
        } catch (_) {
          _activeMbtilesProvider = null;
          _activeMbtilesPathLoaded = null;
        }
      }
    }

    if (next.overlayMbtilesPath != _overlayMbtilesPathLoaded) {
      _overlayMbtilesProvider?.dispose();
      _overlayMbtilesProvider = null;
      _overlayMbtilesPathLoaded = null;

      final p = next.overlayMbtilesPath;
      if (p != null && File(p).existsSync()) {
        try {
          _overlayMbtilesProvider =
              _offlineService.createMbtilesTileProvider(p);
          _overlayMbtilesPathLoaded = p;
        } catch (_) {
          _overlayMbtilesProvider = null;
          _overlayMbtilesPathLoaded = null;
        }
      }
    }
  }

  void _onBackendReady() {
    if (ApiService.backendReadyNotifier.value && mounted) {
      _loadSpotsByBounds();
    }
  }

  void _onStatusChanged() {
    if (!mounted) return;
    setState(() {
      _pendingSyncCount = ApiService.pendingCountNotifier.value;
      _syncStatusNote = ApiService.lastErrorNotifier.value;
    });
  }

  @override
  void dispose() {
    ApiService.backendReadyNotifier.removeListener(_onBackendReady);
    ApiService.pendingCountNotifier.removeListener(_onStatusChanged);
    ApiService.lastErrorNotifier.removeListener(_onStatusChanged);
    _localWaterwayCacheDebounce?.cancel();
    _boundsDebounceTimer?.cancel();
    _trackSub?.cancel();
    _activeMbtilesProvider?.dispose();
    _overlayMbtilesProvider?.dispose();
    _geocodingService.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _safeMove(LatLng center, double zoom) {
    if (!_isMapReady) return;
    try {
      _mapController.move(center, zoom);
      _currentZoom = zoom;
    } catch (_) {}
  }

  Future<void> _initData() async {
    try {
      await _offlineService.initRegionTileIndex();
      final savedSettings = await _trackService.loadSettings();
      _syncMbtilesProviders(savedSettings);
      if (mounted) {
        setState(() {
          _settings = savedSettings;
          _cacheEpoch++;
        });
      }

      final pos = await _locationService.getCurrentPosition();
      if (pos != null && mounted) {
        _myPosition = LatLng(pos.latitude, pos.longitude);
        _currentCenter = _myPosition!;
        if (pos.heading >= 0) {
          _myHeadingDeg = pos.heading;
        }
        _safeMove(_currentCenter, 14);
      }
    } catch (_) {}
    if (_settings.showSeamarks && _isMapReady) {
      _syncCachedWaterwaysForViewport();
    }
    await _loadSpotsByBounds();
  }

  Future<void> _loadSpotsByBounds() async {
    if (!mounted || !_isMapReady) return;
    setState(() => _isLoading = true);
    try {
      final bounds = _mapController.camera.visibleBounds;
      final paddedBounds = LatLngBounds(
        LatLng(bounds.south - 0.02, bounds.west - 0.02),
        LatLng(bounds.north + 0.02, bounds.east + 0.02),
      );
      final spots = await _apiService.getSpotsInBounds(
        minLat: paddedBounds.south,
        maxLat: paddedBounds.north,
        minLon: paddedBounds.west,
        maxLon: paddedBounds.east,
      );
      if (!mounted) return;
      setState(() {
        _spots = spots;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  void _updateSettings(MapLayerSettings next) {
    final seamarksToggled = next.showSeamarks != _settings.showSeamarks;
    _syncMbtilesProviders(next);
    setState(() {
      _settings = next;
      if (!next.hasAnyOverlay) {
        _showOverlayOpacityBar = false;
      }
    });
    _trackService.saveSettings(next);

    if (seamarksToggled) {
      if (next.showSeamarks) {
        _syncCachedWaterwaysForViewport();
      } else {
        _localWaterwayCacheDebounce?.cancel();
        _waterwayRequestSeq++;
        setState(() {
          _waterwayData = WaterwayOverlayData.empty;
          _isLoadingWaterways = false;
          _waterwayStatus = null;
        });
      }
    }
  }

  void _selectAndFitTrack(BoatTrack? track) {
  setState(() {
    _loadedTrack = track;
    _trackPoints.clear(); // Очищаем точки записанного трека
  });
  if (track != null && track.points.length >= 2 && _isMapReady) {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(track.points),
          padding: const EdgeInsets.all(48),
        ),
      );
    }
  }

  void _openGpxExchangeSheet() {
    showGpxExchangeSheet(
      context: context,
      gpxService: _gpxService,
      trackService: _trackService,
      apiService: _apiService,
      currentSpots: _spots,
      onSelectTrack: _selectAndFitTrack,
      onSpotsChanged: _loadSpotsByBounds,
    );
  }

  void _openFeaturesTour() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const FeaturesTourPage(isStartupFlow: false),
      ),
    );
  }

  void _openSearchSheet() {
    showModalBottomSheet<GeocodingResult>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _SearchSheet(
        geocodingService: _geocodingService,
        currentCenter: _currentCenter,
      ),
    ).then((result) {
      if (result != null && mounted) {
        _safeMove(LatLng(result.latitude, result.longitude), 13.0);
        // Загружаем точки в новой области после перемещения
        Future.delayed(const Duration(milliseconds: 400), () {
          if (mounted) _loadSpotsByBounds();
        });
      }
    });
  }

  String _shortWaterwayError(Object error) {
    if (error is WaterwayLoadException) {
      return 'знаки включены • шлюзы/слипы недоступны (${error.summary})';
    }
    if (error is HttpException) {
      return 'знаки включены • ошибка сервера (${error.message})';
    }
    if (error is SocketException) {
      return 'знаки включены • нет сети для загрузки шлюзов';
    }
    if (error is TimeoutException) {
      return 'знаки включены • таймаут сервера';
    }
    if (error is FormatException) {
      return 'знаки включены • некорректный ответ сервера';
    }
    return 'знаки включены • шлюзы/слипы временно недоступны';
  }

  Future<void> _syncCachedWaterwaysForViewport() async {
    if (!_settings.showSeamarks || !_isMapReady) return;
    if (_currentZoom < 9.0) {
      if (!mounted) return;
      setState(() {
        _waterwayData = WaterwayOverlayData.empty;
        _waterwayStatus = 'Водные знаки: приблизьте карту (зум ≥ 9)';
      });
      return;
    }

    final bounds = _mapController.camera.visibleBounds;
    final cached = await _waterwayService.loadCachedForBounds(bounds);
    if (!mounted || !_settings.showSeamarks) return;

    if (cached != null) {
      setState(() {
        _waterwayData = cached;
        _waterwayStatus = (cached.fairwayLines.isEmpty && cached.marks.isEmpty)
            ? 'Шлюзы/слипы (кеш): в этом квадрате нет меток'
            : 'Шлюзы/слипы (кеш): линий ${cached.fairwayLines.length}, '
                'меток ${cached.marks.length}';
      });
    } else if (!_isLoadingWaterways) {
      setState(() {
        _waterwayStatus =
            'Водные знаки включены • нажмите «Шлюзы / слипы здесь» при необходимости';
      });
    }
  }

  Future<void> _loadWaterwaysHere() async {
    if (!_settings.showSeamarks || !_isMapReady) return;
    if (_currentZoom < 9.0) {
      if (!mounted) return;
      setState(() {
        _waterwayData = WaterwayOverlayData.empty;
        _isLoadingWaterways = false;
        _waterwayStatus = 'Приблизьте карту (зум ≥ 9) для загрузки шлюзов и слипов';
      });
      return;
    }

    final bounds = _mapController.camera.visibleBounds;
    final reqId = ++_waterwayRequestSeq;
    if (mounted) {
      setState(() {
        _isLoadingWaterways = true;
        _waterwayStatus = 'Загрузка шлюзов и слипов в этом районе...';
      });
    }

    try {
      final data = await _waterwayService.fetchForBounds(
        bounds,
        forceRefresh: true,
        isStale: () => reqId != _waterwayRequestSeq || !_settings.showSeamarks,
      );
      if (!mounted ||
          reqId != _waterwayRequestSeq ||
          !_settings.showSeamarks) {
        return;
      }
      setState(() {
        _waterwayData = data;
        _isLoadingWaterways = false;
        if (data.fairwayLines.isEmpty && data.marks.isEmpty) {
          _waterwayStatus =
              'Шлюзы/слипы: в этом квадрате нет отмеченных объектов';
        } else {
          final cacheSuffix = data.fromCache ? ' (кеш)' : '';
          _waterwayStatus =
              'Шлюзы/слипы: линий ${data.fairwayLines.length}, '
              'меток ${data.marks.length}$cacheSuffix';
        }
      });
    } catch (e) {
      if (!mounted || reqId != _waterwayRequestSeq) return;
      setState(() {
        _isLoadingWaterways = false;
        _waterwayStatus = 'Фарватер: ${_shortWaterwayError(e)}';
      });
    }
  }

  void _cycleBaseMap() {
    if (_activeMbtilesProvider != null) {
      _updateSettings(_settings.copyWith(clearActiveMbtiles: true));
      return;
    }
    final nextMode = switch (_settings.baseMap) {
      BaseMapType.standard => BaseMapType.satellite,
      BaseMapType.satellite => BaseMapType.hybrid,
      BaseMapType.hybrid => BaseMapType.standard,
    };
    _updateSettings(_settings.copyWith(baseMap: nextMode));
  }

  void _toggleSeamarks() {
    _updateSettings(_settings.copyWith(showSeamarks: !_settings.showSeamarks));
  }

  String _baseMapLabel() {
    if (_activeMbtilesProvider != null) return 'Офлайн';
    return switch (_settings.baseMap) {
      BaseMapType.standard => 'Карта',
      BaseMapType.satellite => 'Спутник',
      BaseMapType.hybrid => 'Гибрид',
    };
  }

  void _showWaterwayMarkDetails(WaterwayMark mark) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_waterwayMarkIcon(mark.kind), size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      mark.title,
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                ],
              ),
              if (mark.detail.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(mark.detail),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.navigation),
                  label: const Text('Проложить курс сюда'),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _setNavTarget(mark.point, mark.title);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _waterwayMarkIcon(WaterwayMarkKind kind) {
    return switch (kind) {
      WaterwayMarkKind.buoy => Icons.change_history,
      WaterwayMarkKind.beacon => Icons.light_mode,
      WaterwayMarkKind.lock => Icons.water_damage,
      WaterwayMarkKind.dam => Icons.warning_amber_rounded,
      WaterwayMarkKind.slipway => Icons.directions_boat,
      WaterwayMarkKind.other => Icons.anchor,
    };
  }

  Color _waterwayMarkColor(WaterwayMark mark) {
    final d = mark.detail.toLowerCase();
    if (mark.kind == WaterwayMarkKind.buoy) {
      if (d.contains('red') || d.contains('красн')) return Colors.red.shade700;
      if (d.contains('green') || d.contains('зелен')) {
        return Colors.green.shade700;
      }
      return Colors.amber.shade800;
    }
    return switch (mark.kind) {
      WaterwayMarkKind.beacon => Colors.amber.shade800,
      WaterwayMarkKind.lock => Colors.indigo.shade700,
      WaterwayMarkKind.dam => Colors.deepOrange.shade700,
      WaterwayMarkKind.slipway => Colors.teal.shade700,
      _ => Colors.blueGrey.shade700,
    };
  }

  IconData _spotCategoryIcon(SpotCategory cat) {
    return switch (cat) {
      SpotCategory.fishingSpot => Icons.phishing,
      SpotCategory.slipway => Icons.directions_boat,
      SpotCategory.hazard => Icons.warning_amber_rounded,
      SpotCategory.forbidden => Icons.do_not_disturb_on,
    };
  }

  Color _spotCategoryColor(SpotCategory cat) {
    return switch (cat) {
      SpotCategory.fishingSpot => const Color(0xFF006D77),
      SpotCategory.slipway => Colors.teal.shade700,
      SpotCategory.hazard => Colors.deepOrange.shade700,
      SpotCategory.forbidden => Colors.red.shade700,
    };
  }

  void _openWeatherSheet(LatLng point, {String? title}) {
    showWeatherAndBiteSheet(
      context: context,
      weatherService: _weatherService,
      point: point,
      locationTitle: title,
    );
  }

  Future<void> _openDiary() async {
    final selectedTrack = await Navigator.of(context).push<BoatTrack>(
      MaterialPageRoute(
        builder: (_) => DiaryPage(
          initialCenter: _myPosition ?? _currentCenter,
        ),
      ),
    );
    if (selectedTrack != null && mounted) {
      _selectAndFitTrack(selectedTrack);
    }
  }

  void _showGpsErrorSnack(LocationPermission perm) {
    if (!mounted) return;
    final forever = perm == LocationPermission.deniedForever;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          forever
              ? 'Доступ к геолокации запрещён в настройках телефона'
              : 'Включите GPS и разрешите доступ к геолокации',
        ),
        action: forever
            ? SnackBarAction(
                label: 'Настройки',
                onPressed: _locationService.openAppSettings,
              )
            : SnackBarAction(
                label: 'GPS',
                onPressed: _locationService.openLocationSettings,
              ),
      ),
    );
  }

  Future<void> _goToMyLocation() async {
    final perm = await _locationService.checkAndRequestPermission();
    if (perm != LocationPermission.whileInUse &&
        perm != LocationPermission.always) {
      _showGpsErrorSnack(perm);
      return;
    }

    final pos = await _locationService.getCurrentPosition();
    if (pos == null) {
      _showGpsErrorSnack(perm);
      return;
    }
    final point = LatLng(pos.latitude, pos.longitude);
    setState(() {
      _myPosition = point;
      _currentCenter = point;
      if (pos.heading >= 0) _myHeadingDeg = pos.heading;
    });
    _safeMove(point, 15);
  }

  Future<void> _toggleTrackRecording() async {
    if (_isTracking) {
      await _trackSub?.cancel();
      _trackSub = null;
      final pointsCopy = List<LatLng>.from(_trackPoints);
      final started = _trackStartTime ?? DateTime.now();
      final ended = DateTime.now();
      final dist = _trackDistanceMeters;
      final maxSpd = _trackMaxSpeedKmh;

      setState(() {
        _isTracking = false;
        _speedKmh = 0.0;
      });

      if (pointsCopy.length >= 2 && mounted) {
  await _promptSaveTrack(
    points: pointsCopy,
    startedAt: started,
    endedAt: ended,
    distanceMeters: dist,
    maxSpeedKmh: maxSpd,
  );
}
// Очищаем точки записанного трека после завершения
setState(() => _trackPoints.clear());
return;
    }

    final perm = await _locationService.checkAndRequestPermission();
    if (perm != LocationPermission.whileInUse &&
        perm != LocationPermission.always) {
      _showGpsErrorSnack(perm);
      return;
    }

    setState(() {
      _isTracking = true;
      _trackPoints.clear();
      _trackStartTime = DateTime.now();
      _trackDistanceMeters = 0.0;
      _trackMaxSpeedKmh = 0.0;
      if (_myPosition != null) _trackPoints.add(_myPosition!);
    });

    _trackSub = _locationService.getPositionStream().listen((pos) {
      final point = LatLng(pos.latitude, pos.longitude);
      if (!mounted) return;

      final speed = (pos.speed >= 0 ? pos.speed : 0) * 3.6;
      var addedDist = 0.0;
      if (_trackPoints.isNotEmpty) {
        addedDist = _distanceCalc.as(
          LengthUnit.Meter,
          _trackPoints.last,
          point,
        );
      }

      setState(() {
        _myPosition = point;
        _speedKmh = speed;
        if (pos.heading >= 0 && pos.speed > 0.4) {
          _myHeadingDeg = pos.heading;
        }
        if (addedDist >= 2.0 || _trackPoints.isEmpty) {
          _trackDistanceMeters += addedDist;
          _trackPoints.add(point);
        }
        if (speed > _trackMaxSpeedKmh) {
          _trackMaxSpeedKmh = speed;
        }
      });
    });
  }

  Future<void> _promptSaveTrack({
    required List<LatLng> points,
    required DateTime startedAt,
    required DateTime endedAt,
    required double distanceMeters,
    required double maxSpeedKmh,
  }) async {
    final defaultName = 'Выезд ${DateFormat('dd.MM HH:mm').format(startedAt)}';
    final controller = TextEditingController(text: defaultName);

    final shouldSave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Сохранить трек?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Дистанция: ${formatDistance(distanceMeters)} • '
              'Время: ${formatDuration(endedAt.difference(startedAt))}',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: 'Название трека',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Не сохранять'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (shouldSave != true) {
      controller.dispose();
      return;
    }

    final track = BoatTrack(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: controller.text.trim().isEmpty ? defaultName : controller.text.trim(),
      startedAt: startedAt,
      endedAt: endedAt,
      distanceMeters: distanceMeters,
      maxSpeedKmh: maxSpeedKmh,
      points: points,
    );
    controller.dispose();

    await _trackService.saveTrack(track);
    if (!mounted) return;
    setState(() => _loadedTrack = track);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Трек «${track.name}» сохранён')),
    );
  }

  void _setNavTarget(LatLng point, String label) {
    setState(() {
      _navTargetPoint = point;
      _navTargetLabel = label;
    });
  }

  void _clearNavTarget() {
    setState(() {
      _navTargetPoint = null;
      _navTargetLabel = null;
    });
  }

  void _showMapLongPressMenu(LatLng point) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_location_alt),
              title: const Text('Добавить точку клёва здесь'),
              subtitle: Text(
                '${point.latitude.toStringAsFixed(5)}, '
                '${point.longitude.toStringAsFixed(5)}',
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _openCreateSpot(point);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.directions_boat,
                color: Colors.teal.shade700,
              ),
              title: const Text('Отметить слип / мель / запретную зону'),
              subtitle: const Text(
                'Спуск лодки, опасное мелководье, топляк или участок запрета',
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _openCreateSpot(point, initialCategory: SpotCategory.slipway);
              },
            ),
            ListTile(
              leading: const Icon(Icons.navigation),
              title: const Text('Проложить курс сюда'),
              subtitle: const Text('Показать расстояние, азимут и линию курса'),
              onTap: () {
                Navigator.of(ctx).pop();
                _setNavTarget(point, 'Точка на карте');
              },
            ),
            ListTile(
              leading: const Icon(Icons.wb_sunny_outlined),
              title: const Text('Погода, клёв и запреты здесь'),
              subtitle: const Text('Ветер, давление, индекс клёва для этой точки'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openWeatherSheet(point, title: 'Прогноз в точке карты');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCreateSpot(
    LatLng point, {
    SpotCategory? initialCategory,
  }) async {
    final result = await Navigator.of(context).push<ReportResult>(
      MaterialPageRoute(
        builder: (_) => ReportPage(
          initialPoint: point,
          initialCategory: initialCategory,
        ),
      ),
    );
    if (result == null) return;

    final saved = await _apiService.createSpot(
      result.spot,
      photoBytes: result.photoBytes,
      photoExt: result.photoExt,
    );
    if (!mounted) return;
    setState(() {
      _spots.removeWhere((s) => s.id.startsWith('demo-'));
      _spots.insert(0, saved);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved.isSynced
              ? 'Отметка сохранена и отправлена в облако'
              : (ApiService.lastErrorNotifier.value ??
                  'Отметка сохранена на телефон'),
        ),
      ),
    );
  }

  Future<void> _openEditSpot(FishingSpot spot) async {
    final result = await Navigator.of(context).push<ReportResult>(
      MaterialPageRoute(
        builder: (_) => ReportPage(
          initialPoint: LatLng(spot.latitude, spot.longitude),
          existingSpot: spot,
        ),
      ),
    );
    if (result == null) return;

    final updated = await _apiService.updateSpot(
      result.spot,
      newPhotoBytes: result.photoBytes,
      photoExt: result.photoExt,
    );
    if (!mounted) return;
    setState(() {
      final idx = _spots.indexWhere((s) => s.id == updated.id);
      if (idx != -1) _spots[idx] = updated;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Отметка обновлена')),
    );
  }

  Future<void> _confirmDeleteSpot(FishingSpot spot) async {
    final desc = spot.depthMeters > 0
        ? '${spot.fishSpecies} • ${spot.depthMeters} м'
        : '${spot.category.label} • ${spot.fishSpecies}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить отметку?'),
        content: Text(desc),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _apiService.deleteSpot(spot);
    if (!mounted) return;
    setState(() => _spots.removeWhere((s) => s.id == spot.id));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Отметка удалена')),
    );
  }

  void _openFullPhoto({String? url, String? localPath}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
          ),
          body: Center(
            child: InteractiveViewer(
              child: localPath != null && File(localPath).existsSync()
                  ? Image.file(File(localPath))
                  : Image.network(
                      url!,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white54,
                        size: 48,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  void _showSpotDetails(FishingSpot spot) {
    final myId = _apiService.currentUserId;
    final isMine = spot.isOwnedBy(myId);
    final spotPoint = spot.displayPointFor(myId);
    final fromPoint = _myPosition ?? _currentCenter;
    final distMeters = _distanceCalc.as(LengthUnit.Meter, fromPoint, spotPoint);
    final dateStr = DateFormat('dd.MM.yyyy HH:mm').format(spot.createdAt);

    final hasLocalPhoto =
        spot.localPhotoPath != null && File(spot.localPhotoPath!).existsSync();
    final hasRemotePhoto = spot.photoUrl != null && spot.photoUrl!.isNotEmpty;
    final isInfra = spot.category.isInfrastructure;
    final catColor = _spotCategoryColor(spot.category);

    final typePrefix = switch (spot.category) {
      SpotCategory.fishingSpot => 'Рельеф дна',
      SpotCategory.slipway => 'Покрытие и подъезд',
      SpotCategory.hazard => 'Препятствие',
      SpotCategory.forbidden => 'Тип ограничения',
    };

    final titleText = isInfra
        ? (spot.depthMeters > 0
            ? '${spot.fishSpecies} • ${spot.depthMeters} м'
            : spot.fishSpecies)
        : '${spot.fishSpecies} • глубина ${spot.depthMeters} м';

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isInfra)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: catColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      spot.category.label,
                      style: TextStyle(
                        color: catColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
                  Icon(
                    _spotCategoryIcon(spot.category),
                    size: 28,
                    color: catColor,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      titleText,
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (hasLocalPhoto || hasRemotePhoto) ...[
                GestureDetector(
                  onTap: () => _openFullPhoto(
                    url: hasRemotePhoto ? spot.photoUrl : null,
                    localPath: hasLocalPhoto ? spot.localPhotoPath : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      height: 170,
                      width: double.infinity,
                      child: hasLocalPhoto
                          ? Image.file(
                              File(spot.localPhotoPath!),
                              fit: BoxFit.cover,
                            )
                          : Image.network(
                              spot.photoUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: Colors.black12,
                                alignment: Alignment.center,
                                child: const Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.broken_image_outlined),
                                    SizedBox(height: 4),
                                    Text('Фото недоступно офлайн'),
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Text('$typePrefix: ${spot.bottomType}'),
              if (!isInfra && spot.fishWeightKg != null)
                Text('Вес улова: ${spot.fishWeightKg} кг'),
              Text('Расстояние: ${formatDistance(distMeters)}'),
              if (spot.authorName != null && spot.authorName!.isNotEmpty)
                Text('${isInfra ? 'Отметил' : 'Рыбак'}: ${spot.authorName}'),
              Text('Дата: $dateStr'),
              if (!spot.isSynced)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Chip(
                    avatar: Icon(Icons.cloud_off, size: 18),
                    label: Text('Ждёт отправки в облако'),
                  ),
                ),
              if (spot.isPrivateCircle)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Chip(
                    avatar: Icon(
                      spot.isTrustedFriend ? Icons.verified_user : Icons.shield,
                      size: 18,
                    ),
                    label: Text(
                      isMine
                          ? 'Круг доверия: вы видите точную точку'
                          : spot.isTrustedFriend
                              ? 'Круг доверия: друг открыл вам точную точку'
                              : 'Круг доверия: зона 250 м (точная точка скрыта)',
                    ),
                  ),
                ),
              if (spot.comment.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(spot.comment),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.navigation),
                  label: const Text('Курс на эту точку'),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _setNavTarget(
                      spotPoint,
                      isInfra
                          ? spot.fishSpecies
                          : '${spot.fishSpecies} (${spot.depthMeters} м)',
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.wb_sunny_outlined),
                  label: const Text('Погода и индекс клёва в точке'),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _openWeatherSheet(
                      spotPoint,
                      title: isInfra
                          ? spot.fishSpecies
                          : '${spot.fishSpecies} • ${spot.depthMeters} м',
                    );
                  },
                ),
              ),
              if (isMine) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Изменить'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _openEditSpot(spot);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Удалить'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _confirmDeleteSpot(spot);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Color _depthColor(double depth) {
    if (depth < 3) return Colors.green.shade600;
    if (depth < 7) return Colors.blue.shade700;
    if (depth < 12) return Colors.indigo.shade800;
    return Colors.purple.shade800;
  }

  Marker _buildIndividualMarker(FishingSpot spot, String? myId) {
    final pt = spot.displayPointFor(myId);
    return Marker(
      point: pt,
      width: spot.category.isInfrastructure ? 82 : 58,
      height: 46,
      child: GestureDetector(
        onTap: () => _showSpotDetails(spot),
        child: _buildSpotMarker(spot),
      ),
    );
  }

  List<Marker> _buildClusteredMarkers(List<FishingSpot> spots, double zoom, String? myId) {
    if (zoom >= 14.5) {
      return spots.map((spot) => _buildIndividualMarker(spot, myId)).toList();
    }

    final double precision = zoom < 12.0 ? 20.0 : (zoom < 13.5 ? 50.0 : 100.0);
    final Map<String, List<FishingSpot>> clusters = {};

    for (final spot in spots) {
      final latKey = (spot.latitude * precision).round();
      final lonKey = (spot.longitude * precision).round();
      final key = '$latKey,$lonKey';
      clusters.putIfAbsent(key, () => []).add(spot);
    }

    final markers = <Marker>[];
    clusters.forEach((key, group) {
      if (group.length == 1) {
        markers.add(_buildIndividualMarker(group.first, myId));
      } else {
        final centerLat = group.map((s) => s.latitude).reduce((a, b) => a + b) / group.length;
        final centerLon = group.map((s) => s.longitude).reduce((a, b) => a + b) / group.length;
        markers.add(Marker(
          point: LatLng(centerLat, centerLon),
          width: 44,
          height: 44,
          child: GestureDetector(
            onTap: () {
              _safeMove(LatLng(centerLat, centerLon), zoom + 1.5);
            },
            child: Container(
              decoration: BoxDecoration(
                color: Colors.blueGrey.shade800.withValues(alpha: 0.85),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2)),
                ],
              ),
              child: Center(
                child: Text(
                  '${group.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ),
        ));
      }
    });
    return markers;
  }

  Widget _buildSpotMarker(FishingSpot spot) {
    if (spot.category.isInfrastructure) {
      final color = _spotCategoryColor(spot.category);
      final icon = _spotCategoryIcon(spot.category);
      final label = switch (spot.category) {
        SpotCategory.slipway => 'Слип',
        SpotCategory.hazard =>
          spot.depthMeters > 0 ? 'Мель ${spot.depthMeters.toStringAsFixed(1)}м' : 'Мель',
        SpotCategory.forbidden => 'Запрет',
        SpotCategory.fishingSpot => '',
      };

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(10),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 1),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: color, width: 1.8),
            ),
            child: Icon(icon, color: color, size: 15),
          ),
        ],
      );
    }

    final color = _depthColor(spot.depthMeters);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 2,
          ),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '${spot.depthMeters.toStringAsFixed(1)}м',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Icon(
          spot.isPrivateCircle
              ? (spot.isTrustedFriend ? Icons.verified_user : Icons.shield)
              : Icons.location_on,
          color: spot.isPrivateCircle
              ? (spot.isTrustedFriend ? Colors.teal : Colors.orange)
              : color,
          size: 22,
        ),
      ],
    );
  }

  String _compassDirection(double bearingDeg) {
    const dirs = ['С', 'СВ', 'В', 'ЮВ', 'Ю', 'ЮЗ', 'З', 'СЗ'];
    final idx = (((bearingDeg % 360) + 360) % 360 / 45).round() % 8;
    return dirs[idx];
  }

  double get _rulerTotalMeters {
    if (_rulerPoints.length < 2) return 0.0;
    var sum = 0.0;
    for (var i = 1; i < _rulerPoints.length; i++) {
      sum += _distanceCalc.as(
        LengthUnit.Meter,
        _rulerPoints[i - 1],
        _rulerPoints[i],
      );
    }
    return sum;
  }

  @override
  Widget build(BuildContext context) {
    final myId = _apiService.currentUserId;
    final ringCenter = _myPosition ?? _currentCenter;

    final filteredSpots = _spots.where((s) {
      if (!_settings.visibleCategories.contains(s.category)) return false;
      if (_settings.onlyMySpots && !s.isOwnedBy(myId)) return false;
      if (!s.category.isInfrastructure) {
        if (!_settings.depthFilter.matches(s.depthMeters)) return false;
        if (_settings.fishFilter.isNotEmpty) {
          final q = _settings.fishFilter.toLowerCase();
          if (!s.fishSpecies.toLowerCase().contains(q)) return false;
        }
      }
      return true;
    }).toList();

    final baseUrl = _settings.baseMap == BaseMapType.standard
        ? OfflineMapService.standardUrlTemplate
        : OfflineMapService.satelliteUrlTemplate;
    final baseFallbackUrl = _settings.baseMap == BaseMapType.standard
        ? _standardFallbackUrl
        : _satelliteFallbackUrl;
    final baseLayerId = _settings.baseMap == BaseMapType.standard
        ? OfflineMapService.layerIdStandard
        : OfflineMapService.layerIdSatellite;

    final navOrigin = _myPosition ?? _currentCenter;
    double? navDistanceMeters;
    double? navBearingDeg;
    if (_navTargetPoint != null) {
      navDistanceMeters = _distanceCalc.as(
        LengthUnit.Meter,
        navOrigin,
        _navTargetPoint!,
      );
      final rawBearing = _distanceCalc.bearing(navOrigin, _navTargetPoint!);
      navBearingDeg = ((rawBearing % 360) + 360) % 360;
    }

    final activeMbtilesName = _activeMbtilesPathLoaded?.split('/').last;
    final overlayUrl = _settings.overlayTileUrl?.trim();
    final hasOverlayUrl = overlayUrl != null && overlayUrl.isNotEmpty;
    final hasAnyOverlay = _overlayMbtilesProvider != null || hasOverlayUrl;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Возможности приложения',
          icon: const Icon(Icons.help_outline),
          onPressed: _openFeaturesTour,
        ),
        titleSpacing: 0,
        title: const Text(
          'FishRadar',
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Поиск водоёма или координат',
            icon: const Icon(Icons.search),
            onPressed: _openSearchSheet,
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Чат водоёмов',
            icon: const Icon(Icons.forum_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ChatPage()),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Сохранённые треки и GPX',
            icon: Icon(
              Icons.timeline,
              color: _loadedTrack != null
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
            onPressed: () => showSavedTracksSheet(
              context: context,
              trackService: _trackService,
              gpxService: _gpxService,
              activeLoadedTrack: _loadedTrack,
              onSelectTrack: _selectAndFitTrack,
              onOpenGpxSheet: _openGpxExchangeSheet,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Офлайн-карты',
            icon: Icon(
              _activeMbtilesProvider != null || _overlayMbtilesProvider != null
                  ? Icons.offline_pin
                  : Icons.cloud_download_outlined,
            ),
            onPressed: () => showOfflineCacheSheet(
              context: context,
              offlineService: _offlineService,
              currentSettings: _settings,
              visibleBounds:
                  _isMapReady ? _mapController.camera.visibleBounds : null,
              currentZoom: _currentZoom,
              onSettingsChanged: _updateSettings,
              onCacheCleared: () => setState(() => _cacheEpoch++),
              onRegionTilesChanged: () => setState(() => _cacheEpoch++),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Слои, фильтры и GPX',
            icon: Badge(
              isLabelVisible: _settings.showSeamarks ||
                  _settings.onlyMySpots ||
                  _settings.fishFilter.isNotEmpty ||
                  _settings.depthFilter != DepthFilter.all ||
                  _settings.hasCategoryFilter ||
                  _settings.hasAnyOverlay,
              child: const Icon(Icons.layers),
            ),
            onPressed: () => showLayersSheet(
              context: context,
              current: _settings,
              trackService: _trackService,
              onChanged: _updateSettings,
              onOpenGpx: _openGpxExchangeSheet,
              onOpenFeaturesTour: _openFeaturesTour,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Профиль и синхронизация',
            icon: Badge(
              isLabelVisible: _pendingSyncCount > 0,
              label: Text('$_pendingSyncCount'),
              child: Icon(
                _apiService.currentUser != null
                    ? Icons.account_circle
                    : Icons.account_circle_outlined,
              ),
            ),
            onPressed: () async {
              final changed = await Navigator.of(context).push<bool>(
                MaterialPageRoute(builder: (_) => const AuthPage()),
              );
              if (changed == true && mounted) {
                await _loadSpotsByBounds();
              }
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _currentCenter,
              initialZoom: _currentZoom,
              onMapReady: () {
                _isMapReady = true;
                if (_myPosition != null) {
                  _safeMove(_myPosition!, 14);
                }
                if (_settings.showSeamarks) {
                  _syncCachedWaterwaysForViewport();
                }
              },
              onTap: (_, point) {
                if (_isRulerMode) {
                  setState(() => _rulerPoints.add(point));
                }
              },
              onLongPress: (_, point) {
                if (!_isRulerMode) {
                  _showMapLongPressMenu(point);
                }
              },
              onPositionChanged: (camera, _) {
                _currentCenter = camera.center;
                _currentZoom = camera.zoom;
                final rotDiff = (camera.rotation - _mapRotationDeg).abs();
                if (rotDiff > 1.0) {
                  setState(() => _mapRotationDeg = camera.rotation);
                }
                if (_settings.showSeamarks) {
                  _localWaterwayCacheDebounce?.cancel();
                  _localWaterwayCacheDebounce = Timer(
                    const Duration(milliseconds: 350),
                    _syncCachedWaterwaysForViewport,
                  );
                }
                _boundsDebounceTimer?.cancel();
                _boundsDebounceTimer = Timer(
                  const Duration(milliseconds: 800),
                  _loadSpotsByBounds,
                );
              },
            ),
            children: [
              if (_activeMbtilesProvider != null)
                TileLayer(
                  key: ValueKey('mbtiles-base-$_activeMbtilesPathLoaded'),
                  tileProvider: _activeMbtilesProvider!,
                  maxNativeZoom: 18,
                )
              else ...[
                _ManagedOnlineTileLayer(
                  key: ValueKey(
                    'online-base-${_settings.baseMap.name}-$_cacheEpoch',
                  ),
                  offlineService: _offlineService,
                  layerId: baseLayerId,
                  urlTemplate: baseUrl,
                  fallbackUrl: baseFallbackUrl,
                  maxNativeZoom:
                      _settings.baseMap == BaseMapType.standard ? 19 : 18,
                ),
                if (_settings.baseMap == BaseMapType.hybrid) ...[
                  _ManagedOnlineTileLayer(
                    key: ValueKey('online-hybrid-transport-$_cacheEpoch'),
                    offlineService: _offlineService,
                    urlTemplate: OfflineMapService.hybridTransportUrlTemplate,
                    fallbackUrl: _hybridTransportFallbackUrl,
                    maxNativeZoom: 18,
                  ),
                  _ManagedOnlineTileLayer(
                    key: ValueKey('online-hybrid-labels-$_cacheEpoch'),
                    offlineService: _offlineService,
                    urlTemplate: OfflineMapService.hybridLabelsUrlTemplate,
                    fallbackUrl: _hybridLabelsFallbackUrl,
                    maxNativeZoom: 18,
                  ),
                ],
              ],
              if (_overlayMbtilesProvider != null)
                Opacity(
                  opacity: _settings.overlayOpacity.clamp(0.1, 1.0),
                  child: TileLayer(
                    key: ValueKey('mbtiles-overlay-$_overlayMbtilesPathLoaded'),
                    tileProvider: _overlayMbtilesProvider!,
                    maxNativeZoom: 18,
                  ),
                ),
              if (hasOverlayUrl)
                Opacity(
                  opacity: _settings.overlayOpacity.clamp(0.1, 1.0),
                  child: _ManagedOnlineTileLayer(
                    key: ValueKey('url-overlay-$overlayUrl-$_cacheEpoch'),
                    offlineService: _offlineService,
                    layerId: OfflineMapService.overlayLayerIdForUrl(overlayUrl),
                    urlTemplate: overlayUrl,
                    maxNativeZoom: 17,
                  ),
                ),
              if (_settings.showSeamarks)
                _ManagedOnlineTileLayer(
                  key: ValueKey('seamarks-overlay-$_cacheEpoch'),
                  offlineService: _offlineService,
                  layerId: OfflineMapService.layerIdSeamarks,
                  urlTemplate: OfflineMapService.seamarkUrlTemplate,
                  minNativeZoom: 9,
                  maxNativeZoom: 17,
                ),
              if (_settings.showSeamarks &&
                  _waterwayData.fairwayLines.isNotEmpty)
                PolylineLayer<Object>(
                  polylines: _waterwayData.fairwayLines
                      .map(
                        (pts) => Polyline<Object>(
                          points: pts,
                          color: Colors.lightBlueAccent.shade700,
                          strokeWidth: 3.0,
                          pattern: StrokePattern.dashed(
                            segments: const [10, 6],
                          ),
                        ),
                      )
                      .toList(),
                ),
              if (_settings.ringPreset.radii.isNotEmpty)
                CircleLayer<Object>(
                  circles: _settings.ringPreset.radii
                      .map(
                        (r) => CircleMarker<Object>(
                          point: ringCenter,
                          radius: r,
                          useRadiusInMeter: true,
                          color: Colors.transparent,
                          borderColor: Colors.blue.withValues(alpha: 0.55),
                          borderStrokeWidth: 1.5,
                        ),
                      )
                      .toList(),
                ),
              if (_settings.ringPreset.radii.isNotEmpty)
                MarkerLayer(
                  markers: _settings.ringPreset.radii.map((r) {
                    final labelPos = _distanceCalc.offset(ringCenter, r, 0);
                    return Marker(
                      point: labelPos,
                      width: 54,
                      height: 20,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.60),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${r.toInt()} м',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              CircleLayer<Object>(
                circles: filteredSpots
                    .where((s) => s.category == SpotCategory.forbidden)
                    .map((s) {
                  return CircleMarker<Object>(
                    point: s.displayPointFor(myId),
                    radius: s.forbiddenRadiusMeters?.toDouble() ?? 100.0,
                    useRadiusInMeter: true,
                    color: Colors.red.withValues(alpha: 0.14),
                    borderColor: Colors.red.withValues(alpha: 0.72),
                    borderStrokeWidth: 1.6,
                  );
                }).toList(),
              ),
              CircleLayer<Object>(
                circles: filteredSpots.where((s) => s.isPrivateCircle).map((s) {
                  final center = (s.publicLatitude != null &&
                          s.publicLongitude != null)
                      ? LatLng(s.publicLatitude!, s.publicLongitude!)
                      : s.displayPointFor(myId);
                  return CircleMarker<Object>(
                    point: center,
                    radius: 250,
                    useRadiusInMeter: true,
                    color: Colors.orange.withValues(alpha: 0.16),
                    borderColor: Colors.orange.withValues(alpha: 0.75),
                    borderStrokeWidth: 1.5,
                  );
                }).toList(),
              ),
              if (_loadedTrack != null && _loadedTrack!.points.length >= 2)
                PolylineLayer<Object>(
                  polylines: <Polyline<Object>>[
                    Polyline<Object>(
                      points: _loadedTrack!.points,
                      color: Colors.deepPurpleAccent,
                      strokeWidth: 4,
                    ),
                  ],
                ),
              if (_trackPoints.length >= 2)
                PolylineLayer<Object>(
                  polylines: <Polyline<Object>>[
                    Polyline<Object>(
                      points: _trackPoints,
                      color: Colors.redAccent,
                      strokeWidth: 4,
                    ),
                  ],
                ),
              if (_navTargetPoint != null)
                PolylineLayer<Object>(
                  polylines: <Polyline<Object>>[
                    Polyline<Object>(
                      points: [navOrigin, _navTargetPoint!],
                      color: Colors.amber.shade800,
                      strokeWidth: 3.5,
                      pattern: StrokePattern.dashed(segments: const [10, 8]),
                    ),
                  ],
                ),
              if (_rulerPoints.length >= 2)
                PolylineLayer<Object>(
                  polylines: <Polyline<Object>>[
                    Polyline<Object>(
                      points: _rulerPoints,
                      color: Colors.cyan.shade700,
                      strokeWidth: 3.5,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  if (_myPosition != null)
                    Marker(
                      point: _myPosition!,
                      width: 36,
                      height: 36,
                      child: _myHeadingDeg != null
                          ? Transform.rotate(
                              angle: _myHeadingDeg! * math.pi / 180,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.blue,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2.5,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.navigation,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                            )
                          : Container(
                              decoration: BoxDecoration(
                                color: Colors.blue,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 3,
                                ),
                              ),
                            ),
                    ),
                  if (_navTargetPoint != null)
                    Marker(
                      point: _navTargetPoint!,
                      width: 34,
                      height: 34,
                      child: const Icon(
                        Icons.flag_circle,
                        color: Colors.amber,
                        size: 32,
                      ),
                    ),
                  ..._rulerPoints.map(
                    (p) => Marker(
                      point: p,
                      width: 14,
                      height: 14,
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.cyan.shade700,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                  ),
                  if (_settings.showSeamarks)
                    ..._waterwayData.marks.map(
                      (mark) => Marker(
                        point: mark.point,
                        width: 28,
                        height: 28,
                        child: GestureDetector(
                          onTap: () => _showWaterwayMarkDetails(mark),
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.9),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _waterwayMarkColor(mark),
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              _waterwayMarkIcon(mark.kind),
                              color: _waterwayMarkColor(mark),
                              size: 16,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ..._buildClusteredMarkers(filteredSpots, _currentZoom, myId),
                ],
              ),
              const Scalebar(
                alignment: Alignment.topRight,
                padding: EdgeInsets.fromLTRB(0, 12, 12, 0),
              ),
            ],
          ),
          if (_isLoading)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(),
            ),
          if (_navTargetPoint != null &&
              navDistanceMeters != null &&
              navBearingDeg != null)
            Positioned(
              top: 12,
              left: 12,
              right: 96,
              child: Card(
                color: Colors.black.withValues(alpha: 0.82),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Transform.rotate(
                        angle: navBearingDeg * math.pi / 180,
                        child: const Icon(
                          Icons.navigation,
                          color: Colors.amber,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _navTargetLabel ?? 'Цель',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${formatDistance(navDistanceMeters)} • '
                              '${navBearingDeg.round()}° (${_compassDirection(navBearingDeg)})',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: _clearNavTarget,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_isRulerMode)
            Positioned(
              top: _navTargetPoint != null ? 82 : 12,
              left: 12,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.straighten, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        _rulerPoints.length < 2
                            ? 'Тапайте по карте для замера'
                            : 'Замер: ${formatDistance(_rulerTotalMeters)} (${_rulerPoints.length} т.)',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (_rulerPoints.isNotEmpty) ...[
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Отменить точку',
                          icon: const Icon(Icons.undo, size: 18),
                          onPressed: () =>
                              setState(() => _rulerPoints.removeLast()),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Сбросить',
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () => setState(() => _rulerPoints.clear()),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          Positioned(
            left: 12,
            right: 84,
            bottom: 20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_showOverlayOpacityBar && hasAnyOverlay)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                      child: Row(
                        children: [
                          const Icon(Icons.opacity, size: 18),
                          const SizedBox(width: 6),
                          Text(
                            '${(_settings.overlayOpacity * 100).round()}%',
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          Expanded(
                            child: Slider(
                              value: _settings.overlayOpacity.clamp(0.1, 1.0),
                              min: 0.1,
                              max: 1.0,
                              divisions: 18,
                              onChanged: (v) {
                                setState(() {
                                  _settings =
                                      _settings.copyWith(overlayOpacity: v);
                                });
                              },
                              onChangeEnd: (_) =>
                                  _trackService.saveSettings(_settings),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () =>
                                setState(() => _showOverlayOpacityBar = false),
                          ),
                        ],
                      ),
                    ),
                  ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(
                        _activeMbtilesProvider != null
                            ? Icons.offline_pin
                            : _settings.baseMap == BaseMapType.hybrid
                                ? Icons.layers
                                : _settings.baseMap == BaseMapType.satellite
                                    ? Icons.satellite_alt
                                    : Icons.map,
                        size: 16,
                      ),
                      label: Text(_baseMapLabel()),
                      onPressed: _cycleBaseMap,
                    ),
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.anchor, size: 16),
                      label: const Text('Фарватер'),
                      selected: _settings.showSeamarks,
                      onSelected: (_) => _toggleSeamarks(),
                    ),
                    if (_settings.showSeamarks)
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: _isLoadingWaterways
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.directions_boat, size: 16),
                        label: const Text('Шлюзы / слипы здесь'),
                        onPressed:
                            _isLoadingWaterways ? null : _loadWaterwaysHere,
                      ),
                    if (hasAnyOverlay)
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.opacity, size: 16),
                        label: Text(
                          'Слой ${(_settings.overlayOpacity * 100).round()}%',
                        ),
                        selected: _showOverlayOpacityBar,
                        onSelected: (v) =>
                            setState(() => _showOverlayOpacityBar = v),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      children: [
                        _legendDot(Colors.green.shade600, '<3м'),
                        _legendDot(Colors.blue.shade700, '3–7м'),
                        _legendDot(Colors.indigo.shade800, '7–12м'),
                        _legendDot(Colors.purple.shade800, '>12м'),
                        _legendDot(Colors.teal.shade700, 'Слип'),
                        _legendDot(Colors.deepOrange.shade700, 'Мель'),
                        _legendDot(Colors.red.shade700, 'Запрет'),
                      ],
                    ),
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (activeMbtilesName != null)
                          Text(
                            'Офлайн-карта: $activeMbtilesName',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        if (_waterwayStatus != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_isLoadingWaterways) ...[
                                const SizedBox(
                                  width: 11,
                                  height: 11,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Flexible(
                                child: Text(
                                  _waterwayStatus!,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        if (_isTracking) ...[
                          Text(
                            'Трек: ${formatDistance(_trackDistanceMeters)} • '
                            '${_speedKmh.toStringAsFixed(1)} км/ч',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          if (_trackPoints.isNotEmpty)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(0, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: const Icon(Icons.home, size: 16),
                              label: const Text('К старту (на берег)'),
                              onPressed: () => _setNavTarget(
                                _trackPoints.first,
                                'Старт трека (берег)',
                              ),
                            ),
                        ] else
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  'Долгое нажатие — точка или курс',
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                onTap: _loadSpotsByBounds,
                                child: const Icon(Icons.refresh, size: 17),
                              ),
                            ],
                          ),
                        if (_pendingSyncCount > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: InkWell(
                              onTap: _loadSpotsByBounds,
                              child: Text(
                                'Ожидают отправки: $_pendingSyncCount т. (нажмите для повтора)',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(color: Colors.orange[800]),
                              ),
                            ),
                          ),
                        if (_syncStatusNote != null)
                          Text(
                            _syncStatusNote!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: Colors.red[700]),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_mapRotationDeg.abs() > 2.0) ...[
            FloatingActionButton.small(
              heroTag: 'compass',
              tooltip: 'Север вверх',
              onPressed: () {
                _mapController.rotate(0);
                setState(() => _mapRotationDeg = 0.0);
              },
              child: const Icon(Icons.explore),
            ),
            const SizedBox(height: 10),
          ],
          FloatingActionButton.small(
            heroTag: 'diary',
            tooltip: 'Личный дневник и снасти',
            onPressed: _openDiary,
            child: const Icon(Icons.menu_book_outlined),
          ),
          const SizedBox(height: 10),
          FloatingActionButton.small(
            heroTag: 'weather',
            tooltip: 'Погода, индекс клёва и запреты',
            onPressed: () => _openWeatherSheet(
              _myPosition ?? _currentCenter,
              title: _myPosition != null
                  ? 'Погода рядом со мной'
                  : 'Погода в районе карты',
            ),
            child: const Icon(Icons.wb_sunny_outlined),
          ),
          const SizedBox(height: 10),
          FloatingActionButton.small(
            heroTag: 'ruler',
            tooltip: _isRulerMode ? 'Выключить линейку' : 'Линейка расстояний',
            backgroundColor: _isRulerMode ? Colors.cyan : null,
            foregroundColor: _isRulerMode ? Colors.white : null,
            onPressed: () => setState(() => _isRulerMode = !_isRulerMode),
            child: const Icon(Icons.straighten),
          ),
          const SizedBox(height: 10),
          FloatingActionButton.small(
            heroTag: 'gps',
            tooltip: 'Моё местоположение',
            onPressed: _goToMyLocation,
            child: const Icon(Icons.my_location),
          ),
          const SizedBox(height: 10),
          FloatingActionButton.small(
            heroTag: 'track',
            tooltip: _isTracking ? 'Остановить трек' : 'Записать трек лодки',
            backgroundColor: _isTracking ? Colors.red : null,
            foregroundColor: _isTracking ? Colors.white : null,
            onPressed: _toggleTrackRecording,
            child: Icon(_isTracking ? Icons.stop : Icons.route),
          ),
          const SizedBox(height: 10),
          FloatingActionButton(
            heroTag: 'add',
            tooltip: 'Добавить точку',
            onPressed: () => _openCreateSpot(_myPosition ?? _currentCenter),
            child: const Icon(Icons.add_location_alt),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}

/// Модальное окно поиска водоёма, населённого пункта или координат
class _SearchSheet extends StatefulWidget {
  final GeocodingService geocodingService;
  final LatLng currentCenter;

  const _SearchSheet({
    required this.geocodingService,
    required this.currentCenter,
  });

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final Distance _distanceCalc = const Distance();

  List<GeocodingResult> _results = [];
  bool _isLoading = false;
  String? _error;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    // Автофокус на поле ввода при открытии
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _onTextChanged() {
    _debounceTimer?.cancel();
    final query = _controller.text.trim();
    if (query.length < 2) {
      setState(() {
        _results = [];
        _error = null;
      });
      return;
    }
    _debounceTimer = Timer(const Duration(milliseconds: 500), _performSearch);
  }

  Future<void> _performSearch() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final results = await widget.geocodingService.search(query: query, limit: 10);
      if (!mounted) return;
      setState(() {
        _results = results;
        _isLoading = false;
        if (results.isEmpty) {
          _error = 'Ничего не найдено по запросу «$query»';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Ошибка поиска: $e';
      });
    }
  }

  String _formatDistance(LatLng point) {
    final meters = _distanceCalc.as(LengthUnit.Meter, widget.currentCenter, point);
    if (meters < 1000) return '${meters.round()} м';
    return '${(meters / 1000).toStringAsFixed(1)} км';
  }

  IconData _iconForType(String type) {
    final t = type.toLowerCase();
    if (t.contains('water') || t.contains('river') || t.contains('lake') ||
        t.contains('stream') || t.contains('reservoir')) {
      return Icons.water;
    }
    if (t.contains('coordinates')) return Icons.my_location;
    if (t.contains('city') || t.contains('town')) return Icons.location_city;
    if (t.contains('village') || t.contains('hamlet')) return Icons.house;
    return Icons.place;
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          20 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.search, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    decoration: const InputDecoration(
                      hintText: 'Водоём, город или координаты (55.75, 37.61)',
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _performSearch(),
                  ),
                ),
                if (_isLoading)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const Divider(height: 1),
            const SizedBox(height: 8),
            if (_error != null && _results.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 18, color: Colors.grey),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (_results.isEmpty && !_isLoading && _controller.text.trim().length < 2)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Введите название водоёма, города или координаты в формате «широта, долгота»',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Colors.grey.shade600,
                      ),
                ),
              ),
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.5,
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _results.length,
                  itemBuilder: (ctx, idx) {
                    final r = _results[idx];
                    final point = LatLng(r.latitude, r.longitude);
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                        child: Icon(
                          _iconForType(r.type),
                          color: Theme.of(context).colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        r.displayName.split(',').take(2).join(',').trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${r.latitude.toStringAsFixed(4)}, ${r.longitude.toStringAsFixed(4)} • ${_formatDistance(point)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      onTap: () => Navigator.of(context).pop(r),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ManagedOnlineTileLayer extends StatefulWidget {
  final OfflineMapService offlineService;
  final String? layerId;
  final String urlTemplate;
  final String? fallbackUrl;
  final int minNativeZoom;
  final int maxNativeZoom;

  const _ManagedOnlineTileLayer({
    super.key,
    required this.offlineService,
    this.layerId,
    required this.urlTemplate,
    this.fallbackUrl,
    this.minNativeZoom = 0,
    this.maxNativeZoom = 19,
  });

  @override
  State<_ManagedOnlineTileLayer> createState() =>
      _ManagedOnlineTileLayerState();
}

class _ManagedOnlineTileLayerState extends State<_ManagedOnlineTileLayer> {
  late final TileProvider _tileProvider;

  @override
  void initState() {
    super.initState();
    _tileProvider = _createProvider();
  }

  TileProvider _createProvider() {
    try {
      if (widget.layerId != null) {
        return widget.offlineService.createLayeredTileProvider(
          layerId: widget.layerId!,
        );
      }
      return widget.offlineService.createTileProvider();
    } catch (_) {
      return NetworkTileProvider();
    }
  }

  @override
  Widget build(BuildContext context) {
    return TileLayer(
      urlTemplate: widget.urlTemplate,
      fallbackUrl: widget.fallbackUrl,
      userAgentPackageName: 'ru.fishingradar.app',
      tileProvider: _tileProvider,
      minNativeZoom: widget.minNativeZoom,
      maxNativeZoom: widget.maxNativeZoom,
      evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
    );
  }
}
