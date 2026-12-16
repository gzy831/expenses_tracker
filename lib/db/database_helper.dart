import 'package:sqflite/sqflite.dart';

/// Thin SQLite wrapper. Holds the schema and raw queries; business logic
/// lives in [ExpenseRepository].
class DatabaseHelper {
  DatabaseHelper._();
  static final DatabaseHelper instance = DatabaseHelper._();

  static const int _version = 8;

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _init();
    return _db!;
  }

  Future<Database> _init() async {
    final dir = await getDatabasesPath();
    final path = '$dir/expense_tracker.db';
    return openDatabase(
      path,
      version: _version,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE expenses (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            amount REAL NOT NULL,
            merchant TEXT NOT NULL DEFAULT '',
            category TEXT NOT NULL DEFAULT '其他',
            sub_category TEXT NOT NULL DEFAULT '',
            note TEXT NOT NULL DEFAULT '',
            source_pkg TEXT,
            raw_text TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER,
            payment_method TEXT NOT NULL DEFAULT '其他',
            location TEXT NOT NULL DEFAULT '',
            shop TEXT NOT NULL DEFAULT '',
            location_lat REAL,
            location_lng REAL,
            payer TEXT NOT NULL DEFAULT '',
            participants TEXT NOT NULL DEFAULT '[]',
            payer_participates INTEGER NOT NULL DEFAULT 1,
            splits TEXT NOT NULL DEFAULT '[]',
            currency TEXT NOT NULL DEFAULT 'RM',
            currency_amount REAL,
            fx_rate REAL,
            kind TEXT NOT NULL DEFAULT 'expense',
            counterparty TEXT NOT NULL DEFAULT '',
            from_account TEXT NOT NULL DEFAULT '',
            to_account TEXT NOT NULL DEFAULT '',
            settle_scope TEXT NOT NULL DEFAULT '',
            place_enabled INTEGER NOT NULL DEFAULT 1
          )
        ''');
        await db.execute(
            'CREATE INDEX idx_expenses_created ON expenses(created_at)');
        await db.execute(
            'CREATE INDEX idx_expenses_kind ON expenses(kind)');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          const cols = [
            'payment_method TEXT NOT NULL DEFAULT \'其他\'',
            'location TEXT NOT NULL DEFAULT \'\'',
            'location_lat REAL',
            'location_lng REAL',
            'payer TEXT NOT NULL DEFAULT \'\'',
            'participants TEXT NOT NULL DEFAULT \'[]\'',
            'currency TEXT NOT NULL DEFAULT \'RM\'',
            'currency_amount REAL',
            'fx_rate REAL',
          ];
          for (final c in cols) {
            await db.execute('ALTER TABLE expenses ADD COLUMN $c');
          }
        }
        if (oldVersion < 3) {
          const cols = [
            'sub_category TEXT NOT NULL DEFAULT \'\'',
            'splits TEXT NOT NULL DEFAULT \'[]\'',
          ];
          for (final c in cols) {
            await db.execute('ALTER TABLE expenses ADD COLUMN $c');
          }
          // 生活 was renamed to 日常 in v3; keep existing rows valid.
          await db.rawUpdate(
              "UPDATE expenses SET category = '日常' WHERE category = '生活'");
        }
        if (oldVersion < 4) {
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN shop TEXT NOT NULL DEFAULT ''");
        }
        if (oldVersion < 5) {
          // Record type + transfer counterparty. Existing rows become 支出.
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN kind TEXT NOT NULL DEFAULT 'expense'");
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN counterparty TEXT NOT NULL DEFAULT ''");
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_expenses_kind ON expenses(kind)');
        }
        if (oldVersion < 6) {
          // Whether the payer also shares the bill. Existing rows predate the
          // toggle, so default to participating (1) to keep old debt splits.
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN payer_participates INTEGER NOT NULL DEFAULT 1");
        }
        if (oldVersion < 7) {
          // Account-to-account transfers (from/to) and the scope a personal
          // settlement is applied to. Old rows have neither, which keeps every
          // existing record meaning exactly what it meant before.
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN from_account TEXT NOT NULL DEFAULT ''");
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN to_account TEXT NOT NULL DEFAULT ''");
          await db.execute(
              "ALTER TABLE expenses ADD COLUMN settle_scope TEXT NOT NULL DEFAULT ''");
        }
        if (oldVersion < 8) {
          // 「记录地址」开关. Old rows never had the choice, so they keep the
          // address they already hold.
          await db.execute(
              'ALTER TABLE expenses ADD COLUMN place_enabled INTEGER NOT NULL DEFAULT 1');
        }
      },
    );
  }

  Future<List<Map<String, Object?>>> query(String sql,
      [List<Object?>? args]) async {
    final db = await database;
    return db.rawQuery(sql, args);
  }

  Future<int> insert(Map<String, Object?> map) async {
    final db = await database;
    return db.insert('expenses', map);
  }

  Future<int> update(Map<String, Object?> map) async {
    final db = await database;
    return db.update('expenses', map,
        where: 'id = ?', whereArgs: [map['id']]);
  }

  Future<int> delete(int id) async {
    final db = await database;
    return db.delete('expenses', where: 'id = ?', whereArgs: [id]);
  }

  /// Replaces every row of [table] with [rows] in one transaction. Used by the
  /// cloud restore: the snapshot carries whole ids, so a clean replace keeps
  /// the restored data identical to what was backed up.
  Future<void> replaceAll(
      String table, List<Map<String, Object?>> rows) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(table);
      for (final r in rows) {
        await txn.insert(table, r);
      }
    });
  }
}
