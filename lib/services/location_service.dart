import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

/// Result of a live location lookup: coordinates plus a human readable address.
class Located {
  final double? lat;
  final double? lng;
  final String address;
  const Located({this.lat, this.lng, this.address = ''});

  bool get hasCoords => lat != null && lng != null;
}

/// One candidate place returned by the shop search (saved or from OSM).
class PlaceCandidate {
  final String name;
  final String address;
  final double? lat;
  final double? lng;
  final bool saved;
  const PlaceCandidate({
    required this.name,
    this.address = '',
    this.lat,
    this.lng,
    this.saved = false,
  });
}

/// Fetches the device's live location and turns coordinates into an address.
///
/// Reverse geocoding uses the public OpenStreetMap Nominatim endpoint over
/// HTTPS (no extra plugin, so the existing compileSdk keeps working). Every
/// network call is best-effort: on failure only coordinates are returned.
class LocationService {
  LocationService._();

  static const _ua = 'ExpenseTracker/1.0 (personal expense logger)';
  static const _channel = MethodChannel('expense/state');

  /// Returns (lat, lng). Both are null when the user denies permission, the
  /// service is off, or the lookup fails.
  static Future<(double?, double?)> getCurrent() async {
    final r = await currentWithAddress();
    return (r.lat, r.lng);
  }

  /// Live position + reverse-geocoded address.
  static Future<Located> currentWithAddress() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const Located();
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return const Located();
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
      final address = await reverseGeocode(pos.latitude, pos.longitude);
      return Located(lat: pos.latitude, lng: pos.longitude, address: address);
    } catch (_) {
      return const Located();
    }
  }

  /// Coordinates -> readable address. Empty string when the lookup fails.
  ///
  /// Order of attempts: the platform geocoder (no network dependency, works
  /// in Malaysia on a real device even when OSM is unreachable), then the
  /// OpenStreetMap endpoint as a fallback.
  static Future<String> reverseGeocode(double lat, double lng) async {
    final native = await _nativeReverseGeocode(lat, lng);
    if (native.isNotEmpty) return native;
    return _osmReverseGeocode(lat, lng);
  }

  static Future<String> _nativeReverseGeocode(double lat, double lng) async {
    try {
      final r = await _channel.invokeMethod<String>('reverseGeocode', {
        'lat': lat,
        'lng': lng,
      });
      return (r ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  static Future<String> _osmReverseGeocode(double lat, double lng) async {
    try {
      final uri = Uri.parse('https://nominatim.openstreetmap.org/reverse'
          '?format=jsonv2&lat=$lat&lon=$lng&accept-language=zh,en&zoom=18');
      final resp = await http.get(uri, headers: const {
        'User-Agent': _ua,
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return '';
      final j = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      return (j['display_name'] ?? '').toString();
    } catch (_) {
      return '';
    }
  }

  /// Shop name -> candidates, platform geocoder first then OSM.
  static Future<List<PlaceCandidate>> _nativeSearch(
      String q, double? lat, double? lng) async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('geocodeSearch', {
        'query': q,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
      });
      if (raw == null || raw.isEmpty) return const [];
      return raw.map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        final address = (m['address'] ?? '').toString();
        final name = (m['name'] ?? '').toString().trim();
        return PlaceCandidate(
          name: name.isEmpty
              ? (address.isEmpty ? q : address.split(',').first.trim())
              : name,
          address: address,
          lat: double.tryParse((m['lat'] ?? '').toString()),
          lng: double.tryParse((m['lng'] ?? '').toString()),
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Searches shops near [lat]/[lng] (falls back to a plain text search when
  /// coordinates are unknown).
  static Future<List<PlaceCandidate>> searchNearby(
    String query, {
    double? lat,
    double? lng,
    int limit = 8,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final native = await _nativeSearch(q, lat, lng);
    if (native.isNotEmpty) return native;
    return _osmSearch(q, lat: lat, lng: lng, limit: limit);
  }

  static Future<List<PlaceCandidate>> _osmSearch(
    String q, {
    double? lat,
    double? lng,
    int limit = 8,
  }) async {
    try {
      final params = <String, String>{
        'format': 'jsonv2',
        'q': q,
        'limit': '$limit',
        'accept-language': 'zh,en',
        'addressdetails': '1',
      };
      if (lat != null && lng != null) {
        // ~30km viewbox around the current position, softened (bounded=0).
        const span = 0.3;
        params['viewbox'] =
            '${lng - span},${lat + span},${lng + span},${lat - span}';
        params['bounded'] = '0';
      }
      final uri = Uri.parse('https://nominatim.openstreetmap.org/search')
          .replace(queryParameters: params);
      final resp = await http.get(uri, headers: const {
        'User-Agent': _ua,
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return const [];
      final list = jsonDecode(utf8.decode(resp.bodyBytes)) as List;
      return list.map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        final display = (m['display_name'] ?? '').toString();
        final name = (m['name'] ?? '').toString().trim();
        return PlaceCandidate(
          name: name.isEmpty ? display.split(',').first.trim() : name,
          address: display,
          lat: double.tryParse((m['lat'] ?? '').toString()),
          lng: double.tryParse((m['lon'] ?? '').toString()),
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }
}
