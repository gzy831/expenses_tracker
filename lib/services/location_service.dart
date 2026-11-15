import 'dart:async';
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

  /// Straight-line distance from the user's position, when known.
  final double? distanceKm;

  /// Which source produced it: native / photon / osm / overpass / saved.
  final String source;

  const PlaceCandidate({
    required this.name,
    this.address = '',
    this.lat,
    this.lng,
    this.saved = false,
    this.distanceKm,
    this.source = '',
  });

  PlaceCandidate withDistance(double? km) => PlaceCandidate(
        name: name,
        address: address,
        lat: lat,
        lng: lng,
        saved: saved,
        distanceKm: km,
        source: source,
      );

  String get distanceLabel {
    final d = distanceKm;
    if (d == null) return '';
    if (d < 1) return '${(d * 1000).round()} m';
    return '${d.toStringAsFixed(1)} km';
  }
}

/// What a search attempt produced: the candidates plus an explanation when
/// nothing came back.
class PlaceSearch {
  final List<PlaceCandidate> places;
  final String error;

  /// Per-source counts, always populated so an empty panel can explain itself.
  final String stats;
  const PlaceSearch({this.places = const [], this.error = '', this.stats = ''});

  bool get isEmpty => places.isEmpty;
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

  /// Last position we successfully read, reused as the distance bias when a
  /// caller cannot wait for a fresh fix (notification path, quick searches).
  static double? _lastLat;
  static double? _lastLng;

  static bool get hasLastPosition => _lastLat != null && _lastLng != null;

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
      _lastLat = pos.latitude;
      _lastLng = pos.longitude;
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

  /// Shop name / "brand area" -> candidates, merged from several free
  /// sources and sorted by distance from the user.
  ///
  /// The query is split into a brand and an area hint ("SUSHIRO 1U" ->
  /// brand "SUSHIRO", area "1U"): the brand drives the name lookups, and the
  /// area is kept in the text so a mall branch ("Sushiro @ 1 Utama") still
  /// matches. [stats] always reports what each source returned, so an empty
  /// list comes with a reason instead of a blank panel.
  static Future<PlaceSearch> searchPlaces(
    String query, {
    double? lat,
    double? lng,
    int limit = 12,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const PlaceSearch(error: '搜索词为空');
    // Fall back to the last known fix so results are still ranked by distance.
    lat ??= _lastLat;
    lng ??= _lastLng;

    final tokens = q.split(RegExp(r'\s+'));
    final brand = tokens.first;
    final area = tokens.length > 1 ? tokens.sublist(1).join(' ') : '';

    final stats = <String>[];
    final errors = <String>[];

    // 1) Platform geocoder.
    final native = await _nativeSearch(q, lat, lng);
    stats.add('系统 ${native.length}');
    if (native.isEmpty) errors.add('系统地理编码无结果');

    // 2) Photon — strong on business names, accepts a position bias. Mall
    //    codes ("1U") poison the text query, so retry with the brand alone:
    //    that returns every nearby branch of the same shop.
    var photon = await _http(
        _photonSearch(q, lat: lat, lng: lng, limit: limit), 'Photon', stats, errors);
    if (photon.isEmpty && area.isNotEmpty) {
      photon = await _http(
          _photonSearch(brand, lat: lat, lng: lng, limit: limit),
          'Photon(店名)', stats, errors);
    }

    // 3) Nominatim — bounded near the user first, then unbounded.
    var osm = await _http(
        _osmSearch(q, lat: lat, lng: lng, limit: limit, bounded: true),
        'OpenStreetMap(附近)', stats, errors);
    if (osm.isEmpty) {
      osm = await _http(
          _osmSearch(q, lat: lat, lng: lng, limit: limit, bounded: false),
          'OpenStreetMap', stats, errors);
    }

    var merged = _dedupe([...native, ...photon, ...osm]);

    // 4) Overpass — real POIs around the user. Always worth asking: it is the
    //    only source that reliably returns mall branches ("Sushiro @ 1 Utama").
    if (lat != null && lng != null) {
      final poi = await _http(
          _overpassSearch(brand, lat: lat, lng: lng), 'Overpass', stats, errors);
      merged = _dedupe([...merged, ...poi]);
    } else {
      errors.add('没有当前位置，无法按距离排序');
    }

    // Same brand first (Google-Maps style: the shop you typed, then whatever
    // else is near), each group ordered by distance.
    merged = _sortByRelevance(merged, brand, lat, lng);
    if (merged.length > limit) merged = merged.sublist(0, limit);

    final stat = stats.join(' · ');
    return PlaceSearch(
      places: merged,
      error: merged.isEmpty
          ? '四个来源都没有结果（$stat）。可以换个搜索词，例如「$brand ${area.isEmpty ? '' : area}」。'
          : '',
      stats: stat,
    );
  }

  /// Role of each source for the sheet footer, e.g. "Scopus 3 · Photon 0".
  static Future<PlaceSearch> searchNearbyPlaces(
    String query, {
    double? lat,
    double? lng,
    int limit = 12,
  }) => searchPlaces(query, lat: lat, lng: lng, limit: limit);

  static Future<List<PlaceCandidate>> _http(
    Future<List<PlaceCandidate>> call,
    String source,
    List<String> stats,
    List<String> errors,
  ) async {
    try {
      final list = await call;
      stats.add('$source ${list.length}');
      if (list.isEmpty) errors.add('$source 无结果');
      return list;
    } catch (e) {
      // Keep the reason short but concrete: a socket error and an HTTP status
      // mean very different things when something looks "empty".
      final why = _shortError(e);
      stats.add('$source 失败($why)');
      errors.add('$source 失败($why)');
      return const [];
    }
  }

  /// One-glance cause for the stats line.
  static String _shortError(Object e) {
    if (e is TimeoutException) return '超时';
    final s = e.toString();
    if (s.contains('SocketException') || s.contains('Failed host lookup')) {
      return '网络不通';
    }
    if (s.contains('HandshakeException')) return '证书';
    if (s.contains('ClientException')) return '连接失败';
    final firstLine = s.split('\n').first;
    return firstLine.length > 40 ? '${firstLine.substring(0, 40)}…' : firstLine;
  }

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
          source: 'native',
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Photon returns GeoJSON features; properties carry name + address parts.
  static Future<List<PlaceCandidate>> _photonSearch(
    String q, {
    double? lat,
    double? lng,
    int limit = 12,
  }) async {
    final params = <String, String>{
      'q': q,
      'limit': '$limit',
      'lang': 'en',
    };
    if (lat != null && lng != null) {
      params['lat'] = '$lat';
      params['lon'] = '$lng';
    }
    final uri = Uri.parse('https://photon.komoot.io/api/')
        .replace(queryParameters: params);
    final resp = await http.get(uri, headers: const {
      'User-Agent': _ua,
      'Accept': 'application/json',
    }).timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return const [];
    final body = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final feats = (body['features'] as List?) ?? const [];
    return feats.map((f) {
      final m = Map<String, dynamic>.from(f as Map);
      final props = Map<String, dynamic>.from(m['properties'] as Map? ?? {});
      final geom = Map<String, dynamic>.from(m['geometry'] as Map? ?? {});
      final coords = (geom['coordinates'] as List?) ?? const [];
      final name = (props['name'] ?? '').toString().trim();
      final parts = <String>[
        if ((props['housenumber'] ?? '').toString().isNotEmpty)
          props['housenumber'].toString(),
        if ((props['street'] ?? '').toString().isNotEmpty)
          props['street'].toString(),
        if ((props['district'] ?? '').toString().isNotEmpty)
          props['district'].toString(),
        if ((props['city'] ?? '').toString().isNotEmpty)
          props['city'].toString(),
        if ((props['state'] ?? '').toString().isNotEmpty)
          props['state'].toString(),
        if ((props['postcode'] ?? '').toString().isNotEmpty)
          props['postcode'].toString(),
      ];
      return PlaceCandidate(
        name: name.isEmpty ? parts.join(', ') : name,
        address: parts.join(', '),
        lat: coords.length == 2 ? (coords[1] as num).toDouble() : null,
        lng: coords.length == 2 ? (coords[0] as num).toDouble() : null,
        source: 'photon',
      );
    }).toList();
  }

  static Future<List<PlaceCandidate>> _osmSearch(
    String q, {
    double? lat,
    double? lng,
    int limit = 8,
    bool bounded = false,
  }) async {
    final params = <String, String>{
      'format': 'jsonv2',
      'q': q,
      'limit': '$limit',
      'accept-language': 'en,zh',
      'addressdetails': '1',
    };
    if (lat != null && lng != null) {
      final span = bounded ? 0.18 : 0.5; // ~20km near the user, else ~55km
      params['viewbox'] =
          '${lng - span},${lat + span},${lng + span},${lat - span}';
      params['bounded'] = bounded ? '1' : '0';
    }
    final uri = Uri.parse('https://nominatim.openstreetmap.org/search')
        .replace(queryParameters: params);
    final resp = await http.get(uri, headers: const {
      'User-Agent': _ua,
      'Accept': 'application/json',
    }).timeout(const Duration(seconds: 10));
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
        source: bounded ? 'osm-near' : 'osm',
      );
    }).toList();
  }

  /// Overpass: named POIs around the user. The only source that reliably
  /// returns mall branches such as "Sushiro @ 1 Utama".
  static Future<List<PlaceCandidate>> _overpassSearch(
    String q, {
    double? lat,
    double? lng,
    int radiusM = 12000,
  }) async {
    if (lat == null || lng == null) return const [];
    final safe = q.replaceAll(RegExp(r'["\\]'), ' ').trim();
    if (safe.isEmpty) return const [];
    final data = '[out:json][timeout:20];'
        '('
        'node[name~"$safe",i](around:$radiusM,$lat,$lng);'
        'way[name~"$safe",i](around:$radiusM,$lat,$lng);'
        'node[brand~"$safe",i](around:$radiusM,$lat,$lng);'
        'way[brand~"$safe",i](around:$radiusM,$lat,$lng);'
        ');'
        'out center 40;';
    // Two public endpoints: one is often throttled or unreachable on mobile
    // networks while the other still answers.
    http.Response? resp;
    for (final url in const [
      'https://overpass-api.de/api/interpreter',
      'https://overpass.kumi.systems/api/interpreter',
    ]) {
      try {
        final r = await http.post(
          Uri.parse(url),
          headers: const {
            'User-Agent': _ua,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: {'data': data},
        ).timeout(const Duration(seconds: 15));
        if (r.statusCode == 200) {
          resp = r;
          break;
        }
      } catch (_) {
        // try the next endpoint
      }
    }
    // Both endpoints unreachable: report it instead of pretending "0 POIs".
    if (resp == null) throw TimeoutException('overpass unreachable');
    final body = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final els = (body['elements'] as List?) ?? const [];
    return els.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      final tags = Map<String, dynamic>.from(m['tags'] as Map? ?? {});
      final center = Map<String, dynamic>.from(m['center'] as Map? ?? {});
      final name = (tags['name'] ?? tags['brand'] ?? q).toString();
      final parts = <String>[
        if ((tags['addr:housenumber'] ?? '').toString().isNotEmpty)
          tags['addr:housenumber'].toString(),
        if ((tags['addr:street'] ?? '').toString().isNotEmpty)
          tags['addr:street'].toString(),
        if ((tags['addr:suburb'] ?? '').toString().isNotEmpty)
          tags['addr:suburb'].toString(),
        if ((tags['addr:city'] ?? '').toString().isNotEmpty)
          tags['addr:city'].toString(),
        if ((tags['addr:postcode'] ?? '').toString().isNotEmpty)
          tags['addr:postcode'].toString(),
      ];
      return PlaceCandidate(
        name: name,
        address: parts.isEmpty ? name : parts.join(', '),
        lat: (m['lat'] as num?)?.toDouble() ?? (center['lat'] as num?)?.toDouble(),
        lng: (m['lon'] as num?)?.toDouble() ?? (center['lon'] as num?)?.toDouble(),
        source: 'overpass',
      );
    }).toList();
  }

  static List<PlaceCandidate> _dedupe(List<PlaceCandidate> list) {
    final out = <PlaceCandidate>[];
    for (final c in list) {
      final dup = out.any((o) =>
          o.name.toLowerCase() == c.name.toLowerCase() &&
          (o.lat == null || c.lat == null || _approxSame(o, c)));
      if (!dup) out.add(c);
    }
    return out;
  }

  static bool _approxSame(PlaceCandidate a, PlaceCandidate b) {
    final d = Geolocator.distanceBetween(
        a.lat!, a.lng!, b.lat!, b.lng!);
    return d < 300; // metres
  }

  static bool _nameHasBrand(PlaceCandidate c, String brand) {
    if (brand.length < 3) return false;
    final b = brand.toLowerCase();
    final first = b.split(' ').first;
    return c.name.toLowerCase().contains(first);
  }

  static List<PlaceCandidate> _sortByRelevance(
      List<PlaceCandidate> list, String brand, double? lat, double? lng) {
    final sorted = _sortByDistance(list, lat, lng);
    final hit = sorted.where((c) => _nameHasBrand(c, brand)).toList();
    final rest = sorted.where((c) => !_nameHasBrand(c, brand)).toList();
    return [...hit, ...rest];
  }

  static List<PlaceCandidate> _sortByDistance(
      List<PlaceCandidate> list, double? lat, double? lng) {
    if (lat == null || lng == null) return list;
    final out = list
        .map((c) => c.withDistance(c.lat == null || c.lng == null
            ? null
            : Geolocator.distanceBetween(lat, lng, c.lat!, c.lng!) / 1000))
        .toList();
    final withD = out.where((c) => c.distanceKm != null).toList()
      ..sort((a, b) => a.distanceKm!.compareTo(b.distanceKm!));
    final withoutD = out.where((c) => c.distanceKm == null).toList();
    return [...withD, ...withoutD];
  }
}
