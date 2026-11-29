import 'dart:convert';
import 'dart:typed_data';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:shared_preferences/shared_preferences.dart';

import '../db/database_helper.dart';

/// One row in the cloud backup list shown to the user.
class CloudBackup {
  final String id;
  final String name;
  final DateTime created;
  final int? size;

  const CloudBackup({
    required this.id,
    required this.name,
    required this.created,
    this.size,
  });
}

/// Backs up the whole local dataset to Google Drive and restores it back.
///
/// The file lives in Drive's hidden "app data" folder, so it never shows up in
/// the user's own Drive listing and only this app can read it.
class CloudBackupService {
  CloudBackupService._();

  static const String _scopeDriveAppData =
      'https://www.googleapis.com/auth/drive.appdata';
  static const String _folder = 'appDataFolder';
  static const String _prefix = 'expense_backup_';
  static const int _keepCount = 5;

  static final GoogleSignIn _signIn =
      GoogleSignIn(scopes: const [_scopeDriveAppData]);

  /// Currently signed-in Google account, or null.
  static Future<GoogleSignInAccount?> currentAccount() async {
    try {
      return await _signIn.signInSilently();
    } catch (_) {
      return null;
    }
  }

  /// Prompts the Google account picker. Returns the account, or null when the
  /// user dismissed the sheet.
  static Future<GoogleSignInAccount?> signIn() async {
    final current = await _signIn.signInSilently();
    if (current != null) return current;
    return _signIn.signIn();
  }

  static Future<void> signOut() => _signIn.signOut();

  static Future<drive.DriveApi> _api() async {
    final account = await currentAccount() ?? await _signIn.signIn();
    if (account == null) {
      throw StateError('未登录 Google 账号');
    }
    final client = await _signIn.authenticatedClient();
    if (client == null) {
      throw StateError('Google 授权失败，请重新登录');
    }
    return drive.DriveApi(client);
  }

  // ---- Snapshot ----------------------------------------------------------

  /// Serialises every expense row plus all app preferences into one JSON text.
  static Future<Map<String, dynamic>> buildSnapshot() async {
    final rows = await DatabaseHelper.instance.query('SELECT * FROM expenses');
    final sp = await SharedPreferences.getInstance();
    final prefs = <String, dynamic>{};
    for (final k in sp.getKeys()) {
      prefs[k] = sp.get(k);
    }
    return {
      'schema': 1,
      'app': 'expense_tracker',
      'created_at': DateTime.now().toIso8601String(),
      'expenses': rows,
      'prefs': prefs,
    };
  }

  static String snapshotName(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '$_prefix${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.json';
  }

  // ---- Upload -------------------------------------------------------------

  /// Uploads a fresh snapshot and prunes old ones. Returns the created file.
  static Future<CloudBackup> upload() async {
    final api = await _api();
    final snapshot = await buildSnapshot();
    final bytes = utf8.encode(jsonEncode(snapshot));
    final name = snapshotName(DateTime.now());

    final file = drive.File()
      ..name = name
      ..parents = [_folder]
      ..mimeType = 'application/json';

    final created = await api.files.create(
      file,
      uploadMedia: drive.Media(Stream<List<int>>.value(bytes), bytes.length),
    );

    await _prune(api);
    return CloudBackup(
      id: created.id ?? '',
      name: created.name ?? name,
      created: DateTime.tryParse(created.createdTime?.toIso8601String() ?? '') ??
          DateTime.now(),
      size: bytes.length,
    );
  }

  /// Keeps only the newest [_keepCount] backups so the folder never grows
  /// without bound.
  static Future<void> _prune(drive.DriveApi api) async {
    final files = await _listDriver(api, pageSize: 100);
    if (files.length <= _keepCount) return;
    for (final f in files.skip(_keepCount)) {
      if (f.id == null) continue;
      try {
        await api.files.delete(f.id!);
      } catch (_) {
        // A stale file that cannot be removed must not fail the backup.
      }
    }
  }

  static Future<List<drive.File>> _listDriver(drive.DriveApi api,
      {int pageSize = 20}) async {
    // No `q` filter: querying by name inside appDataFolder is not reliably
    // supported, so the name prefix is applied here instead.
    final list = await api.files.list(
      spaces: _folder,
      pageSize: pageSize,
      orderBy: 'createdTime desc',
      $fields: 'files(id,name,createdTime,size)',
    );
    final all = list.files ?? const <drive.File>[];
    return all.where((f) => (f.name ?? '').startsWith(_prefix)).toList();
  }

  /// Newest first.
  static Future<List<CloudBackup>> list() async {
    final api = await _api();
    final files = await _listDriver(api);
    return files
        .map((f) => CloudBackup(
              id: f.id ?? '',
              name: f.name ?? '',
              created: f.createdTime ?? DateTime.now(),
              size: f.size == null ? null : int.tryParse(f.size!),
            ))
        .where((b) => b.id.isNotEmpty)
        .toList();
  }

  /// Downloads the payload of [backupId].
  static Future<Map<String, dynamic>> download(String backupId) async {
    final api = await _api();
    final media = await api.files.get(
      backupId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    ) as drive.Media;
    final chunks = await media.stream.toList();
    final builder = BytesBuilder(copy: false);
    for (final c in chunks) {
      builder.add(c);
    }
    final decoded = jsonDecode(utf8.decode(builder.takeBytes()));
    if (decoded is! Map<String, dynamic>) {
      throw StateError('备份文件格式不正确');
    }
    return decoded;
  }

  // ---- Restore ------------------------------------------------------------

  /// Writes [snapshot] over the local database and preferences.
  ///
  /// Callers must warn the user first: the current data is replaced wholesale.
  /// Returns the number of restored expense rows.
  static Future<int> restore(Map<String, dynamic> snapshot) async {
    final rawRows = snapshot['expenses'];
    final rows = <Map<String, Object?>>[];
    if (rawRows is List) {
      for (final r in rawRows) {
        if (r is Map) rows.add(Map<String, Object?>.from(r));
      }
    }

    await DatabaseHelper.instance.replaceAll('expenses', rows);

    final prefs = snapshot['prefs'];
    if (prefs is Map) {
      final sp = await SharedPreferences.getInstance();
      await sp.clear();
      for (final entry in prefs.entries) {
        final k = entry.key.toString();
        final v = entry.value;
        if (v is bool) {
          await sp.setBool(k, v);
        } else if (v is int) {
          await sp.setInt(k, v);
        } else if (v is double) {
          await sp.setDouble(k, v);
        } else if (v is String) {
          await sp.setString(k, v);
        } else if (v is List) {
          await sp.setStringList(k, v.map((e) => e.toString()).toList());
        }
      }
    }
    return rows.length;
  }
}
