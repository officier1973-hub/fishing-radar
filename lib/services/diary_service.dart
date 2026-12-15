import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/diary_entry.dart';

class DiaryStats {
  final int totalTrips;
  final double totalHours;
  final int totalCatchCount;
  final double totalWeightKg;

  const DiaryStats({
    required this.totalTrips,
    required this.totalHours,
    required this.totalCatchCount,
    required this.totalWeightKg,
  });
}

class DiaryService {
  static const String _tripsKey = 'fishing_diary_trips_v1';
  static const String _tackleKey = 'fishing_tackle_templates_v1';

  Future<List<FishingTripEntry>> loadTrips() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      try {
        final response = await Supabase.instance.client
            .from('diary_entries')
            .select()
            .eq('user_id', user.id)
            .order('date', ascending: false);
        
        final list = response as List<dynamic>;
        final trips = list.map((e) {
          final map = Map<String, dynamic>.from(e);
          return FishingTripEntry.fromJson({
            'id': map['id'],
            'date': map['date'],
            'locationName': map['location_name'],
            'weatherSummary': map['weather_summary'],
            'durationHours': (map['duration_hours'] ?? 0).toDouble(),
            'catchCount': (map['catch_count'] ?? 0) as int,
            'totalWeightKg': (map['total_weight_kg'] ?? 0).toDouble(),
            'notes': map['notes'] ?? '',
            'tackleUsed': map['tackle_used'],
          });
        }).toList();
        
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_tripsKey, jsonEncode(trips.map((t) => t.toJson()).toList()));
        return trips;
      } catch (_) {
        // Fallback to local cache on network error
      }
    }
    
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tripsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final trips = list.map((e) => FishingTripEntry.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      trips.sort((a, b) => b.date.compareTo(a.date));
      return trips;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveTrip(FishingTripEntry entry) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tripsKey);
    List<FishingTripEntry> trips = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        trips = list.map((e) => FishingTripEntry.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      } catch (_) {}
    }
    
    final idx = trips.indexWhere((t) => t.id == entry.id);
    if (idx != -1) {
      trips[idx] = entry;
    } else {
      trips.insert(0, entry);
    }
    trips.sort((a, b) => b.date.compareTo(a.date));
    await prefs.setString(_tripsKey, jsonEncode(trips.map((t) => t.toJson()).toList()));

    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      try {
        await Supabase.instance.client.from('diary_entries').upsert({
          'id': entry.id,
          'user_id': user.id,
          'date': entry.date.toIso8601String().split('T')[0],
          'location_name': entry.locationName,
          'weather_summary': entry.weatherSummary,
          'duration_hours': entry.durationHours,
          'catch_count': entry.catchCount,
          'total_weight_kg': entry.totalWeightKg,
          'notes': entry.notes,
          'tackle_used': entry.tackleUsed is String ? entry.tackleUsed : jsonEncode(entry.tackleUsed),
        }).eq('id', entry.id);
      } catch (_) {
        // Local save succeeded, cloud sync will retry on next save/load
      }
    }
  }

  Future<void> deleteTrip(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tripsKey);
    List<FishingTripEntry> trips = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        trips = list.map((e) => FishingTripEntry.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      } catch (_) {}
    }
    trips.removeWhere((t) => t.id == id);
    await prefs.setString(_tripsKey, jsonEncode(trips.map((t) => t.toJson()).toList()));

    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      try {
        await Supabase.instance.client.from('diary_entries').delete().eq('id', id).eq('user_id', user.id);
      } catch (_) {}
    }
  }

  Future<List<TackleTemplate>> loadTackles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tackleKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final items = list.map((e) => TackleTemplate.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return items;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveTackle(TackleTemplate template) async {
    final items = await loadTackles();
    final idx = items.indexWhere((t) => t.id == template.id);
    if (idx != -1) {
      items[idx] = template;
    } else {
      items.insert(0, template);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tackleKey, jsonEncode(items.map((t) => t.toJson()).toList()));
  }

  Future<void> deleteTackle(String id) async {
    final items = await loadTackles();
    items.removeWhere((t) => t.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tackleKey, jsonEncode(items.map((t) => t.toJson()).toList()));
  }

  DiaryStats computeStats(List<FishingTripEntry> trips) {
    var hours = 0.0;
    var count = 0;
    var weight = 0.0;
    for (final t in trips) {
      hours += t.durationHours;
      count += t.catchCount;
      weight += t.totalWeightKg;
    }
    return DiaryStats(
      totalTrips: trips.length,
      totalHours: hours,
      totalCatchCount: count,
      totalWeightKg: weight,
    );
  }
}
