import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import 'settings_store.dart';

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

  /// True when every hit is outside the nearby ring, so the sheet can say so
  /// instead of silently showing a different city.
  final bool farOnly;

  const PlaceSearch({
    this.places = const [],
    this.error = '',
    this.stats = '',
    this.farOnly = false,
  });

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

  /// SHA-1 of this build's signing certificate (uppercase, no colons), sent as
  /// X-Android-Cert so a Places key restricted to the Android app is accepted.
  static String? _signingSha1;

  static Future<String> signingSha1() async {
    final cached = _signingSha1;
    if (cached != null) return cached;
    try {
      final v = await _channel.invokeMethod<String>('signingSha1') ?? '';
      _signingSha1 = v;
      return v;
    } catch (_) {
      return '';
    }
  }

  static bool get hasLastPosition => _lastLat != null && _lastLng != null;

  /// Last cached position, reused as the distance bias when a fresh fix is not
  /// worth waiting for (notification path, quick searches).
  static (double?, double?) get lastPosition => (_lastLat, _lastLng);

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
    void Function(PlaceSearch partial)? onPartial,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const PlaceSearch(error: '搜索词为空');
    lat ??= _lastLat;
    lng ??= _lastLng;

    final tokens = q.split(RegExp(r'\s+'));
    final brand = tokens.first;
    final area = tokens.length > 1 ? tokens.sublist(1).join(' ') : '';

    final stats = <String>[];
    final errors = <String>[];

    var google = const <PlaceCandidate>[];
    var native = const <PlaceCandidate>[];
    var photonText = const <PlaceCandidate>[];
    var photonBrand = const <PlaceCandidate>[];
    var osmNear = const <PlaceCandidate>[];
    var osmFar = const <PlaceCandidate>[];
    var poi = const <PlaceCandidate>[];

    /// Current picture of the search. Called after every source so the sheet can
    /// render at 1-2s instead of waiting for the slowest (Overpass) source.
    PlaceSearch build() {
      var merged = _dedupe([
        ...google,
        ...native,
        ...photonText,
        ...photonBrand,
        ...osmNear,
        ...osmFar,
        ...poi,
      ]);
      merged = _sortByRelevance(merged, brand, lat, lng);

      var far = false;
      if (lat != null && lng != null && merged.isNotEmpty) {
        final near = merged
            .where((c) => (c.distanceKm ?? double.infinity) <= 60)
            .toList();
        if (near.isNotEmpty) {
          far = merged.length != near.length;
          merged = near;
        } else {
          far = true;
        }
      }
      if (merged.length > limit) merged = merged.sublist(0, limit);

      final stat = stats.join(' · ');
      return PlaceSearch(
        places: merged,
        farOnly: far,
        error: merged.isEmpty
            ? '没有结果（$stat）。可以换个词，例如「$brand${area.isEmpty ? '' : ' $area'}」。'
            : far
                ? '附近 60km 内没有匹配，下面是较远的结果（$stat）'
                : '',
        stats: stat,
      );
    }

    var lastEmit = 0;
    void emit() {
      final cb = onPartial;
      if (cb == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - lastEmit < 120) return;
      lastEmit = now;
      try {
        cb(build());
      } catch (_) {}
    }

    final placesKey = await SettingsStore.getPlacesKey();
    if (placesKey.isNotEmpty) {
      google = await _googlePlaces(q,
          key: placesKey, lat: lat, lng: lng, stats: stats, errors: errors);
      emit();
    }

    Future<void> timed(String label, Future<List<PlaceCandidate>> call,
        void Function(List<PlaceCandidate>) keep) async {
      try {
        final list = await call;
        keep(list);
        stats.add('$label ${list.length}');
        if (list.isEmpty) errors.add('$label 无结果');
      } catch (e) {
        final why = _shortError(e);
        stats.add('$label 失败($why)');
        errors.add('$label 失败($why)');
      }
      emit();
    }

    final jobs = <Future<void>>[
      () async {
        try {
          native = await _nativeSearch(q, lat, lng);
          stats.add('系统 ${native.length}');
        } catch (_) {
          stats.add('系统 失败');
        }
        emit();
      }(),
      timed('Photon', _photonSearch(q, lat: lat, lng: lng, limit: limit),
          (l) => photonText = l),
      timed(
          'OSM(附近)',
          _osmSearch(q, lat: lat, lng: lng, limit: limit, bounded: true),
          (l) => osmNear = l),
      timed('OSM',
          _osmSearch(q, lat: lat, lng: lng, limit: limit, bounded: false),
          (l) => osmFar = l),
      if (lat != null && lng != null)
        timed('Overpass', _overpassSearch(brand, lat: lat, lng: lng),
            (l) => poi = l),
    ];
    if (area.isNotEmpty) {
      jobs.add(timed('Photon(店名)',
          _photonSearch(brand, lat: lat, lng: lng, limit: limit),
          (l) => photonBrand = l));
    } else {
      photonBrand = photonText;
    }

    await Future.wait(jobs);
    if (lat == null || lng == null) {
      errors.add('没有当前位置，无法按距离排序');
    }

    final result = build();
    final cb = onPartial;
    if (cb != null) {
      try {
        cb(result);
      } catch (_) {}
    }
    return result;
  }

  /// Navigate with the user's preference (设置 → 默认导航 App). 'ask' hands the
  /// geo: intent to Android, which shows the Open-with sheet and remembers the
  /// choice once the user taps 始终.
  static Future<bool> navigate({
    String? query,
    double? lat,
    double? lng,
  }) async {
    final pref = await SettingsStore.getMapApp();
    return openMap(query: query, lat: lat, lng: lng, app: pref);
  }

  /// Opens a place in Google Maps or Waze. Works with coordinates when we have
  /// them, otherwise with the address text; no API key or SDK involved.
  static Future<bool> openMap({
    String? query,
    double? lat,
    double? lng,
    String app = 'google',
  }) async {
    try {
      final r = await _channel.invokeMethod<bool>('openMap', {
        'query': query ?? '',
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        'app': app,
      });
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Role of each source for the sheet footer, e.g. "Scopus 3 · Photon 0".
  static Future<PlaceSearch> searchNearbyPlaces(
    String query, {
    double? lat,
    double? lng,
    int limit = 12,
  }) => searchPlaces(query, lat: lat, lng: lng, limit: limit);

  /// Google Places API (New) Text Search. Free tier is per SKU, so personal
  /// usage stays at $0; the key only needs the Places API enabled and should be
  /// restricted to this app's package + signing certificate.
  static Future<List<PlaceCandidate>> _googlePlaces(
    String q, {
    required String key,
    double? lat,
    double? lng,
    required List<String> stats,
    required List<String> errors,
  }) async {
    try {
      final body = <String, dynamic>{
        'textQuery': q,
        'maxResultCount': 10,
        'languageCode': 'en',
        if (lat != null && lng != null)
          'locationBias': {
            'circle': {
              'center': {'latitude': lat, 'longitude': lng},
              'radius': 20000.0,
            }
          },
      };
      final cert = await signingSha1();
      final resp = await http
          .post(
            Uri.parse('https://places.googleapis.com/v1/places:searchText'),
            headers: {
              'Content-Type': 'application/json',
              'X-Goog-Api-Key': key,
              // Required when the key is restricted to this Android app.
              if (cert.isNotEmpty) 'X-Android-Package': 'com.yugan.expense_tracker',
              if (cert.isNotEmpty) 'X-Android-Cert': cert,
              'X-Goog-FieldMask':
                  'places.displayName,places.formattedAddress,places.location',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        stats.add('Google 失败(HTTP ${resp.statusCode})');
        errors.add('Google 失败(HTTP ${resp.statusCode})');
        return const [];
      }
      final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final list = ((data['places'] as List?) ?? const []).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        final name = Map<String, dynamic>.from(m['displayName'] as Map? ?? {});
        final loc = Map<String, dynamic>.from(m['location'] as Map? ?? {});
        return PlaceCandidate(
          name: (name['text'] ?? '').toString(),
          address: (m['formattedAddress'] ?? '').toString(),
          lat: (loc['latitude'] as num?)?.toDouble(),
          lng: (loc['longitude'] as num?)?.toDouble(),
          source: 'google',
        );
      }).toList();
      stats.add('Google ${list.length}');
      if (list.isEmpty) errors.add('Google 无结果');
      return list;
    } catch (e) {
      final why = _shortError(e);
      stats.add('Google 失败($why)');
      errors.add('Google 失败($why)');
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
    final data = '[out:json][timeout:25];'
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
      'https://overpass.private.coffee/api/interpreter',
    ]) {
      try {
        final r = await http.post(
          Uri.parse(url),
          headers: const {
            'User-Agent': _ua,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: {'data': data},
        ).timeout(const Duration(seconds: 10));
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
