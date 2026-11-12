import 'package:geolocator/geolocator.dart';

/// Fetches the device's live location (lat/lng).
///
/// Reverse-geocoding was intentionally left out to avoid the extra plugin's
/// compileSdk requirement; callers show the coordinates and let the user type
/// a friendly address if needed.
class LocationService {
  LocationService._();

  /// Returns (lat, lng). Both are null when the user denies permission, the
  /// service is off, or the lookup fails.
  static Future<(double?, double?)> getCurrent() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return (null, null);
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return (null, null);
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
      return (pos.latitude, pos.longitude);
    } catch (_) {
      return (null, null);
    }
  }
}
