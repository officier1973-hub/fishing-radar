import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fishing_radar/models/boat_track.dart';
import 'package:fishing_radar/models/chat_message.dart';
import 'package:fishing_radar/models/fishing_spot.dart';
import 'package:fishing_radar/pages/features_tour_page.dart';
import 'package:fishing_radar/services/api_service.dart';
import 'package:fishing_radar/services/gpx_service.dart';
import 'package:fishing_radar/services/offline_map_service.dart';
import 'package:fishing_radar/services/track_service.dart';
import 'package:fishing_radar/services/waterway_service.dart';
import 'package:fishing_radar/services/weather_service.dart';

void main() {
  group('FishingSpot, категории инфраструктуры и Круг доверия', () {
    final baseSpot = FishingSpot(
      id: 'spot-1',
      latitude: 53.2100,
      longitude: 50.1600,
      publicLatitude: 53.2120,
      publicLongitude: 50.1620,
      depthMeters: 6.5,
      bottomType: 'Бровка / свал',
      fishSpecies: 'Судак',
      fishWeightKg: 2.4,
      isPrivateCircle: true,
      isTrustedFriend: false,
      userId: 'owner-1',
      createdAt: DateTime(2026, 11, 21, 10, 0),
    );

    test('владелец видит точную координату даже в Круге доверия', () {
      expect(
        baseSpot.displayPointFor('owner-1'),
        const LatLng(53.2100, 50.1600),
      );
    });

    test('посторонний видит смещённую координату', () {
      expect(
        baseSpot.displayPointFor('stranger-2'),
        const LatLng(53.2120, 50.1620),
      );
      expect(
        baseSpot.displayPointFor(null),
        const LatLng(53.2120, 50.1620),
      );
    });

    test('доверенный друг видит точную координату', () {
      final friendSpot = baseSpot.copyWith(isTrustedFriend: true);
      expect(
        friendSpot.displayPointFor('friend-3'),
        const LatLng(53.2100, 50.1600),
      );
    });

    test('SpotCategory корректно парсится и сериализуется', () {
      expect(SpotCategory.fromId(null), SpotCategory.fishingSpot);
      expect(SpotCategory.fromId('unknown'), SpotCategory.fishingSpot);
      expect(SpotCategory.fromId('slipway'), SpotCategory.slipway);
      expect(SpotCategory.fromId('hazard'), SpotCategory.hazard);
      expect(SpotCategory.fromId('forbidden'), SpotCategory.forbidden);

      expect(SpotCategory.fishingSpot.isInfrastructure, isFalse);
      expect(SpotCategory.slipway.isInfrastructure, isTrue);
      expect(SpotCategory.hazard.isInfrastructure, isTrue);
      expect(SpotCategory.forbidden.isInfrastructure, isTrue);

      final hazardSpot = baseSpot.copyWith(
        category: SpotCategory.hazard,
        depthMeters: 0.7,
        fishSpecies: 'Топляк у входа',
        isPrivateCircle: false,
      );
      final restored = FishingSpot.fromJson(hazardSpot.toJson());
      expect(restored.category, SpotCategory.hazard);
      expect(restored.depthMeters, 0.7);
      expect(restored.fishSpecies, 'Топляк у входа');
    });

    test('сериализация toJson / fromJson сохраняет все поля', () {
      final friendSpot = baseSpot.copyWith(isTrustedFriend: true);
      final restored = FishingSpot.fromJson(friendSpot.toJson());
      expect(restored.id, 'spot-1');
      expect(restored.category, SpotCategory.fishingSpot);
      expect(restored.isPrivateCircle, isTrue);
      expect(restored.isTrustedFriend, isTrue);
      expect(restored.depthMeters, 6.5);
      expect(restored.fishSpecies, 'Судак');
    });
  });

  group('BoatTrack и ChatMessage', () {
    test('BoatTrack вычисляет длительность, среднюю скорость и сериализуется', () {
      final track = BoatTrack(
        id: 'trk-1',
        name: 'Проход по Волге',
        startedAt: DateTime(2026, 11, 28, 8, 0),
        endedAt: DateTime(2026, 11, 28, 9, 0),
        distanceMeters: 18000,
        maxSpeedKmh: 34.5,
        points: const [
          LatLng(53.2000, 50.1500),
          LatLng(53.2500, 50.1800),
        ],
      );

      expect(track.duration, const Duration(hours: 1));
      expect(track.avgSpeedKmh, closeTo(18.0, 0.01));

      final restored = BoatTrack.fromJson(track.toJson());
      expect(restored.id, 'trk-1');
      expect(restored.name, 'Проход по Волге');
      expect(restored.points.length, 2);
      expect(restored.points.first.latitude, closeTo(53.2, 0.0001));
    });

    test('ChatMessage.fromJson корректно читает поля', () {
      final msg = ChatMessage.fromJson({
        'id': 'm-1',
        'region': 'Волга (Самара)',
        'user_id': 'u-1',
        'author_name': 'Алексей',
        'message_text': 'Судак вышел на бровку',
        'created_at': '2026-11-28T09:15:00.000Z',
      });

      expect(msg.id, 'm-1');
      expect(msg.region, 'Волга (Самара)');
      expect(msg.authorName, 'Алексей');
      expect(msg.text, 'Судак вышел на бровку');
    });
  });

  group('TrustedPeer', () {
    test('корректно различает входящее и исходящее доверие', () {
      final outgoing = TrustedPeer.fromJson({
        'id': '1',
        'peer_user_id': 'u2',
        'peer_name': 'Иван',
        'direction': 'outgoing',
        'created_at': '2026-11-21T10:00:00.000Z',
      });
      final incoming = TrustedPeer.fromJson({
        'id': '2',
        'peer_user_id': 'u3',
        'peer_name': 'Пётр',
        'direction': 'incoming',
        'created_at': '2026-11-21T10:00:00.000Z',
      });

      expect(outgoing.isOutgoing, isTrue);
      expect(incoming.isOutgoing, isFalse);
    });
  });

  group('WeatherService и нерестовый календарь', () {
    test('компас переводит градусы в румбы', () {
      expect(WeatherService.compassFromDegrees(0), 'С');
      expect(WeatherService.compassFromDegrees(90), 'В');
      expect(WeatherService.compassFromDegrees(180), 'Ю');
      expect(WeatherService.compassFromDegrees(270), 'З');
    });

    test('оценка индекса клёва возвращает корректные статусы', () {
      expect(WeatherService.biteVerdictLabel(82), 'Отличный клёв');
      expect(WeatherService.biteVerdictLabel(62), 'Хороший клёв');
      expect(WeatherService.biteVerdictLabel(42), 'Средний клёв');
      expect(WeatherService.biteVerdictLabel(20), 'Слабый клёв');
    });

    test('проверка дат нерестового запрета', () {
      final samara = WeatherService.spawningRegions.firstWhere(
        (r) => r.id == 'samara_volga',
      );
      expect(samara.periodLabel, '20.04 – 10.06');
      expect(samara.isBanActiveOn(DateTime(2026, 5, 10)), isTrue);
      expect(samara.isBanActiveOn(DateTime(2026, 7, 15)), isFalse);
    });

    test('подбирает ближайший рыбохозяйственный регион по координатам', () {
      final service = WeatherService();
      expect(service.suggestNearestRegion(53.20, 50.15).id, 'samara_volga');
      expect(service.suggestNearestRegion(55.75, 37.62).id, 'moscow_oka');
    });
  });

  group('GpxService (экспорт и импорт GPX)', () {
    final gpxService = GpxService();

    test('sanitizeFileName очищает спецсимволы и добавляет .gpx', () {
      expect(
        GpxService.sanitizeFileName('Выезд 28/11: Волжский*'),
        'Выезд_28_11_Волжский.gpx',
      );
      expect(
        GpxService.sanitizeFileName('track.gpx'),
        'track.gpx',
      );
    });

    test('полный цикл экспорта и импорта точек и треков с сохранением метаданных', () {
      final spot = FishingSpot(
        id: 's-1',
        latitude: 53.2100,
        longitude: 50.1600,
        depthMeters: 7.5,
        bottomType: 'Коряжник & камни',
        fishSpecies: 'Судак',
        fishWeightKg: 3.1,
        comment: 'Джиг <18 г> "поролон"',
        userId: 'me',
        createdAt: DateTime.utc(2026, 11, 28, 7, 30),
      );
      final slipway = FishingSpot(
        id: 's-slip',
        category: SpotCategory.slipway,
        latitude: 53.2150,
        longitude: 50.1650,
        depthMeters: 0.0,
        bottomType: 'Бетонный слип',
        fishSpecies: 'Слип у лодочной',
        comment: 'Удобный спуск с прицепом',
        userId: 'me',
        createdAt: DateTime.utc(2026, 12, 1, 9, 0),
      );
      final track = BoatTrack(
        id: 't-1',
        name: 'Свал <утро>',
        startedAt: DateTime.utc(2026, 11, 28, 7, 0),
        endedAt: DateTime.utc(2026, 11, 28, 7, 20),
        distanceMeters: 2500,
        maxSpeedKmh: 16.0,
        points: const [
          LatLng(53.2000, 50.1500),
          LatLng(53.2100, 50.1600),
        ],
      );

      final xml = gpxService.buildGpx(
        tracks: [track],
        spots: [spot, slipway],
        currentUserId: 'me',
      );
      final parsed = gpxService.parseGpx(xml);

      expect(parsed.spots.length, 2);
      final pSpot = parsed.spots[0];
      expect(pSpot.category, SpotCategory.fishingSpot);
      expect(pSpot.latitude, closeTo(53.2100, 0.00001));
      expect(pSpot.longitude, closeTo(50.1600, 0.00001));
      expect(pSpot.depthMeters, closeTo(7.5, 0.01));
      expect(pSpot.bottomType, 'Коряжник & камни');
      expect(pSpot.fishSpecies, 'Судак');
      expect(pSpot.fishWeightKg, closeTo(3.1, 0.01));
      expect(pSpot.comment, 'Джиг <18 г> "поролон"');

      final pSlip = parsed.spots[1];
      expect(pSlip.category, SpotCategory.slipway);
      expect(pSlip.fishSpecies, 'Слип у лодочной');
      expect(pSlip.bottomType, 'Бетонный слип');
      expect(pSlip.isPrivateCircle, isFalse);

      expect(parsed.tracks.length, 1);
      final pTrack = parsed.tracks.first;
      expect(pTrack.name, 'Свал <утро>');
      expect(pTrack.points.length, 2);
      expect(pTrack.distanceMeters, greaterThan(1000));
    });

    test('при экспорте чужой секретной точки выгружает смещённые координаты', () {
      final strangerPrivateSpot = FishingSpot(
        id: 's-priv',
        latitude: 53.2100,
        longitude: 50.1600,
        publicLatitude: 53.2125,
        publicLongitude: 50.1625,
        depthMeters: 5.0,
        bottomType: 'Бровка',
        fishSpecies: 'Щука',
        isPrivateCircle: true,
        isTrustedFriend: false,
        userId: 'other-user',
        createdAt: DateTime.utc(2026, 11, 28, 8, 0),
      );

      final xml = gpxService.buildGpx(
        spots: [strangerPrivateSpot],
        currentUserId: 'my-user',
      );
      final parsed = gpxService.parseGpx(xml);
      expect(parsed.spots.single.latitude, closeTo(53.2125, 0.00001));
      expect(parsed.spots.single.longitude, closeTo(50.1625, 0.00001));
    });

    test('разбирает сторонний GPX с CDATA, маршрутом <rte> и самозакрывающимися тегами', () {
      const externalGpx = '''
<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1">
  <wpt lon="50.1800" lat="53.2200">
    <name><![CDATA[Коряга глубина 6.4 м]]></name>
    <desc>Свал с 4 на 6.4 м, берш</desc>
    <type>Берш</type>
  </wpt>
  <rte>
    <name>Подход к косе</name>
    <rtept lat="53.2000" lon="50.1500" />
    <rtept lat="53.2050" lon="50.1550"/>
  </rte>
</gpx>
''';

      final parsed = gpxService.parseGpx(externalGpx);
      expect(parsed.spots.length, 1);
      expect(parsed.spots.first.fishSpecies, 'Берш');
      expect(parsed.spots.first.depthMeters, closeTo(6.4, 0.01));
      expect(parsed.tracks.length, 1);
      expect(parsed.tracks.first.name, 'Подход к косе');
      expect(parsed.tracks.first.points.length, 2);
    });
  });

  group('MapLayerSettings, DepthFilter и WaterwayOverlayData', () {
    test('DepthFilter корректно фильтрует диапазоны глубин', () {
      expect(DepthFilter.all.matches(1.5), isTrue);
      expect(DepthFilter.all.matches(14.0), isTrue);

      expect(DepthFilter.shallow.matches(2.9), isTrue);
      expect(DepthFilter.shallow.matches(3.0), isFalse);

      expect(DepthFilter.mid.matches(2.9), isFalse);
      expect(DepthFilter.mid.matches(3.0), isTrue);
      expect(DepthFilter.mid.matches(7.0), isTrue);
      expect(DepthFilter.mid.matches(7.1), isFalse);

      expect(DepthFilter.deep.matches(7.0), isFalse);
      expect(DepthFilter.deep.matches(7.5), isTrue);
    });

    test('MapLayerSettings ограничивает overlayOpacity в 0.1..1.0 и фильтрует категории', () {
      const defaults = MapLayerSettings();
      expect(defaults.overlayOpacity, closeTo(0.70, 0.001));
      expect(defaults.hasAnyOverlay, isFalse);
      expect(defaults.hasCategoryFilter, isFalse);
      expect(defaults.visibleCategories.length, SpotCategory.values.length);

      final onlyInfra = defaults.copyWith(
        visibleCategories: {SpotCategory.slipway, SpotCategory.hazard},
      );
      expect(onlyInfra.hasCategoryFilter, isTrue);
      expect(onlyInfra.visibleCategories.contains(SpotCategory.slipway), isTrue);
      expect(
        onlyInfra.visibleCategories.contains(SpotCategory.fishingSpot),
        isFalse,
      );

      final tooLow = defaults.copyWith(overlayOpacity: 0.0);
      expect(tooLow.overlayOpacity, closeTo(0.10, 0.001));

      final tooHigh = defaults.copyWith(overlayOpacity: 2.5);
      expect(tooHigh.overlayOpacity, closeTo(1.0, 0.001));

      final withUrl = defaults.copyWith(
        overlayTileUrl: 'https://tiles.example.com/mende/{z}/{x}/{y}.png',
      );
      expect(withUrl.hasAnyOverlay, isTrue);

      final cleared = withUrl.copyWith(clearOverlayTileUrl: true);
      expect(cleared.overlayTileUrl, isNull);
      expect(cleared.hasAnyOverlay, isFalse);
    });

    test('TrackService сохраняет настройки, категории и каталог URL-слоёв', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final trackService = TrackService();

      const settings = MapLayerSettings(
        baseMap: BaseMapType.hybrid,
        showSeamarks: true,
        depthFilter: DepthFilter.mid,
        visibleCategories: {SpotCategory.fishingSpot, SpotCategory.slipway},
        overlayMbtilesPath: '/data/volga_depth.mbtiles',
        overlayTileUrl: 'https://tiles.example.com/genshtab/{z}/{x}/{-y}.png',
        overlayOpacity: 0.55,
      );

      await trackService.saveSettings(settings);
      final restored = await trackService.loadSettings();

      expect(restored.baseMap, BaseMapType.hybrid);
      expect(restored.showSeamarks, isTrue);
      expect(restored.depthFilter, DepthFilter.mid);
      expect(restored.visibleCategories, {
        SpotCategory.fishingSpot,
        SpotCategory.slipway,
      });
      expect(restored.overlayMbtilesPath, '/data/volga_depth.mbtiles');
      expect(
        restored.overlayTileUrl,
        'https://tiles.example.com/genshtab/{z}/{x}/{-y}.png',
      );
      expect(restored.overlayOpacity, closeTo(0.55, 0.001));

      const source = SavedOverlaySource(
        id: 'src-1',
        name: 'Генштаб',
        urlTemplate: 'https://tiles.example.com/genshtab/{z}/{x}/{-y}.png',
      );
      await trackService.saveCustomOverlaySource(source);
      final sources = await trackService.loadCustomOverlaySources();
      expect(sources.length, 1);
      expect(sources.first.name, 'Генштаб');

      await trackService.deleteCustomOverlaySource('src-1');
      final afterDelete = await trackService.loadCustomOverlaySources();
      expect(afterDelete, isEmpty);
    });

    test('WaterwayOverlayData сериализуется и loadCachedForBounds возвращает null на пустом кеше', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});

      const original = WaterwayOverlayData(
        fairwayLines: [
          [LatLng(53.20, 50.15), LatLng(53.22, 50.17)],
        ],
        marks: [
          WaterwayMark(
            point: LatLng(53.21, 50.16),
            kind: WaterwayMarkKind.slipway,
            title: 'Слип: Городской',
            detail: 'Место спуска/подъёма лодки',
          ),
        ],
      );

      final restored = WaterwayOverlayData.fromJson(original.toJson());
      expect(restored.fairwayLines.length, 1);
      expect(restored.fairwayLines.first.length, 2);
      expect(restored.marks.length, 1);
      expect(restored.marks.first.kind, WaterwayMarkKind.slipway);
      expect(restored.fromCache, isTrue);

      final bounds = LatLngBounds.fromPoints(const [
        LatLng(53.15, 50.10),
        LatLng(53.25, 50.20),
      ]);
      final cached = await WaterwayService().loadCachedForBounds(bounds);
      expect(cached, isNull);
    });
  });

  group('OfflineMapService (сетка тайлов, TMS и ID слоёв)', () {
    test('resolveTileUrl подставляет XYZ, TMS {-y} и поддомен {s}', () {
      expect(
        OfflineMapService.resolveTileUrl(
          'https://tiles.example.com/{z}/{x}/{y}.png',
          10,
          654,
          330,
        ),
        'https://tiles.example.com/10/654/330.png',
      );
      expect(
        OfflineMapService.resolveTileUrl(
          'https://{s}.example.com/{z}/{x}/{-y}.png',
          10,
          654,
          330,
        ),
        'https://a.example.com/10/654/693.png',
      );
    });

    test('buildTileGrid и countTilesInBounds возвращают согласованную сетку', () {
      final bounds = LatLngBounds.fromPoints(const [
        LatLng(53.18, 50.10),
        LatLng(53.22, 50.18),
      ]);
      final count = OfflineMapService.countTilesInBounds(bounds, 12, 13);
      final grid = OfflineMapService.buildTileGrid(bounds, 12, 13);

      expect(count, greaterThan(0));
      expect(grid.length, count);
      expect(grid.every((t) => t.z == 12 || t.z == 13), isTrue);
    });

    test('overlayLayerIdForUrl стабилен и различает разные URL', () {
      final a1 = OfflineMapService.overlayLayerIdForUrl(
        'https://a.example.com/{z}/{x}/{y}.png',
      );
      final a2 = OfflineMapService.overlayLayerIdForUrl(
        'https://a.example.com/{z}/{x}/{y}.png',
      );
      final b = OfflineMapService.overlayLayerIdForUrl(
        'https://b.example.com/{z}/{x}/{-y}.png',
      );

      expect(a1, a2);
      expect(a1, isNot(b));
      expect(a1.startsWith('overlay_'), isTrue);
    });
  });

  group('FeaturesTourPage и настройка показа при старте', () {
    test('слайды обзора заполнены и настройка показа при запуске сохраняется', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});

      expect(FeaturesTourPage.slides.length, greaterThanOrEqualTo(4));
      expect(
        FeaturesTourPage.slides.every((s) => s.bullets.isNotEmpty),
        isTrue,
      );

      expect(await FeatureTourService.shouldShowOnStartup(), isTrue);

      await FeatureTourService.setStartupDisabled(true);
      expect(await FeatureTourService.isStartupDisabled(), isTrue);
      expect(await FeatureTourService.shouldShowOnStartup(), isFalse);

      await FeatureTourService.setStartupDisabled(false);
      expect(await FeatureTourService.shouldShowOnStartup(), isTrue);
    });
  });
}
