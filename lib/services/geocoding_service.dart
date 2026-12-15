import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:latlong2/latlong.dart';

/// Результат геокодирования (поиск по названию или координатам)
class GeocodingResult {
  final String displayName;
  final double latitude;
  final double longitude;
  final String type; // 'water', 'city', 'village', 'river', 'lake', etc.

  const GeocodingResult({
    required this.displayName,
    required this.latitude,
    required this.longitude,
    required this.type,
  });

  factory GeocodingResult.fromJson(Map<String, dynamic> json) {
    return GeocodingResult(
      displayName: (json['display_name'] ?? '').toString(),
      latitude: double.tryParse(json['lat']?.toString() ?? '') ?? 0.0,
      longitude: double.tryParse(json['lon']?.toString() ?? '') ?? 0.0,
      type: (json['type'] ?? json['class'] ?? 'place').toString(),
    );
  }
}

/// Сервис для геокодирования (поиск мест по названию) и обратного геокодирования
/// Использует бесплатный API Nominatim (OpenStreetMap) без необходимости API-ключей
class GeocodingService {
  static const String _baseUrl = 'https://nominatim.openstreetmap.org';
  static const Duration _timeout = Duration(seconds: 8);
  
  final HttpClient _client = HttpClient();

  /// Поиск места по названию (водоём, город, река, озеро и т.д.)
  /// [query] - поисковый запрос (например, "Волга", "Озеро Селигер", "Москва")
  /// [limit] - максимальное количество результатов (по умолчанию 10)
  Future<List<GeocodingResult>> search({
    required String query,
    int limit = 10,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return [];

    // Проверяем, не являются ли ввод координатами (формат: "55.75, 37.61" или "55.75 37.61")
    final coords = _tryParseCoordinates(cleanQuery);
    if (coords != null) {
      return [
        GeocodingResult(
          displayName: 'Координаты: ${coords.latitude.toStringAsFixed(5)}, ${coords.longitude.toStringAsFixed(5)}',
          latitude: coords.latitude,
          longitude: coords.longitude,
          type: 'coordinates',
        ),
      ];
    }

    try {
      final uri = Uri.parse('$_baseUrl/search').replace(queryParameters: {
        'q': cleanQuery,
        'format': 'json',
        'limit': limit.toString(),
        'addressdetails': '1',
        'accept-language': 'ru',
      });

      final request = await _client.getUrl(uri);
      request.headers.set('User-Agent', 'FishRadar/0.3.0 (fishing app)');
      
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException('Ошибка геокодирования: ${response.statusCode}');
      }

      final responseBody = await response.transform(utf8.decoder).join();
      final List<dynamic> jsonList = jsonDecode(responseBody);
      
      return jsonList
          .map((e) => GeocodingResult.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on TimeoutException {
      throw HttpException('Таймаут сервера геокодирования');
    } catch (e) {
      if (e is HttpException) rethrow;
      throw HttpException('Ошибка поиска: $e');
    }
  }

  /// Обратное геокодирование (получение адреса по координатам)
  Future<String?> reverseGeocode(LatLng point) async {
    try {
      final uri = Uri.parse('$_baseUrl/reverse').replace(queryParameters: {
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'format': 'json',
        'accept-language': 'ru',
      });

      final request = await _client.getUrl(uri);
      request.headers.set('User-Agent', 'FishRadar/0.3.0 (fishing app)');
      
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) return null;

      final responseBody = await response.transform(utf8.decoder).join();
      final Map<String, dynamic> json = jsonDecode(responseBody);
      
      return json['display_name']?.toString();
    } catch (_) {
      return null;
    }
  }

  /// Попытка распарсить строку как координаты (формат: "55.75, 37.61" или "55.75 37.61")
  LatLng? _tryParseCoordinates(String input) {
    // Паттерн для координат: "55.75, 37.61" или "55.75 37.61" или "55.75;37.61"
    final regex = RegExp(r'^\s*(-?\d+\.?\d*)\s*[,;\s]\s*(-?\d+\.?\d*)\s*$');
    final match = regex.firstMatch(input);
    
    if (match != null) {
      final lat = double.tryParse(match.group(1)!);
      final lon = double.tryParse(match.group(2)!);
      
      if (lat != null && lon != null) {
        // Проверяем валидность координат
        if (lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180) {
          return LatLng(lat, lon);
        }
      }
    }
    return null;
  }

  void dispose() {
    _client.close();
  }
}
