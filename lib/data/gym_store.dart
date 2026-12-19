import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../core/branding.dart' show setCustomGymLogoBase64;
import '../services/qr_attendance_service.dart';

final gymStoreProvider = Provider<GymStore>(
  (ref) => throw UnimplementedError(),
);
final sessionProvider = StateProvider<Session?>((ref) => null);
final refreshProvider = StateProvider<int>((ref) => 0);
final attendanceScanTriggerProvider = StateProvider<bool>((ref) => false);

class Session {
  const Session({
    required this.id,
    required this.name,
    required this.role,
    this.cloudUid,
  });
  final int id;
  final String name;
  final String role;
  final String? cloudUid;
  bool get isAdmin => role == 'ADMIN';
}

const gymPulsePackages = <String, Map<String, int>>{
  'Growth': {'monthly': 499, 'yearly': 4990, 'members': 500, 'staff': 5},
  'Studio': {'monthly': 1999, 'yearly': 19990, 'members': 1500, 'staff': 15},
};

/// Pending balance in minor units (paise) for a member row joined with its plan.
int membershipCycleTotalMinor(Map<String, Object?> values) {
  final price = (values['price_minor'] as num?)?.toInt() ?? 0;
  final admission = (values['admission_minor'] as num?)?.toInt() ?? 0;
  final discountMinor = (values['discount_minor'] as num?)?.toInt() ?? 0;
  final discountPercent = (values['discount_percent'] as num?)?.toDouble() ?? 0;
  final base = price + admission;
  if (discountMinor > 0) return (base - discountMinor).clamp(0, base).toInt();
  return (base * (100 - discountPercent) / 100).round();
}

int memberPendingBalance(Map<String, Object?> m) {
  final total = membershipCycleTotalMinor(m);
  final dueDate = (m['due_date'] as String? ?? '').trim();
  final paidThrough = (m['paid_through'] as String? ?? '').trim();
  final today = DateTime.now().toIso8601String().substring(0, 10);
  if (paidThrough.isNotEmpty &&
      paidThrough == dueDate &&
      dueDate.compareTo(today) > 0) {
    return 0;
  }
  final paid = (m['paid_in_period'] as num?)?.toInt() ?? 0;
  final balance = total - paid;
  return balance > 0 ? balance : 0;
}

class GymStore {
  GymStore._(this.db, this.prefs, this._directory, this.tenantId);
  Database db;
  final SharedPreferences prefs;
  final String _directory;
  String tenantId;
  static const _uuid = Uuid();
  static const _pinIterations = 260000;
  static const defaultTrainingSessionLabels = <String, String>{
    'AM': 'AM Â· Morning',
    'PM': 'PM Â· Evening',
    'Full day': 'Full day',
  };
  String get _rememberedSessionKey => 'auth.remembered_session.$tenantId';
  static const cloudTables = <String>[
    'gym_profile',
    'plans',
    'members',
    'payments',
    'membership_history',
    'attendance',
    'reminder_rules',
    'settings',
  ];
  static const _primaryKeys = <String, String>{
    'gym_profile': 'id',
    'users': 'id',
    'plans': 'id',
    'members': 'id',
    'payments': 'id',
    'membership_history': 'id',
    'attendance': 'id',
    'reminder_rules': 'id',
    'notification_log': 'id',
    'settings': 'key',
  };

  int newCloudSafeId() {
    // Random.nextInt is limited to values up to 2^32. Build a 52-bit ID
    // from two independently generated 26-bit chunks so IDs remain well
    // within Firestore's signed 64-bit integer range.
    final random = Random.secure();
    final high = random.nextInt(1 << 26);
    final low = random.nextInt(1 << 26);
    return ((high << 26) | low) + 1;
  }

  static Future<GymStore> open({String? tenantId}) async {
    final directory = kIsWeb
        ? ''
        : (await getApplicationDocumentsDirectory()).path;
    final prefs = await SharedPreferences.getInstance();
    final activeTenant =
        tenantId ?? prefs.getString('workspace.activeTenant') ?? 'local';
    final trialKey = 'trial.started.$activeTenant';
    await prefs.setString(
      trialKey,
      prefs.getString(trialKey) ?? DateTime.now().toUtc().toIso8601String(),
    );
    final packageKey = 'package.selected.$activeTenant';
    if (prefs.getString(packageKey) == null ||
        prefs.getString(packageKey) == 'Starter') {
      await prefs.setString(packageKey, 'Growth');
    }
    final database = await openDatabase(
      _databasePath(directory, activeTenant),
      version: 11,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        if (!kIsWeb) {
          await db.execute('PRAGMA journal_mode = WAL');
          await db.execute('PRAGMA busy_timeout = 5000');
        }
      },
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
    );
    final store = GymStore._(database, prefs, directory, activeTenant);
    setCustomGymLogoBase64(await store.setting('gym.logo_image.v1', ''));
    return store;
  }

  static String _databasePath(String directory, String tenantId) {
    if (kIsWeb) {
      if (tenantId == 'local') return 'gympulse.db';
      final safeId = base64Url
          .encode(utf8.encode(tenantId))
          .replaceAll('=', '');
      return 'gympulse_tenant_$safeId.db';
    }
    if (tenantId == 'local') return p.join(directory, 'gympulse.db');
    final safeId = base64Url.encode(utf8.encode(tenantId)).replaceAll('=', '');
    return p.join(directory, 'gympulse_tenant_$safeId.db');
  }

  /// Keep the successful local/cloud profile selection across app restarts.
  /// PINs and passwords are deliberately never persisted here.
  Future<void> rememberSession(Session session) async {
    await prefs.setString(
      _rememberedSessionKey,
      jsonEncode({
        'workspaceId': tenantId,
        'id': session.id,
        'name': session.name,
        'role': session.role,
        'cloudUid': session.cloudUid,
      }),
    );
  }

  /// Restore only if the local account still exists and is enabled.
  Future<Session?> restoreRememberedSession() async {
    final raw = prefs.getString(_rememberedSessionKey);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> ||
          decoded['workspaceId'] != tenantId) {
        await prefs.remove(_rememberedSessionKey);
        return null;
      }
      final id = decoded['id'];
      if (id is! int) {
        await prefs.remove(_rememberedSessionKey);
        return null;
      }
      final rows = await db.query(
        'users',
        columns: ['id', 'name', 'role', 'enabled', 'cloud_uid'],
        where: 'id=? AND enabled=1',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) {
        await prefs.remove(_rememberedSessionKey);
        return null;
      }
      final user = rows.first;
      final role = user['role'] as String;
      if (decoded['role'] != role) {
        await prefs.remove(_rememberedSessionKey);
        return null;
      }
      final localUid = (user['cloud_uid'] as String? ?? '').trim();
      final savedUid = (decoded['cloudUid'] as String? ?? '').trim();
      if (localUid.isNotEmpty && savedUid.isNotEmpty && localUid != savedUid) {
        await prefs.remove(_rememberedSessionKey);
        return null;
      }
      return Session(
        id: id,
        name: user['name'] as String,
        role: role,
        cloudUid: localUid.isNotEmpty
            ? localUid
            : (savedUid.isEmpty ? null : savedUid),
      );
    } catch (_) {
      await prefs.remove(_rememberedSessionKey);
      return null;
    }
  }

  Future<void> clearRememberedSession() async {
    await prefs.remove(_rememberedSessionKey);
  }

  static Future<void> _upgradeSchema(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) await _createMemberAccounts(database);
    if (oldVersion < 3) {
      await database.execute('DROP TABLE IF EXISTS member_accounts');
    }
    if (oldVersion < 4) await _createSyncSchema(database);
    if (oldVersion < 5) {
      await database.execute(
        "ALTER TABLE users ADD COLUMN email TEXT NOT NULL DEFAULT ''",
      );
      await database.execute(
        "ALTER TABLE users ADD COLUMN cloud_uid TEXT NOT NULL DEFAULT ''",
      );
    }
    if (oldVersion < 6) {
      await database.execute(
        "ALTER TABLE members ADD COLUMN photo_url TEXT NOT NULL DEFAULT ''",
      );
    }
    if (oldVersion < 7) {
      for (final statement in [
        "ALTER TABLE attendance ADD COLUMN handled_by TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE attendance ADD COLUMN handled_by_role TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE attendance ADD COLUMN status TEXT NOT NULL DEFAULT 'PRESENT'",
      ]) {
        try {
          await database.execute(statement);
        } catch (_) {
          // Older installations may already have received an individual field.
        }
      }
    }
    if (oldVersion < 8) {
      for (final statement in [
        "ALTER TABLE gym_profile ADD COLUMN gym_id TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE members ADD COLUMN training_session TEXT NOT NULL DEFAULT 'Full day'",
      ]) {
        try {
          await database.execute(statement);
        } catch (_) {
          // Continue when a partially upgraded install already has the field.
        }
      }
    }
    if (oldVersion < 9) {
      try {
        await database.execute(
          'ALTER TABLE members ADD COLUMN admission_minor INTEGER NOT NULL DEFAULT -1',
        );
      } catch (_) {
        // Column may already exist on partially upgraded installs.
      }
    }
    if (oldVersion < 10) {
      await database.execute(
        '''CREATE TABLE IF NOT EXISTS staff_attendance(id INTEGER PRIMARY KEY,staff_id INTEGER NOT NULL,staff_name TEXT NOT NULL,staff_code TEXT NOT NULL DEFAULT '',check_in TEXT NOT NULL,check_out TEXT NOT NULL DEFAULT '',status TEXT NOT NULL DEFAULT 'CHECKED_IN')''',
      );
    }
    if (oldVersion < 11) {
      try {
        await database.execute(
          'ALTER TABLE members ADD COLUMN discount_minor INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {
        // Column may already exist on a partially upgraded install.
      }
    }
  }

  Future<void> switchTenant(
    String nextTenantId, {
    bool mergeCurrentWorkspace = false,
  }) async {
    var sourceRows = <String, List<Map<String, Object?>>>{};
    if (mergeCurrentWorkspace && nextTenantId != tenantId) {
      sourceRows = await _readCloudRows(db);
    } else if (mergeCurrentWorkspace &&
        nextTenantId == tenantId &&
        nextTenantId != 'local') {
      final currentRows = await _readCloudRows(db);
      final hasBusinessRows = [
        'members',
        'payments',
        'attendance',
        'membership_history',
      ].any((collection) => currentRows[collection]?.isNotEmpty == true);
      final legacyWorkspaceTenant = prefs.getString(
        'firebase.billing.tenant.local',
      );
      if (!hasBusinessRows &&
          (legacyWorkspaceTenant == null ||
              legacyWorkspaceTenant == nextTenantId)) {
        sourceRows = await _readLegacyLocalWorkspaceRows();
      }
    }
    if (nextTenantId != tenantId) {
      await db.close();
      db = await openDatabase(
        _databasePath(_directory, nextTenantId),
        version: 11,
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON');
          await database.execute('PRAGMA journal_mode = WAL');
          await database.execute('PRAGMA busy_timeout = 5000');
        },
        onCreate: _createSchema,
        onUpgrade: _upgradeSchema,
      );
      tenantId = nextTenantId;
      await prefs.setString('workspace.activeTenant', nextTenantId);
    }
    if (nextTenantId != 'local') {
      await prefs.setBool('workspace.initialized', true);
    }
    if (sourceRows.isNotEmpty) await _mergeCloudRows(sourceRows);
    final packageKey = 'package.selected.$nextTenantId';
    if (prefs.getString(packageKey) == null ||
        prefs.getString(packageKey) == 'Starter') {
      await prefs.setString(packageKey, 'Growth');
    }
    final trialKey = 'trial.started.$nextTenantId';
    await prefs.setString(
      trialKey,
      prefs.getString(trialKey) ?? DateTime.now().toUtc().toIso8601String(),
    );
    setCustomGymLogoBase64(await setting('gym.logo_image.v1', ''));
  }

  Future<Map<String, List<Map<String, Object?>>>> _readCloudRows(
    Database source,
  ) async {
    final rows = <String, List<Map<String, Object?>>>{};
    for (final collection in cloudTables) {
      final documents = await source.query(collection);
      rows[collection] = documents.map((document) {
        final row = Map<String, Object?>.from(document);
        if (collection == 'gym_profile') row.remove('logo_path');
        if (collection == 'members') {
          row.remove('photo_path');
          if (!(row['photo_url'] as String? ?? '').startsWith('r2:')) {
            row.remove('photo_url');
          }
        }
        return row;
      }).toList();
    }
    return rows;
  }

  Future<Map<String, List<Map<String, Object?>>>>
  _readLegacyLocalWorkspaceRows() async {
    final path = _databasePath(_directory, 'local');
    if (!await databaseExists(path)) return {};
    final legacyDb = await openDatabase(
      path,
      version: 11,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON');
        await database.execute('PRAGMA busy_timeout = 5000');
      },
      onUpgrade: _upgradeSchema,
    );
    try {
      return await _readCloudRows(legacyDb);
    } finally {
      await legacyDb.close();
    }
  }

  Future<void> _mergeCloudRows(
    Map<String, List<Map<String, Object?>>> sourceRows,
  ) async {
    await db.transaction((txn) async {
      for (final collection in cloudTables) {
        final key = _primaryKeys[collection]!;
        for (final row in sourceRows[collection] ?? const []) {
          final value = row[key];
          if (value == null) continue;
          final existing = await txn.query(
            collection,
            columns: [key],
            where: '$key=?',
            whereArgs: [value],
            limit: 1,
          );
          if (existing.isEmpty) {
            await txn.insert(collection, row);
          } else {
            final updates = Map<String, Object?>.from(row)..remove(key);
            await txn.update(
              collection,
              updates,
              where: '$key=?',
              whereArgs: [value],
            );
          }
        }
      }
    });
  }

  Future<List<Map<String, Object?>>> workspaces() async {
    final saved = prefs.getString('workspace.registry');
    if (saved != null) {
      final rows = (jsonDecode(saved) as List<Object?>)
          .cast<Map<String, Object?>>();
      if (rows.isNotEmpty) return rows;
    }
    final profile = await gymProfile();
    final rows = <Map<String, Object?>>[
      {'id': tenantId, 'name': profile['name'] ?? 'My gym'},
    ];
    await prefs.setString('workspace.registry', jsonEncode(rows));
    return rows;
  }

  Future<String> createWorkspace(String name) async {
    final rows = await workspaces();
    final id = _uuid.v4();
    rows.add({'id': id, 'name': name.trim()});
    await prefs.setString('workspace.registry', jsonEncode(rows));
    await switchTenant(id);
    await saveGym({'name': name.trim()});
    return id;
  }

  static Future<void> _createSchema(Database db, int version) async {
    await db.execute(
      '''CREATE TABLE gym_profile(id INTEGER PRIMARY KEY CHECK(id=1),name TEXT NOT NULL,address TEXT NOT NULL DEFAULT '',phone TEXT NOT NULL DEFAULT '',gym_id TEXT NOT NULL DEFAULT '',logo_path TEXT NOT NULL DEFAULT '',currency TEXT NOT NULL DEFAULT 'INR',tax_percent REAL NOT NULL DEFAULT 0,theme TEXT NOT NULL DEFAULT 'system',language TEXT NOT NULL DEFAULT 'en')''',
    );
    await db.execute(
      '''CREATE TABLE users(id INTEGER PRIMARY KEY,name TEXT NOT NULL,role TEXT NOT NULL CHECK(role IN ('ADMIN','STAFF')),pin_salt TEXT NOT NULL,pin_hash TEXT NOT NULL,recovery_hash TEXT NOT NULL DEFAULT '',enabled INTEGER NOT NULL DEFAULT 1,email TEXT NOT NULL DEFAULT '',cloud_uid TEXT NOT NULL DEFAULT '')''',
    );
    await db.execute(
      '''CREATE TABLE plans(id INTEGER PRIMARY KEY,name TEXT NOT NULL UNIQUE,duration_days INTEGER NOT NULL CHECK(duration_days BETWEEN 1 AND 3650),price_minor INTEGER NOT NULL CHECK(price_minor>=0),admission_minor INTEGER NOT NULL DEFAULT 0 CHECK(admission_minor>=0),discount_percent REAL NOT NULL DEFAULT 0 CHECK(discount_percent BETWEEN 0 AND 100),description TEXT NOT NULL DEFAULT '',enabled INTEGER NOT NULL DEFAULT 1)''',
    );
    await db.execute(
      '''CREATE TABLE members(id INTEGER PRIMARY KEY,member_code TEXT NOT NULL UNIQUE,name TEXT NOT NULL,phone TEXT NOT NULL,email TEXT NOT NULL DEFAULT '',gender TEXT NOT NULL DEFAULT '',dob TEXT NOT NULL DEFAULT '',address TEXT NOT NULL DEFAULT '',emergency_name TEXT NOT NULL DEFAULT '',emergency_phone TEXT NOT NULL DEFAULT '',photo_path TEXT NOT NULL DEFAULT '',photo_url TEXT NOT NULL DEFAULT '',health_notes TEXT NOT NULL DEFAULT '',join_date TEXT NOT NULL,plan_id INTEGER NOT NULL,due_date TEXT NOT NULL,paid_through TEXT NOT NULL DEFAULT '',status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK(status IN ('ACTIVE','FROZEN','INACTIVE')),freeze_until TEXT NOT NULL DEFAULT '',qr_payload TEXT NOT NULL,created_at TEXT NOT NULL,training_session TEXT NOT NULL DEFAULT 'Full day',admission_minor INTEGER NOT NULL DEFAULT -1,discount_minor INTEGER NOT NULL DEFAULT 0,FOREIGN KEY(plan_id) REFERENCES plans(id))''',
    );
    await db.execute(
      '''CREATE TABLE payments(id INTEGER PRIMARY KEY,member_id INTEGER NOT NULL,amount_minor INTEGER NOT NULL CHECK(amount_minor>0),paid_at TEXT NOT NULL,mode TEXT NOT NULL CHECK(mode IN ('Cash','UPI','Card','Bank transfer','Other')),reference TEXT NOT NULL DEFAULT '',note TEXT NOT NULL DEFAULT '',receipt_no TEXT NOT NULL UNIQUE,plan_id INTEGER NOT NULL,period_due_date TEXT NOT NULL,FOREIGN KEY(member_id) REFERENCES members(id) ON DELETE CASCADE,FOREIGN KEY(plan_id) REFERENCES plans(id))''',
    );
    await db.execute(
      '''CREATE TABLE membership_history(id INTEGER PRIMARY KEY,member_id INTEGER NOT NULL,plan_id INTEGER NOT NULL,event TEXT NOT NULL,from_date TEXT NOT NULL,to_date TEXT NOT NULL,detail TEXT NOT NULL DEFAULT '',created_at TEXT NOT NULL,FOREIGN KEY(member_id) REFERENCES members(id) ON DELETE CASCADE,FOREIGN KEY(plan_id) REFERENCES plans(id))''',
    );
    await db.execute(
      '''CREATE TABLE attendance(id INTEGER PRIMARY KEY,member_id INTEGER NOT NULL,check_in TEXT NOT NULL,check_out TEXT NOT NULL DEFAULT '',source TEXT NOT NULL DEFAULT 'manual',handled_by TEXT NOT NULL DEFAULT '',handled_by_role TEXT NOT NULL DEFAULT '',status TEXT NOT NULL DEFAULT 'PRESENT',FOREIGN KEY(member_id) REFERENCES members(id) ON DELETE CASCADE)''',
    );
    await db.execute(
      '''CREATE TABLE reminder_rules(id INTEGER PRIMARY KEY,offset_days INTEGER NOT NULL,time_of_day TEXT NOT NULL,template TEXT NOT NULL,enabled INTEGER NOT NULL DEFAULT 1,UNIQUE(offset_days,time_of_day))''',
    );
    await db.execute(
      '''CREATE TABLE notification_log(id INTEGER PRIMARY KEY,member_id INTEGER NOT NULL,scheduled_at TEXT NOT NULL,status TEXT NOT NULL,FOREIGN KEY(member_id) REFERENCES members(id) ON DELETE CASCADE)''',
    );
    await db.execute(
      'CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE INDEX idx_members_name_phone ON members(name,phone)',
    );
    await db.execute(
      'CREATE INDEX idx_members_due_status ON members(due_date,status)',
    );
    await db.execute('CREATE INDEX idx_payments_date ON payments(paid_at)');
    await db.execute(
      'CREATE INDEX idx_attendance_checkin ON attendance(check_in)',
    );
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS staff_attendance(id INTEGER PRIMARY KEY,staff_id INTEGER NOT NULL,staff_name TEXT NOT NULL,staff_code TEXT NOT NULL DEFAULT '',check_in TEXT NOT NULL,check_out TEXT NOT NULL DEFAULT '',status TEXT NOT NULL DEFAULT 'CHECKED_IN')''',
    );
    await db.insert('gym_profile', {'id': 1, 'name': 'My gym'});
    for (final plan in [
      ['Monthly', 30, 150000],
      ['Quarterly', 90, 400000],
      ['Half-yearly', 182, 750000],
      ['Yearly', 365, 1400000],
    ]) {
      await db.insert('plans', {
        'name': plan[0],
        'duration_days': plan[1],
        'price_minor': plan[2],
      });
    }
    for (final offset in [7, 3, 1, 0, -1, -7]) {
      await db.insert('reminder_rules', {
        'offset_days': offset,
        'time_of_day': '09:00',
        'template': 'Membership fee reminder',
      });
    }
    await _createSyncSchema(db);
  }

  static Future<void> _createSyncSchema(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_queue(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      collection TEXT NOT NULL,
      document_id TEXT NOT NULL,
      action TEXT NOT NULL CHECK(action IN ('upsert','delete')),
      created_at TEXT NOT NULL)''');
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS sync_state(
      id INTEGER PRIMARY KEY CHECK(id=1), remote_apply INTEGER NOT NULL DEFAULT 0)''',
    );
    await db.insert('sync_state', {
      'id': 1,
      'remote_apply': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    for (final entry in _primaryKeys.entries) {
      final table = entry.key;
      final key = entry.value;
      for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
        final isDelete = operation == 'DELETE';
        final row = isDelete ? 'OLD' : 'NEW';
        final trigger = 'sync_${table}_${operation.toLowerCase()}';
        await db.execute('''CREATE TRIGGER IF NOT EXISTS $trigger
          AFTER $operation ON $table
          WHEN (SELECT remote_apply FROM sync_state WHERE id=1)=0
          BEGIN
            INSERT INTO sync_queue(collection,document_id,action,created_at)
            VALUES('$table',CAST($row.$key AS TEXT),'${isDelete ? 'delete' : 'upsert'}',strftime('%Y-%m-%dT%H:%M:%fZ','now'));
          END''');
      }
    }
  }

  Future<List<Map<String, Object?>>> pendingSyncChanges({
    required List<String> collections,
  }) {
    if (collections.isEmpty) return Future.value(const []);
    final marks = List.filled(collections.length, '?').join(',');
    return db.query(
      'sync_queue',
      where: 'collection IN ($marks)',
      whereArgs: collections,
      orderBy: 'id',
      limit: 200,
    );
  }

  /// Keeps a 30-day offline activity cache while Firestore remains the durable
  /// source for older payments, visits and membership events. Unsent rows are
  /// retained until their queued cloud write has been acknowledged. Payment
  /// rows for a member's current due period remain so outstanding balances stay
  /// correct when a member paid partially or early.
  Future<void> pruneLocalActivityCache({DateTime? now}) async {
    final cutoff = (now ?? DateTime.now())
        .subtract(const Duration(days: 30))
        .toIso8601String();
    await db.transaction((txn) async {
      await txn.update('sync_state', {'remote_apply': 1}, where: 'id=1');
      try {
        await txn.delete(
          'payments',
          where: '''paid_at < ?
            AND NOT EXISTS (
              SELECT 1 FROM sync_queue q
              WHERE q.collection='payments' AND q.document_id=CAST(payments.id AS TEXT)
            )
            AND NOT EXISTS (
              SELECT 1 FROM members m
              WHERE m.id=payments.member_id AND m.status='ACTIVE'
                AND m.due_date=payments.period_due_date
            )''',
          whereArgs: [cutoff],
        );
        await txn.delete(
          'attendance',
          where: '''check_in < ? AND NOT EXISTS (
            SELECT 1 FROM sync_queue q
            WHERE q.collection='attendance' AND q.document_id=CAST(attendance.id AS TEXT)
          )''',
          whereArgs: [cutoff],
        );
        await txn.delete(
          'membership_history',
          where: '''created_at < ? AND NOT EXISTS (
            SELECT 1 FROM sync_queue q
            WHERE q.collection='membership_history' AND q.document_id=CAST(membership_history.id AS TEXT)
          )''',
          whereArgs: [cutoff],
        );
        await txn.delete(
          'notification_log',
          where: '''scheduled_at < ? AND NOT EXISTS (
            SELECT 1 FROM sync_queue q
            WHERE q.collection='notification_log'
              AND q.document_id=CAST(notification_log.id AS TEXT)
          )''',
          whereArgs: [cutoff],
        );
      } finally {
        await txn.update('sync_state', {'remote_apply': 0}, where: 'id=1');
      }
    });
  }

  Future<bool> hasPendingSyncChange(
    String collection,
    String documentId,
  ) async => (await db.query(
    'sync_queue',
    columns: ['id'],
    where: 'collection=? AND document_id=?',
    whereArgs: [collection, documentId],
    limit: 1,
  )).isNotEmpty;

  Future<void> acknowledgeSyncChanges(List<int> ids) async {
    if (ids.isEmpty) return;
    final marks = List.filled(ids.length, '?').join(',');
    await db.delete('sync_queue', where: 'id IN ($marks)', whereArgs: ids);
  }

  Future<Map<String, Object?>?> cloudRow(
    String collection,
    String documentId,
  ) async {
    final key = _primaryKeys[collection];
    if (key == null || !cloudTables.contains(collection)) return null;
    final keyValue = key == 'key' ? documentId : int.tryParse(documentId);
    if (keyValue == null) return null;
    final rows = await db.query(
      collection,
      where: '$key=?',
      whereArgs: [keyValue],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = Map<String, Object?>.from(rows.first);
    // Local PIN and recovery hashes are never copied into Firebase.
    if (collection == 'users') {
      row.remove('pin_salt');
      row.remove('pin_hash');
      row.remove('recovery_hash');
    }
    if (collection == 'gym_profile') row.remove('logo_path');
    if (collection == 'members') {
      row.remove('photo_path');
      if (!(row['photo_url'] as String? ?? '').startsWith('r2:')) {
        row.remove('photo_url');
      }
    }
    return row;
  }

  Future<List<Map<String, Object?>>> allCloudRows(String collection) async {
    if (!cloudTables.contains(collection)) return const [];
    final rows = await db.query(collection);
    return rows.map((entry) {
      final row = Map<String, Object?>.from(entry);
      if (collection == 'users') {
        row.remove('pin_salt');
        row.remove('pin_hash');
        row.remove('recovery_hash');
      }
      if (collection == 'gym_profile') row.remove('logo_path');
      if (collection == 'members') {
        row.remove('photo_path');
        if (!(row['photo_url'] as String? ?? '').startsWith('r2:')) {
          row.remove('photo_url');
        }
      }
      return row;
    }).toList();
  }

  Future<void> applyCloudDocument(
    String collection,
    String documentId,
    Map<String, Object?>? remote,
  ) async {
    final key = _primaryKeys[collection];
    if (key == null || !cloudTables.contains(collection)) return;
    final keyValue = key == 'key' ? documentId : int.tryParse(documentId);
    if (keyValue == null) return;
    await db.transaction((txn) async {
      await txn.update('sync_state', {'remote_apply': 1}, where: 'id=1');
      try {
        if (remote == null) {
          await txn.delete(collection, where: '$key=?', whereArgs: [keyValue]);
          return;
        }
        final values = Map<String, Object?>.from(remote);
        values[key] = keyValue;
        if (collection == 'users') {
          final existing = await txn.query(
            'users',
            where: 'id=?',
            whereArgs: [keyValue],
            limit: 1,
          );
          if (existing.isNotEmpty) {
            for (final field in ['pin_salt', 'pin_hash', 'recovery_hash']) {
              values[field] = existing.first[field];
            }
          } else {
            values['pin_salt'] = '';
            values['pin_hash'] = '';
            values['recovery_hash'] = '';
          }
        }
        final existing = await txn.query(
          collection,
          columns: [key],
          where: '$key=?',
          whereArgs: [keyValue],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert(collection, values);
        } else {
          values.remove(key);
          await txn.update(
            collection,
            values,
            where: '$key=?',
            whereArgs: [keyValue],
          );
        }
      } finally {
        await txn.update('sync_state', {'remote_apply': 0}, where: 'id=1');
      }
    });
    if (collection == 'settings' && documentId == 'gym.logo_image.v1') {
      setCustomGymLogoBase64(remote?['value'] as String?);
    }
  }

  Future<void> replaceWithCloudRows(
    String collection,
    List<MapEntry<String, Map<String, Object?>>> documents,
  ) async {
    for (final document in documents) {
      await applyCloudDocument(collection, document.key, document.value);
    }
  }

  static Future<void> _createMemberAccounts(Database db) => db.execute(
    '''CREATE TABLE IF NOT EXISTS member_accounts(member_id INTEGER PRIMARY KEY,phone_key TEXT NOT NULL UNIQUE,pin_salt TEXT NOT NULL,pin_hash TEXT NOT NULL,created_at TEXT NOT NULL,FOREIGN KEY(member_id) REFERENCES members(id) ON DELETE CASCADE)''',
  );

  Future<bool> get hasWorkspace async {
    if (prefs.getBool('workspace.initialized') == true) return true;
    return (await db.query('users', columns: ['id'], limit: 1)).isNotEmpty;
  }

  Future<Map<String, Object?>> gymProfile() async =>
      (await db.query('gym_profile', where: 'id=1', limit: 1)).first;

  Future<String> memberCodePrefix() async {
    final profile = await gymProfile();
    final rawGymName = (profile['name'] as String? ?? 'GYM').trim();
    final configuredId = (profile['gym_id'] as String? ?? '').trim();
    final gymCode = (configuredId.isNotEmpty ? configuredId : rawGymName)
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9-]'), '')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    return gymCode.isEmpty ? 'GYM' : gymCode;
  }

  Future<int> totalMemberCount() async =>
      Sqflite.firstIntValue(
        await db.rawQuery(
          "SELECT COUNT(*) FROM members WHERE status!='INACTIVE'",
        ),
      ) ??
      0;

  Future<List<Map<String, Object?>>> plans({bool enabledOnly = true}) =>
      db.query(
        'plans',
        where: enabledOnly ? 'enabled=1' : null,
        orderBy: 'duration_days',
      );
  Future<void> saveGym(Map<String, Object?> data) async {
    await db.update('gym_profile', data, where: 'id=1');
    final name = data['name'];
    if (name is String) await _renameWorkspace(name);
  }

  DateTime get trialStartedAt =>
      DateTime.tryParse(prefs.getString('trial.started.$tenantId') ?? '') ??
      DateTime.now().toUtc();

  DateTime get trialEndsAt =>
      DateTime.tryParse(prefs.getString('trial.endsAt.$tenantId') ?? '') ??
      trialStartedAt.add(const Duration(days: 7));

  bool get trialExpired => !DateTime.now().toUtc().isBefore(trialEndsAt);

  Future<void> applyCloudTrialEntitlement({
    required DateTime startedAt,
    required DateTime endsAt,
  }) async {
    final startedUtc = startedAt.toUtc();
    final endsUtc = endsAt.toUtc();
    if (!endsUtc.isAfter(startedUtc)) return;
    await prefs.setString(
      'trial.started.$tenantId',
      startedUtc.toIso8601String(),
    );
    await prefs.setString('trial.endsAt.$tenantId', endsUtc.toIso8601String());
  }

  String get selectedBillingCycle =>
      prefs.getString('package.cycle.$tenantId') ?? 'yearly';

  DateTime? get packageEndsAt =>
      DateTime.tryParse(prefs.getString('package.endsAt.$tenantId') ?? '');

  bool get packageTimerActive =>
      packageEndsAt?.isAfter(DateTime.now().toUtc()) ?? false;

  bool get accessExpired => trialExpired && !packageTimerActive;

  String get adminAccessStatus =>
      prefs.getString('admin.access.status.$tenantId') ?? 'active';

  String get adminAccessMessage =>
      prefs.getString('admin.access.message.$tenantId') ?? '';

  bool get adminAccessBlocked =>
      adminAccessStatus == 'paused' || adminAccessStatus == 'stopped';

  Future<void> applyCloudAdminControl({
    required String status,
    required String message,
  }) async {
    final normalized = {'paused', 'stopped'}.contains(status.toLowerCase())
        ? status.toLowerCase()
        : 'active';
    await prefs.setString('admin.access.status.$tenantId', normalized);
    await prefs.setString('admin.access.message.$tenantId', message.trim());
  }

  Future<DateTime> startPackageTimer(String package, String cycle) async {
    if (!{'monthly', 'yearly'}.contains(cycle)) {
      throw ArgumentError.value(cycle, 'cycle', 'Choose monthly or yearly.');
    }
    await selectPackage(package);
    final startedAt = DateTime.now().toUtc();
    final months = cycle == 'yearly' ? 12 : 1;
    final targetMonth = startedAt.month - 1 + months;
    final year = startedAt.year + targetMonth ~/ 12;
    final month = targetMonth % 12 + 1;
    final lastDay = DateTime.utc(year, month + 1, 0).day;
    final expiresAt = DateTime.utc(
      year,
      month,
      startedAt.day > lastDay ? lastDay : startedAt.day,
      startedAt.hour,
      startedAt.minute,
      startedAt.second,
    );
    await prefs.setString('package.cycle.$tenantId', cycle);
    await prefs.setString(
      'package.startedAt.$tenantId',
      startedAt.toIso8601String(),
    );
    await prefs.setString(
      'package.endsAt.$tenantId',
      expiresAt.toIso8601String(),
    );
    return expiresAt;
  }

  Future<void> applyCloudPackageEntitlement({
    required String package,
    required String cycle,
    required DateTime endsAt,
  }) async {
    if (!gymPulsePackages.containsKey(package) ||
        !{'monthly', 'yearly'}.contains(cycle)) {
      return;
    }
    await prefs.setString('package.selected.$tenantId', package);
    await prefs.setString('package.cycle.$tenantId', cycle);
    await prefs.setString(
      'package.startedAt.$tenantId',
      DateTime.now().toUtc().toIso8601String(),
    );
    await prefs.setString(
      'package.endsAt.$tenantId',
      endsAt.toUtc().toIso8601String(),
    );
  }

  String get selectedPackage =>
      switch (prefs.getString('package.selected.$tenantId')) {
        null || 'Starter' => 'Growth',
        final value => value,
      };

  bool get qrAttendanceEnabled =>
      !trialExpired || qrAttendanceIncluded(selectedPackage);

  Future<void> selectPackage(String package) async {
    if (!gymPulsePackages.containsKey(package)) {
      throw ArgumentError.value(package, 'package', 'Unknown package');
    }
    final limits = gymPulsePackages[package]!;
    final members = await activeMemberCount();
    final staff =
        Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM users WHERE role='STAFF' AND enabled=1",
          ),
        ) ??
        0;
    if (members > limits['members']! || staff > limits['staff']!) {
      throw StateError(
        'This gym already has $members members and $staff staff. Archive records or choose a larger package.',
      );
    }
    await prefs.setString('package.selected.$tenantId', package);
  }

  Future<int> activeMemberCount() async =>
      Sqflite.firstIntValue(
        await db.rawQuery(
          "SELECT COUNT(*) FROM members WHERE status!='INACTIVE'",
        ),
      ) ??
      0;

  Future<void> _checkMemberLimit({required bool adding}) async {
    if (!adding) return;
    final limits = gymPulsePackages[selectedPackage]!;
    final count = await activeMemberCount();
    if (count >= limits['members']!) {
      throw StateError(
        'Your $selectedPackage package includes up to ${limits['members']} active members. Choose a larger package to add more.',
      );
    }
  }

  Future<void> _renameWorkspace(String name) async {
    final rows = await workspaces();
    for (final row in rows) {
      if (row['id'] == tenantId) row['name'] = name.trim();
    }
    await prefs.setString('workspace.registry', jsonEncode(rows));
  }

  Future<void> createOwner({
    required String gym,
    required String owner,
    required String pin,
    String recovery = '',
    String email = '',
  }) async {
    final secret = await _pinHash(pin);
    final recoveryValue = recovery.trim().toLowerCase();
    var recoverySecret = '';
    if (recoveryValue.isNotEmpty) {
      final recoveryHash = await _pinHash(recoveryValue);
      recoverySecret = '${recoveryHash.$1}:${recoveryHash.$2}';
    }
    await db.transaction((txn) async {
      await txn.update('gym_profile', {'name': gym.trim()}, where: 'id=1');
      await txn.insert('users', {
        'id': 1,
        'name': owner.trim(),
        'role': 'ADMIN',
        'pin_salt': secret.$1,
        'pin_hash': secret.$2,
        'recovery_hash': recoverySecret,
        'email': email.trim().toLowerCase(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    await prefs.setBool('workspace.initialized', true);
  }

  Future<(String, String)> _pinHash(String pin, {List<int>? salt}) async {
    final nonce =
        salt ?? List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _pinIterations,
      bits: 256,
    );
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(pin)),
      nonce: nonce,
    );
    return (base64Encode(nonce), base64Encode(await key.extractBytes()));
  }

  Future<Session?> authenticate(String pin, {int? userId}) async {
    final until = prefs.getInt('auth.lockedUntil') ?? 0;
    if (DateTime.now().millisecondsSinceEpoch < until) {
      throw StateError(
        'LOCKED:${((until - DateTime.now().millisecondsSinceEpoch) / 1000).ceil()}',
      );
    }
    final accounts = await db.query(
      'users',
      where: userId == null ? 'enabled=1' : 'enabled=1 AND id=?',
      whereArgs: userId == null ? null : [userId],
    );
    for (final user in accounts) {
      final derived = await _pinHash(
        pin,
        salt: base64Decode(user['pin_salt']! as String),
      );
      if (_constantTime(
        base64Decode(derived.$2),
        base64Decode(user['pin_hash']! as String),
      )) {
        await prefs.remove('auth.failures');
        await prefs.remove('auth.lockedUntil');
        return Session(
          id: user['id']! as int,
          name: user['name']! as String,
          role: user['role']! as String,
          cloudUid: (user['cloud_uid'] as String?)?.trim().isEmpty == true
              ? null
              : user['cloud_uid'] as String?,
        );
      }
    }
    final failures = (prefs.getInt('auth.failures') ?? 0) + 1;
    final seconds = failures < 5
        ? 0
        : failures < 8
        ? 30
        : failures < 12
        ? 300
        : 1800;
    await prefs.setInt('auth.failures', failures);
    if (seconds > 0) {
      await prefs.setInt(
        'auth.lockedUntil',
        DateTime.now().millisecondsSinceEpoch + seconds * 1000,
      );
    }
    return null;
  }

  bool _constantTime(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Future<int> addStaff(
    String name,
    String pin, {
    required String email,
    required String cloudUid,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    final normalizedUid = cloudUid.trim();
    final existing = normalizedUid.isEmpty
        ? const <Map<String, Object?>>[]
        : await db.query(
            'users',
            columns: ['id'],
            where: "role='STAFF' AND cloud_uid=?",
            whereArgs: [normalizedUid],
            limit: 1,
          );
    if (existing.isNotEmpty) {
      final id = existing.first['id'] as int;
      final hash = await _pinHash(pin);
      await db.update(
        'users',
        {
          'name': name.trim(),
          'email': normalizedEmail,
          'cloud_uid': normalizedUid,
          'pin_salt': hash.$1,
          'pin_hash': hash.$2,
          'enabled': 1,
        },
        where: 'id=?',
        whereArgs: [id],
      );
      return id;
    }
    final limits = gymPulsePackages[selectedPackage]!;
    final staffCount =
        Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM users WHERE role='STAFF' AND enabled=1",
          ),
        ) ??
        0;
    if (staffCount >= limits['staff']!) {
      throw StateError(
        'Your $selectedPackage package includes up to ${limits['staff']} staff accounts.',
      );
    }
    final hash = await _pinHash(pin);
    final id = newCloudSafeId();
    await db.insert('users', {
      'id': id,
      'name': name.trim(),
      'role': 'STAFF',
      'pin_salt': hash.$1,
      'pin_hash': hash.$2,
      'email': normalizedEmail,
      'cloud_uid': normalizedUid,
    });
    return id;
  }

  Future<void> updateStaffPin(int id, String pin) async {
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      throw ArgumentError.value(pin, 'pin', 'Use a 6-digit PIN.');
    }
    final hash = await _pinHash(pin);
    final changed = await db.update(
      'users',
      {'pin_salt': hash.$1, 'pin_hash': hash.$2},
      where: "id=? AND role='STAFF'",
      whereArgs: [id],
    );
    if (changed == 0) throw StateError('Staff profile was not found.');
  }

  Future<List<Map<String, Object?>>> staff() => db.query(
    'users',
    columns: ['id', 'name', 'role', 'enabled', 'email', 'cloud_uid'],
    orderBy: 'name',
  );

  Future<String?> emailForUsername(String username) async {
    final normalized = username.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    final users = await db.query(
      'users',
      columns: ['name', 'email'],
      where: 'enabled=1',
    );
    final matches = users.where((user) {
      final name = (user['name'] as String? ?? '').trim().toLowerCase();
      final email = (user['email'] as String? ?? '').trim().toLowerCase();
      return name == normalized || email == normalized;
    });
    final emails = matches
        .map((user) => (user['email'] as String? ?? '').trim().toLowerCase())
        .where((email) => email.isNotEmpty)
        .toSet();
    return emails.length == 1 ? emails.single : null;
  }

  Future<void> updateOwnerLoginIdentity({
    required String email,
    required String cloudUid,
    String? name,
  }) async {
    await db.update('users', {
      if (email.trim().isNotEmpty) 'email': email.trim().toLowerCase(),
      if (cloudUid.trim().isNotEmpty) 'cloud_uid': cloudUid.trim(),
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
    }, where: "id=1 AND role='ADMIN'");
  }

  Future<void> setStaffEnabled(int id, bool enabled) async {
    await db.update(
      'users',
      {'enabled': enabled ? 1 : 0},
      where: 'id=?',
      whereArgs: [id],
    );
  }

  Future<void> setStaffEnabledByCloudUid(String cloudUid, bool enabled) async {
    if (cloudUid.trim().isEmpty) return;
    await db.update(
      'users',
      {'enabled': enabled ? 1 : 0},
      where: "role='STAFF' AND cloud_uid=?",
      whereArgs: [cloudUid.trim()],
    );
  }

  Future<void> updateAdminPin(String pin) async {
    final hash = await _pinHash(pin);
    await db.update('users', {
      'pin_salt': hash.$1,
      'pin_hash': hash.$2,
    }, where: "role='ADMIN'");
    await prefs.remove('auth.failures');
    await prefs.remove('auth.lockedUntil');
  }

  Future<bool> resetAdminPin(String recovery, String pin) async {
    final rows = await db.query(
      'users',
      where: 'role=?',
      whereArgs: ['ADMIN'],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    final stored = (rows.first['recovery_hash']! as String).split(':');
    if (stored.length != 2 || stored.any((part) => part.isEmpty)) return false;
    final derived = await _pinHash(
      recovery.trim().toLowerCase(),
      salt: base64Decode(stored[0]),
    );
    if (!_constantTime(base64Decode(derived.$2), base64Decode(stored[1]))) {
      return false;
    }
    final hash = await _pinHash(pin);
    await db.update(
      'users',
      {'pin_salt': hash.$1, 'pin_hash': hash.$2},
      where: 'id=?',
      whereArgs: [rows.first['id']],
    );
    await prefs.remove('auth.failures');
    await prefs.remove('auth.lockedUntil');
    return true;
  }

  Future<List<Map<String, Object?>>> members({
    String query = '',
    String filter = 'All',
    String batch = 'All batches',
    String plan = 'All plans',
  }) async {
    final rawQ = query.trim().replaceAll('%', '').replaceAll('_', '');
    final q = '%$rawQ%';
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final thirtyDaysAgo = DateTime.now()
        .subtract(const Duration(days: 30))
        .toIso8601String()
        .substring(0, 10);
    var where = '(m.member_code LIKE ? OR m.name LIKE ? OR m.phone LIKE ?)';
    final args = <Object?>[q, q, q];
    if (filter == 'Active') {
      where += ' AND m.status=\'ACTIVE\' AND m.due_date>=?';
      args.add(today);
    }
    if (filter == 'Frozen') {
      where +=
          ' AND (m.status=\'FROZEN\' OR (m.status=\'ACTIVE\' AND m.due_date<=?))';
      args.add(thirtyDaysAgo);
    }
    if (filter == 'Expired') {
      where += ' AND m.status=\'ACTIVE\' AND m.due_date<? AND m.due_date>?';
      args
        ..add(today)
        ..add(thirtyDaysAgo);
    }
    if (filter == 'Due soon') {
      where += ' AND m.due_date BETWEEN ? AND ?';
      args
        ..add(today)
        ..add(
          DateTime.now()
              .add(const Duration(days: 7))
              .toIso8601String()
              .substring(0, 10),
        );
    }
    if (batch != 'All batches') {
      where += ' AND m.training_session=?';
      args.add(batch);
    }
    if (plan != 'All plans') {
      where += ' AND p.name=?';
      args.add(plan);
    }
    var orderByClause = 'm.created_at DESC,m.id DESC';
    if (rawQ.isNotEmpty) {
      args.addAll([q, q]);
      orderByClause =
          'CASE WHEN m.member_code LIKE ? THEN 1 WHEN m.name LIKE ? THEN 2 ELSE 3 END ASC, m.created_at DESC, m.id DESC';
    }
    return db.rawQuery(
      '''SELECT m.*,p.name AS plan_name,p.price_minor,p.duration_days,
      CASE WHEN COALESCE(m.admission_minor,-1)>=0 THEN m.admission_minor ELSE p.admission_minor END AS admission_minor,
      p.discount_percent,
      COALESCE((SELECT SUM(amount_minor) FROM payments x WHERE x.member_id=m.id AND x.period_due_date=m.due_date),0) AS paid_in_period
      FROM members m JOIN plans p ON p.id=m.plan_id WHERE $where ORDER BY $orderByClause LIMIT 5000''',
      args,
    );
  }

  Future<int> nextAdmissionNumber() async {
    final raw = await setting('gym.last_admission_no.v1', '0');
    final parsed = int.tryParse(raw.trim()) ?? 0;
    return parsed + 1;
  }

  Future<void> setLastAdmissionNumber(int number) =>
      setSetting('gym.last_admission_no.v1', '$number');

  Future<int> defaultAdmissionFeeRupees() async {
    final raw = await setting('gym.default_admission_fee.v1', '0');
    return int.tryParse(raw.trim()) ?? 0;
  }

  Future<String?> checkDuplicateMember({
    int? id,
    required String code,
    required String name,
    required String phone,
  }) async {
    final cleanCode = code.trim();
    final cleanName = name.trim();
    final cleanPhone = phone.trim();

    if (cleanCode.isNotEmpty) {
      final codeDup = await db.query(
        'members',
        where: id == null
            ? 'LOWER(member_code) = LOWER(?) AND status != \'INACTIVE\''
            : 'LOWER(member_code) = LOWER(?) AND id != ? AND status != \'INACTIVE\'',
        whereArgs: id == null ? [cleanCode] : [cleanCode, id],
        limit: 1,
      );
      if (codeDup.isNotEmpty) {
        return 'Member ID "$cleanCode" already exists.';
      }
    }

    if (cleanPhone.isNotEmpty) {
      final phoneDup = await db.query(
        'members',
        where: id == null
            ? 'phone = ? AND status != \'INACTIVE\''
            : 'phone = ? AND id != ? AND status != \'INACTIVE\'',
        whereArgs: id == null ? [cleanPhone] : [cleanPhone, id],
        limit: 1,
      );
      if (phoneDup.isNotEmpty) {
        final existingName = phoneDup.first['name'] as String? ?? '';
        return 'Member with phone "$cleanPhone" already exists ($existingName).';
      }
    }

    if (cleanName.isNotEmpty && cleanPhone.isNotEmpty) {
      final namePhoneDup = await db.query(
        'members',
        where: id == null
            ? 'LOWER(name) = LOWER(?) AND phone = ? AND status != \'INACTIVE\''
            : 'LOWER(name) = LOWER(?) AND phone = ? AND id != ? AND status != \'INACTIVE\'',
        whereArgs: id == null
            ? [cleanName, cleanPhone]
            : [cleanName, cleanPhone, id],
        limit: 1,
      );
      if (namePhoneDup.isNotEmpty) {
        return 'Member with name "$cleanName" and phone "$cleanPhone" already exists.';
      }
    }

    return null;
  }

  Future<int> saveMember(
    Map<String, Object?> data, {
    int? id,
    int? newId,
  }) async {
    final values = Map<String, Object?>.from(data);
    values['name'] = (values['name'] as String).trim();
    values['phone'] = (values['phone'] as String).trim();
    final providedCode = (values['member_code'] as String? ?? '').trim();

    final dupError = await checkDuplicateMember(
      id: id,
      code: providedCode,
      name: values['name'] as String,
      phone: values['phone'] as String,
    );
    if (dupError != null) {
      throw StateError(dupError);
    }

    if (id == null) {
      await _checkMemberLimit(adding: true);
      if (providedCode.isNotEmpty) {
        values['member_code'] = providedCode;
      } else {
        final safeGymCode = await memberCodePrefix();
        var seq = await nextAdmissionNumber();
        var candidate = '$safeGymCode-$seq';
        while ((Sqflite.firstIntValue(
                  await db.rawQuery(
                    'SELECT COUNT(*) FROM members WHERE member_code = ?',
                    [candidate],
                  ),
                ) ??
                0) >
            0) {
          seq++;
          candidate = '$safeGymCode-$seq';
        }
        values['member_code'] = candidate;
      }
      values['qr_payload'] = _uuid.v4();
      values['created_at'] = DateTime.now().toIso8601String();
      values['id'] = newId ?? newCloudSafeId();
      return db.insert('members', values);
    }
    if (providedCode.isNotEmpty) {
      final dup =
          Sqflite.firstIntValue(
            await db.rawQuery(
              'SELECT COUNT(*) FROM members WHERE LOWER(member_code) = LOWER(?) AND id != ?',
              [providedCode, id],
            ),
          ) ??
          0;
      if (dup > 0) {
        throw StateError('Member ID "$providedCode" already exists.');
      }
      values['member_code'] = providedCode;
    }
    await db.update('members', values, where: 'id=?', whereArgs: [id]);
    return id;
  }

  Future<Map<String, Object?>?> member(int id) async {
    final rows = await db.rawQuery(
      '''SELECT m.*,p.name AS plan_name,p.duration_days,p.price_minor,
      CASE WHEN COALESCE(m.admission_minor,-1)>=0 THEN m.admission_minor ELSE p.admission_minor END AS admission_minor,
      p.discount_percent,
      COALESCE((SELECT SUM(amount_minor) FROM payments x WHERE x.member_id=m.id AND x.period_due_date=m.due_date),0) AS paid_in_period
      FROM members m JOIN plans p ON p.id=m.plan_id WHERE m.id=?''',
      [id],
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> archiveMember(int id) async {
    await db.update(
      'members',
      {'status': 'INACTIVE'},
      where: 'id=?',
      whereArgs: [id],
    );
  }

  Future<void> deleteMember(int id, {bool deletePayments = false}) async {
    await db.transaction((txn) async {
      await txn.delete('payments', where: 'member_id=?', whereArgs: [id]);
      await txn.delete('attendance', where: 'member_id=?', whereArgs: [id]);
      await txn.delete(
        'membership_history',
        where: 'member_id=?',
        whereArgs: [id],
      );
      await txn.delete(
        'notification_log',
        where: 'member_id=?',
        whereArgs: [id],
      );
      await txn.delete('members', where: 'id=?', whereArgs: [id]);
    });
  }

  Future<void> deleteMemberWithPayments(int id) async {
    await deleteMember(id, deletePayments: true);
  }

  Future<void> deleteMembersBatch(Iterable<int> ids) async {
    final idList = ids.toList();
    if (idList.isEmpty) return;
    await db.transaction((txn) async {
      for (var start = 0; start < idList.length; start += 200) {
        final chunk = idList.sublist(
          start,
          start + 200 > idList.length ? idList.length : start + 200,
        );
        final placeholders = List.filled(chunk.length, '?').join(',');
        await txn.delete(
          'payments',
          where: 'member_id IN ($placeholders)',
          whereArgs: chunk,
        );
        await txn.delete(
          'attendance',
          where: 'member_id IN ($placeholders)',
          whereArgs: chunk,
        );
        await txn.delete(
          'membership_history',
          where: 'member_id IN ($placeholders)',
          whereArgs: chunk,
        );
        await txn.delete(
          'notification_log',
          where: 'member_id IN ($placeholders)',
          whereArgs: chunk,
        );
        await txn.delete(
          'members',
          where: 'id IN ($placeholders)',
          whereArgs: chunk,
        );
      }
    });
  }

  Future<void> savePlan(Map<String, Object?> data, {int? id}) async {
    if (id == null) {
      await db.insert('plans', {'id': newCloudSafeId(), ...data});
    } else {
      await db.update('plans', data, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> setPlanEnabled(int id, bool enabled) => db.update(
    'plans',
    {'enabled': enabled ? 1 : 0},
    where: 'id=?',
    whereArgs: [id],
  );

  Future<Map<String, int>> planDeletionImpact(int id) async {
    final members =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM members WHERE plan_id=?', [
            id,
          ]),
        ) ??
        0;
    final payments =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM payments WHERE plan_id=? OR member_id IN (SELECT id FROM members WHERE plan_id=?)',
            [id, id],
          ),
        ) ??
        0;
    final history =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM membership_history WHERE plan_id=? OR member_id IN (SELECT id FROM members WHERE plan_id=?)',
            [id, id],
          ),
        ) ??
        0;
    final attendance =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM attendance WHERE member_id IN (SELECT id FROM members WHERE plan_id=?)',
            [id],
          ),
        ) ??
        0;
    return {
      'members': members,
      'payments': payments,
      'history': history,
      'attendance': attendance,
    };
  }

  Future<void> deletePlan(int id, {bool deleteLinkedRecords = false}) async {
    await db.transaction((txn) async {
      final memberCount =
          Sqflite.firstIntValue(
            await txn.rawQuery('SELECT COUNT(*) FROM members WHERE plan_id=?', [
              id,
            ]),
          ) ??
          0;
      final paymentCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM payments WHERE plan_id=? OR member_id IN (SELECT id FROM members WHERE plan_id=?)',
              [id, id],
            ),
          ) ??
          0;
      final historyCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM membership_history WHERE plan_id=? OR member_id IN (SELECT id FROM members WHERE plan_id=?)',
              [id, id],
            ),
          ) ??
          0;
      final attendanceCount =
          Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COUNT(*) FROM attendance WHERE member_id IN (SELECT id FROM members WHERE plan_id=?)',
              [id],
            ),
          ) ??
          0;
      if (!deleteLinkedRecords &&
          memberCount + paymentCount + historyCount + attendanceCount > 0) {
        throw StateError('This plan still has linked records.');
      }
      await txn.delete(
        'payments',
        where:
            'plan_id=? OR member_id IN (SELECT id FROM members WHERE plan_id=?)',
        whereArgs: [id, id],
      );
      await txn.delete(
        'membership_history',
        where:
            'plan_id=? OR member_id IN (SELECT id FROM members WHERE plan_id=?)',
        whereArgs: [id, id],
      );
      await txn.delete(
        'attendance',
        where: 'member_id IN (SELECT id FROM members WHERE plan_id=?)',
        whereArgs: [id],
      );
      await txn.delete('members', where: 'plan_id=?', whereArgs: [id]);
      await txn.delete('plans', where: 'id=?', whereArgs: [id]);
    });
  }

  Future<String> recordPayment({
    required int memberId,
    required int amountMinor,
    required String mode,
    required String note,
    DateTime? renewalDate,
    bool renewEarly = false,
  }) async {
    if (amountMinor <= 0) {
      throw ArgumentError('Payment must be greater than zero.');
    }
    final m = await member(memberId);
    if (m == null) throw StateError('Member not found.');
    final due = m['due_date']! as String;
    final planId = m['plan_id']! as int;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    var receipt =
        '${two(now.day)}-${two(now.month)}-${now.year}/${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    var suffix = 1;
    while ((Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM payments WHERE receipt_no = ?',
                [receipt],
              ),
            ) ??
            0) >
        0) {
      receipt =
          '${two(now.day)}-${two(now.month)}-${now.year}/${two(now.hour)}:${two(now.minute)}:${two(now.second)}-$suffix';
      suffix++;
    }
    await db.transaction((txn) async {
      final existingPaidRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(amount_minor),0) AS total FROM payments WHERE member_id=? AND period_due_date=?',
        [memberId, due],
      );
      final existingPaid = (existingPaidRows.first['total'] as num).toInt();
      final plan = (await txn.query(
        'plans',
        where: 'id=?',
        whereArgs: [planId],
        limit: 1,
      )).first;
      final old = DateTime.parse(due);
      final today = DateTime.now();
      final start = old.isAfter(today) ? old : today;
      final nextDate =
          renewalDate ??
          start.add(Duration(days: plan['duration_days']! as int));
      final next = nextDate.toIso8601String().substring(0, 10);

      if (renewEarly) {
        final renewalTotal = membershipCycleTotalMinor({
          'price_minor': plan['price_minor'],
          'admission_minor': 0,
          'discount_minor': 0,
          'discount_percent': plan['discount_percent'],
        });
        if (renewalTotal > 0 && amountMinor > renewalTotal) {
          throw ArgumentError(
            'Payment cannot exceed the renewal fee of ₹${(renewalTotal / 100).ceil()}.',
          );
        }
        await txn.insert('payments', {
          'id': newCloudSafeId(),
          'member_id': memberId,
          'amount_minor': amountMinor,
          'paid_at': DateTime.now().toIso8601String(),
          'mode': mode,
          'note': note.trim(),
          'receipt_no': receipt,
          'plan_id': planId,
          'period_due_date': next,
        });
        await txn.update(
          'members',
          {
            'due_date': next,
            'paid_through': (renewalTotal == 0 || amountMinor >= renewalTotal)
                ? next
                : '',
            'status': 'ACTIVE',
            'admission_minor': 0,
            'discount_minor': 0,
          },
          where: 'id=?',
          whereArgs: [memberId],
        );
        await txn.insert('membership_history', {
          'id': newCloudSafeId(),
          'member_id': memberId,
          'plan_id': planId,
          'event': 'RENEWAL',
          'from_date': due,
          'to_date': next,
          'detail': 'Renewed after payment $receipt',
          'created_at': DateTime.now().toIso8601String(),
        });
        return;
      }

      final effectiveAdmission =
          (m['admission_minor'] as int?) ?? (plan['admission_minor']! as int);
      final totalDue = membershipCycleTotalMinor({
        'price_minor': plan['price_minor'],
        'admission_minor': effectiveAdmission,
        'discount_minor': m['discount_minor'],
        'discount_percent': plan['discount_percent'],
      });
      final remaining = totalDue - existingPaid;
      if (remaining <= 0) {
        throw StateError('This membership cycle is already fully paid.');
      }
      if (amountMinor > remaining) {
        throw ArgumentError(
          'Payment cannot exceed the pending balance of ₹${(remaining / 100).ceil()}.',
        );
      }

      await txn.insert('payments', {
        'id': newCloudSafeId(),
        'member_id': memberId,
        'amount_minor': amountMinor,
        'paid_at': DateTime.now().toIso8601String(),
        'mode': mode,
        'note': note.trim(),
        'receipt_no': receipt,
        'plan_id': planId,
        'period_due_date': due,
      });
      final paid = existingPaid + amountMinor;
      if (paid >= totalDue) {
        await txn.update(
          'members',
          {
            'due_date': next,
            'paid_through': next,
            'status': 'ACTIVE',
            'admission_minor': 0,
            'discount_minor': 0,
          },
          where: 'id=?',
          whereArgs: [memberId],
        );
        await txn.insert('membership_history', {
          'id': newCloudSafeId(),
          'member_id': memberId,
          'plan_id': planId,
          'event': 'RENEWAL',
          'from_date': due,
          'to_date': next,
          'detail': 'Renewed after payment $receipt',
          'created_at': DateTime.now().toIso8601String(),
        });
      }
    });
    return receipt;
  }

  Future<void> updatePayment({
    required int paymentId,
    required int amountMinor,
    required String mode,
    required String reference,
    required String note,
  }) async {
    if (amountMinor <= 0) {
      throw ArgumentError('Payment must be greater than zero.');
    }
    const allowedModes = {'Cash', 'UPI', 'Card', 'Bank transfer', 'Other'};
    await db.transaction((txn) async {
      final rows = await txn.query(
        'payments',
        where: 'id=?',
        whereArgs: [paymentId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Payment record not found.');
      final payment = rows.first;
      if (!allowedModes.contains(mode)) {
        throw ArgumentError('Choose a supported payment method.');
      }
      await txn.update(
        'payments',
        {
          'amount_minor': amountMinor,
          'mode': mode,
          'reference': reference.trim(),
          'note': note.trim(),
        },
        where: 'id=?',
        whereArgs: [paymentId],
      );
    });
  }

  Future<Map<String, Object?>> dashboard() async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    Future<int> count(String sql, [List<Object?> args = const []]) async =>
        Sqflite.firstIntValue(await db.rawQuery(sql, args)) ?? 0;
    final total = await count(
      'SELECT COUNT(*) FROM members WHERE status!=\'INACTIVE\'',
    );
    final active = await count(
      'SELECT COUNT(*) FROM members WHERE status=\'ACTIVE\' AND due_date>=?',
      [today],
    );
    final expired = await count(
      'SELECT COUNT(*) FROM members WHERE status=\'ACTIVE\' AND due_date<?',
      [today],
    );
    final due = await count(
      'SELECT COUNT(*) FROM members WHERE due_date<=? AND status=\'ACTIVE\'',
      [today],
    );
    final newJoins =
        await count('SELECT COUNT(*) FROM members WHERE join_date>=?', [
          DateTime.now()
              .subtract(const Duration(days: 30))
              .toIso8601String()
              .substring(0, 10),
        ]);
    final revenue = await count(
      'SELECT COALESCE(SUM(amount_minor),0) FROM payments WHERE substr(paid_at,1,7)=substr(?,1,7)',
      [today],
    );
    final attendance = await count(
      'SELECT COUNT(*) FROM attendance WHERE substr(check_in,1,10)=?',
      [today],
    );
    final outstanding = await db.rawQuery(
      '''SELECT COALESCE(SUM(MAX(0,(CASE WHEN COALESCE(m.discount_minor,0)>0 THEN MAX(0,(p.price_minor+(CASE WHEN COALESCE(m.admission_minor,-1)>=0 THEN m.admission_minor ELSE p.admission_minor END))-m.discount_minor) ELSE ROUND((p.price_minor+(CASE WHEN COALESCE(m.admission_minor,-1)>=0 THEN m.admission_minor ELSE p.admission_minor END))*(100-p.discount_percent)/100.0) END)-COALESCE((SELECT SUM(x.amount_minor) FROM payments x WHERE x.member_id=m.id AND x.period_due_date=m.due_date),0))),0) AS total FROM members m JOIN plans p ON p.id=m.plan_id WHERE m.status='ACTIVE' AND m.due_date<=?''',
      [today],
    );
    final monthly = await db.rawQuery(
      'SELECT substr(paid_at,1,7) AS month,SUM(amount_minor) AS total FROM payments WHERE paid_at>=? GROUP BY substr(paid_at,1,7) ORDER BY month',
      [DateTime.now().subtract(const Duration(days: 180)).toIso8601String()],
    );
    final todayDate = DateTime.now();
    final firstGrowthMonth = DateTime(todayDate.year, todayDate.month - 5, 1);
    final memberGrowthRows = await db.rawQuery(
      '''SELECT substr(join_date,1,7) AS month, COUNT(*) AS total
      FROM members
      WHERE status!='INACTIVE' AND join_date>=?
      GROUP BY substr(join_date,1,7)
      ORDER BY month''',
      [firstGrowthMonth.toIso8601String().substring(0, 10)],
    );
    final membersByMonth = {
      for (final row in memberGrowthRows)
        if (row['month'] is String)
          row['month']! as String: (row['total'] as num?)?.toInt() ?? 0,
    };
    final monthlyMembers = List.generate(6, (index) {
      final monthDate = DateTime(
        firstGrowthMonth.year,
        firstGrowthMonth.month + index,
        1,
      );
      final key =
          '${monthDate.year.toString().padLeft(4, '0')}-${monthDate.month.toString().padLeft(2, '0')}';
      return {'month': key, 'count': membersByMonth[key] ?? 0};
    });
    final firstTrendDay = DateTime(
      todayDate.year,
      todayDate.month,
      todayDate.day,
    ).subtract(const Duration(days: 6));
    final trendRows = await db.rawQuery(
      '''SELECT substr(check_in,1,10) AS day,COUNT(*) AS visits
      FROM attendance WHERE substr(check_in,1,10)>=? AND substr(check_in,1,10)<=?
      GROUP BY substr(check_in,1,10)''',
      [
        firstTrendDay.toIso8601String().substring(0, 10),
        todayDate.toIso8601String().substring(0, 10),
      ],
    );
    final visitsByDay = {
      for (final row in trendRows) row['day']! as String: row['visits'] as int,
    };
    final weeklyAttendance = List.generate(7, (index) {
      final day = firstTrendDay.add(Duration(days: index));
      final key = day.toIso8601String().substring(0, 10);
      return {'day': key, 'visits': visitsByDay[key] ?? 0};
    });
    final recent = await db.rawQuery(
      'SELECT p.*,m.name AS member_name FROM payments p JOIN members m ON m.id=p.member_id ORDER BY p.id DESC LIMIT 8',
    );
    final recentMembers = await db.rawQuery(
      '''SELECT m.id,m.name,m.member_code,m.photo_path,m.photo_url,m.status,m.due_date,m.created_at,p.name AS plan_name
      FROM members m JOIN plans p ON p.id=m.plan_id
      WHERE m.status!='INACTIVE' ORDER BY m.created_at DESC LIMIT 5''',
    );
    return {
      'total': total,
      'active': active,
      'expired': expired,
      'due': due,
      'new': newJoins,
      'revenue': revenue,
      'attendance': attendance,
      'outstanding': outstanding.first['total'] ?? 0,
      'monthly': monthly,
      'monthlyMembers': monthlyMembers,
      'weeklyAttendance': weeklyAttendance,
      'recent': recent,
      'recentMembers': recentMembers,
    };
  }

  Future<List<Map<String, Object?>>> attendanceForDate(
    DateTime selectedDate, {
    String query = '',
  }) {
    final day = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
    ).toIso8601String().substring(0, 10);
    final like = '%${query.trim()}%';
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (day == today) {
      return db.rawQuery(
        '''SELECT m.id,m.name,m.member_code,m.due_date,m.status,a.id AS attendance_id,a.check_in,a.check_out,
        COALESCE(a.handled_by, '') AS handled_by,
        COALESCE(a.handled_by_role, '') AS handled_by_role,
        COALESCE(a.status, 'PRESENT') AS attendance_status
        FROM members m LEFT JOIN attendance a ON a.id=(SELECT ax.id FROM attendance ax WHERE ax.member_id=m.id AND (substr(ax.check_in,1,10)=? OR ax.check_out='') ORDER BY CASE WHEN substr(ax.check_in,1,10)=? THEN 0 ELSE 1 END, ax.check_in DESC LIMIT 1)
        WHERE m.status!='INACTIVE' AND (m.name LIKE ? OR m.phone LIKE ? OR m.member_code LIKE ?) ORDER BY m.name LIMIT 5000''',
        [day, day, like, like, like],
      );
    }
    return db.rawQuery(
      '''SELECT m.id,m.name,m.member_code,m.due_date,m.status,a.id AS attendance_id,a.check_in,a.check_out,
      COALESCE(a.handled_by, '') AS handled_by,
      COALESCE(a.handled_by_role, '') AS handled_by_role,
      COALESCE(a.status, 'PRESENT') AS attendance_status
      FROM members m LEFT JOIN attendance a ON a.id=(SELECT ax.id FROM attendance ax WHERE ax.member_id=m.id AND substr(ax.check_in,1,10)=? ORDER BY ax.check_in DESC LIMIT 1)
      WHERE m.status!='INACTIVE' AND (m.name LIKE ? OR m.phone LIKE ? OR m.member_code LIKE ?) ORDER BY m.name LIMIT 5000''',
      [day, like, like, like],
    );
  }

  Future<Set<String>> attendanceDates(DateTime month) async {
    final from = DateTime(
      month.year,
      month.month,
      1,
    ).toIso8601String().substring(0, 10);
    final until = DateTime(
      month.year,
      month.month + 1,
      1,
    ).toIso8601String().substring(0, 10);
    final rows = await db.rawQuery(
      'SELECT DISTINCT substr(check_in,1,10) AS day FROM attendance WHERE substr(check_in,1,10)>=? AND substr(check_in,1,10)<?',
      [from, until],
    );
    return rows.map((row) => row['day']! as String).toSet();
  }

  Future<Set<String>> attendanceDatesForMember(
    int memberId,
    DateTime month,
  ) async {
    final from = DateTime(
      month.year,
      month.month,
      1,
    ).toIso8601String().substring(0, 10);
    final until = DateTime(
      month.year,
      month.month + 1,
      1,
    ).toIso8601String().substring(0, 10);
    final rows = await db.rawQuery(
      'SELECT DISTINCT substr(check_in,1,10) AS day FROM attendance WHERE member_id=? AND substr(check_in,1,10)>=? AND substr(check_in,1,10)<?',
      [memberId, from, until],
    );
    return rows.map((row) => row['day']! as String).toSet();
  }

  Future<List<Map<String, Object?>>> memberAttendanceForDate(
    int memberId,
    DateTime date,
  ) {
    final day = DateTime(
      date.year,
      date.month,
      date.day,
    ).toIso8601String().substring(0, 10);
    return db.query(
      'attendance',
      where: 'member_id=? AND substr(check_in,1,10)=?',
      whereArgs: [memberId, day],
      orderBy: 'check_in',
    );
  }

  Future<void> checkIn(
    int id, {
    required bool allowExpired,
    required String source,
    String handledBy = '',
    String handledByRole = '',
  }) async {
    if (source == 'qr' && !qrAttendanceEnabled) {
      throw StateError('QR attendance is included with the Growth package.');
    }
    final m = await member(id);
    if (m == null) throw StateError('Member not found.');
    if (m['status'] == 'FROZEN') throw StateError('Membership is frozen.');
    final now = DateTime.now();
    final day = now.toIso8601String().substring(0, 10);
    if ((m['due_date']! as String).compareTo(day) < 0 && !allowExpired) {
      throw StateError('EXPIRED');
    }
    final sessionStartHour = now.hour < 12 ? 0 : 12;
    await db.transaction((txn) async {
      final sessionVisits = await txn.query(
        'attendance',
        columns: ['check_in', 'status'],
        where: "member_id=? AND substr(check_in,1,10)=? AND status!='ABSENT'",
        whereArgs: [id, day],
      );
      for (final visit in sessionVisits) {
        final previousCheckIn = DateTime.tryParse(
          visit['check_in'] as String? ?? '',
        );
        if (previousCheckIn != null &&
            (previousCheckIn.hour < 12 ? 0 : 12) == sessionStartHour) {
          throw StateError('Already checked in this session.');
        }
      }

      final openVisits = await txn.query(
        'attendance',
        columns: ['id', 'check_in'],
        where: "member_id=? AND check_out=''",
        whereArgs: [id],
      );
      for (final visit in openVisits) {
        final checkIn = DateTime.tryParse(visit['check_in'] as String? ?? '');
        if (checkIn == null ||
            DateTime(
              checkIn.year,
              checkIn.month,
              checkIn.day,
            ).isAtSameMomentAs(DateTime(now.year, now.month, now.day))) {
          throw StateError('Member is already checked in.');
        }
        final dayAfterCheckIn = DateTime(
          checkIn.year,
          checkIn.month,
          checkIn.day + 1,
        );
        if (dayAfterCheckIn.isBefore(now)) {
          await txn.update(
            'attendance',
            {
              'check_out': dayAfterCheckIn.toIso8601String(),
              'status': 'CHECKED_OUT',
            },
            where: "id=? AND check_out=''",
            whereArgs: [visit['id']],
          );
        } else {
          throw StateError('Member is already checked in.');
        }
      }

      await txn.insert('attendance', {
        'id': newCloudSafeId(),
        'member_id': id,
        'check_in': now.toIso8601String(),
        'source': source,
        'handled_by': handledBy,
        'handled_by_role': handledByRole,
        'status': 'PRESENT',
      });
    });
  }

  /// Checks a member in on the first QR scan, then checks them out when the
  /// same member QR is scanned again at least five minutes later.
  Future<bool> toggleQrAttendance(
    int id, {
    required bool allowExpired,
    String handledBy = '',
    String handledByRole = '',
  }) async {
    if (!qrAttendanceEnabled) {
      throw StateError('QR attendance is included with the Growth package.');
    }
    final m = await member(id);
    if (m == null) throw StateError('Member not found.');

    final now = DateTime.now();
    final day = now.toIso8601String().substring(0, 10);
    return db.transaction((txn) async {
      final openVisits = await txn.query(
        'attendance',
        columns: ['id', 'check_in'],
        where: "member_id=? AND check_out='' AND status!='ABSENT'",
        whereArgs: [id],
        orderBy: 'check_in DESC',
      );

      for (final visit in openVisits) {
        final checkIn = DateTime.tryParse(visit['check_in'] as String? ?? '');
        if (checkIn == null) continue;
        final sameDay =
            checkIn.year == now.year &&
            checkIn.month == now.month &&
            checkIn.day == now.day;
        if (sameDay) {
          if (now.difference(checkIn) < const Duration(minutes: 5)) {
            throw StateError('Scan again after 5 minutes to check out.');
          }
          await txn.update(
            'attendance',
            {
              'check_out': now.toIso8601String(),
              'status': 'CHECKED_OUT',
              if (handledBy.isNotEmpty) 'handled_by': handledBy,
              if (handledByRole.isNotEmpty) 'handled_by_role': handledByRole,
            },
            where: "id=? AND check_out=''",
            whereArgs: [visit['id']],
          );
          return true;
        }

        final dayAfterCheckIn = DateTime(
          checkIn.year,
          checkIn.month,
          checkIn.day + 1,
        );
        if (dayAfterCheckIn.isBefore(now)) {
          await txn.update(
            'attendance',
            {
              'check_out': dayAfterCheckIn.toIso8601String(),
              'status': 'CHECKED_OUT',
            },
            where: "id=? AND check_out=''",
            whereArgs: [visit['id']],
          );
        } else {
          throw StateError('Member is already checked in.');
        }
      }

      if (m['status'] == 'FROZEN') throw StateError('Membership is frozen.');
      if ((m['due_date']! as String).compareTo(day) < 0 && !allowExpired) {
        throw StateError('EXPIRED');
      }

      final sessionStartHour = now.hour < 12 ? 0 : 12;
      final sessionVisits = await txn.query(
        'attendance',
        columns: ['check_in', 'status'],
        where: "member_id=? AND substr(check_in,1,10)=? AND status!='ABSENT'",
        whereArgs: [id, day],
      );
      for (final visit in sessionVisits) {
        final previousCheckIn = DateTime.tryParse(
          visit['check_in'] as String? ?? '',
        );
        if (previousCheckIn != null &&
            (previousCheckIn.hour < 12 ? 0 : 12) == sessionStartHour) {
          throw StateError('Already checked in this session.');
        }
      }

      await txn.insert('attendance', {
        'id': newCloudSafeId(),
        'member_id': id,
        'check_in': now.toIso8601String(),
        'source': 'qr',
        'handled_by': handledBy,
        'handled_by_role': handledByRole,
        'status': 'PRESENT',
      });
      return false;
    });
  }

  Future<void> checkOut(
    int attendanceId, {
    String handledBy = '',
    String handledByRole = '',
  }) async {
    await db.update(
      'attendance',
      {
        'check_out': DateTime.now().toIso8601String(),
        'status': 'CHECKED_OUT',
        if (handledBy.isNotEmpty) 'handled_by': handledBy,
        if (handledByRole.isNotEmpty) 'handled_by_role': handledByRole,
      },
      where: "id=? AND check_out=''",
      whereArgs: [attendanceId],
    );
  }

  Future<void> markAbsent(
    int memberId, {
    String handledBy = '',
    String handledByRole = '',
    DateTime? date,
  }) async {
    final targetDate = date ?? DateTime.now();
    final day = DateTime(
      targetDate.year,
      targetDate.month,
      targetDate.day,
    ).toIso8601String().substring(0, 10);
    final existing = await db.query(
      'attendance',
      where: 'member_id=? AND substr(check_in,1,10)=?',
      whereArgs: [memberId, day],
    );
    if (existing.isNotEmpty) {
      await db.update(
        'attendance',
        {
          'status': 'ABSENT',
          'handled_by': handledBy,
          'handled_by_role': handledByRole,
        },
        where: 'id=?',
        whereArgs: [existing.first['id']],
      );
    } else {
      await db.insert('attendance', {
        'id': newCloudSafeId(),
        'member_id': memberId,
        'check_in': DateTime(
          targetDate.year,
          targetDate.month,
          targetDate.day,
          9,
          0,
        ).toIso8601String(),
        'check_out': DateTime(
          targetDate.year,
          targetDate.month,
          targetDate.day,
          9,
          0,
        ).toIso8601String(),
        'source': 'manual',
        'handled_by': handledBy,
        'handled_by_role': handledByRole,
        'status': 'ABSENT',
      });
    }
  }

  Future<void> updateAttendanceTimes(
    int attendanceId, {
    required DateTime checkIn,
    required DateTime? checkOut,
  }) async {
    if (checkOut != null && !checkOut.isAfter(checkIn)) {
      throw ArgumentError('Check-out must be after check-in.');
    }
    final updated = await db.update(
      'attendance',
      {
        'check_in': checkIn.toIso8601String(),
        'check_out': checkOut?.toIso8601String() ?? '',
      },
      where: 'id=?',
      whereArgs: [attendanceId],
    );
    if (updated == 0) throw StateError('Visit record no longer exists.');
  }

  Future<void> markPresent(
    int memberId, {
    String handledBy = '',
    String handledByRole = '',
    DateTime? date,
  }) async {
    final targetDate = date ?? DateTime.now();
    final day = DateTime(
      targetDate.year,
      targetDate.month,
      targetDate.day,
    ).toIso8601String().substring(0, 10);
    final existing = await db.query(
      'attendance',
      where: 'member_id=? AND substr(check_in,1,10)=?',
      whereArgs: [memberId, day],
    );
    if (existing.isNotEmpty) {
      await db.update(
        'attendance',
        {
          'status': 'PRESENT',
          if (handledBy.isNotEmpty) 'handled_by': handledBy,
          if (handledByRole.isNotEmpty) 'handled_by_role': handledByRole,
        },
        where: 'id=?',
        whereArgs: [existing.first['id']],
      );
    } else {
      final now = DateTime.now();
      final checkInAt = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
        now.hour,
        now.minute,
        now.second,
      );
      await db.insert('attendance', {
        'id': newCloudSafeId(),
        'member_id': memberId,
        'check_in': checkInAt.toIso8601String(),
        'check_out': '',
        'source': 'manual',
        'handled_by': handledBy,
        'handled_by_role': handledByRole,
        'status': 'PRESENT',
      });
    }
  }

  Future<void> recordAttendanceWithTimes({
    required int memberId,
    required DateTime date,
    required DateTime checkIn,
    DateTime? checkOut,
    String source = 'qr',
    String handledBy = '',
    String handledByRole = '',
  }) async {
    if (checkOut != null && !checkOut.isAfter(checkIn)) {
      throw ArgumentError('Check-out time must be after check-in time.');
    }
    final day = DateTime(
      date.year,
      date.month,
      date.day,
    ).toIso8601String().substring(0, 10);
    final existing = await db.query(
      'attendance',
      where: 'member_id=? AND substr(check_in,1,10)=?',
      whereArgs: [memberId, day],
      limit: 1,
    );
    final status = checkOut == null ? 'PRESENT' : 'CHECKED_OUT';
    if (existing.isNotEmpty) {
      await db.update(
        'attendance',
        {
          'check_in': checkIn.toIso8601String(),
          'check_out': checkOut?.toIso8601String() ?? '',
          'source': source,
          'status': status,
          if (handledBy.isNotEmpty) 'handled_by': handledBy,
          if (handledByRole.isNotEmpty) 'handled_by_role': handledByRole,
        },
        where: 'id=?',
        whereArgs: [existing.first['id']],
      );
    } else {
      await db.insert('attendance', {
        'id': newCloudSafeId(),
        'member_id': memberId,
        'check_in': checkIn.toIso8601String(),
        'check_out': checkOut?.toIso8601String() ?? '',
        'source': source,
        'handled_by': handledBy,
        'handled_by_role': handledByRole,
        'status': status,
      });
    }
  }

  Future<Map<String, Object?>?> todayStaffAttendance(int staffId) async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final rows = await db.query(
      'staff_attendance',
      where: 'staff_id=? AND substr(check_in,1,10)=?',
      whereArgs: [staffId, today],
      orderBy: 'check_in DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> staffCheckIn(
    int staffId, {
    required String staffName,
    required String staffCode,
  }) async {
    final now = DateTime.now();
    final day = now.toIso8601String().substring(0, 10);
    final existing = await db.query(
      'staff_attendance',
      where: "staff_id=? AND substr(check_in,1,10)=? AND check_out=''",
      whereArgs: [staffId, day],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError('Already checked in.');
    }
    final checkInIso = now.toIso8601String();
    await db.insert('staff_attendance', {
      'id': newCloudSafeId(),
      'staff_id': staffId,
      'staff_name': staffName,
      'staff_code': staffCode,
      'check_in': checkInIso,
      'check_out': '',
      'status': 'CHECKED_IN',
    });
    final slug = staffName.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '_',
    );
    await setSetting(
      'staff.attendance.$day.${slug}_$staffId',
      jsonEncode({
        'staff_id': staffId,
        'staff_name': staffName,
        'staff_code': staffCode,
        'date': day,
        'check_in': checkInIso,
        'check_out': '',
        'status': 'CHECKED_IN',
      }),
    );
  }

  Future<void> staffCheckOut(int staffId) async {
    final now = DateTime.now();
    final day = now.toIso8601String().substring(0, 10);
    final existing = await db.query(
      'staff_attendance',
      where: "staff_id=? AND substr(check_in,1,10)=? AND check_out=''",
      whereArgs: [staffId, day],
      orderBy: 'check_in DESC',
      limit: 1,
    );
    if (existing.isEmpty) {
      throw StateError('No active check-in found for today.');
    }
    final row = existing.first;
    final checkOutIso = now.toIso8601String();
    await db.update(
      'staff_attendance',
      {'check_out': checkOutIso, 'status': 'CHECKED_OUT'},
      where: 'id=?',
      whereArgs: [row['id']],
    );
    final staffName = (row['staff_name'] as String? ?? 'Staff').trim();
    final slug = staffName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    await setSetting(
      'staff.attendance.$day.${slug}_$staffId',
      jsonEncode({
        'staff_id': staffId,
        'staff_name': staffName,
        'staff_code': row['staff_code'] ?? '',
        'date': day,
        'check_in': row['check_in'] ?? '',
        'check_out': checkOutIso,
        'status': 'CHECKED_OUT',
      }),
    );
  }

  Future<List<Map<String, Object?>>> staffAttendanceForDate(
    DateTime date,
  ) async {
    final day = DateTime(
      date.year,
      date.month,
      date.day,
    ).toIso8601String().substring(0, 10);
    final localRows = await db.query(
      'staff_attendance',
      where: 'substr(check_in,1,10)=?',
      whereArgs: [day],
      orderBy: 'check_in DESC',
    );
    final merged = <String, Map<String, Object?>>{};
    for (final row in localRows) {
      final key =
          '${(row['staff_name'] as String? ?? '').toLowerCase()}_${row['staff_id']}';
      merged[key] = Map<String, Object?>.from(row);
    }
    final syncedSettings = await db.query(
      'settings',
      where: 'key LIKE ?',
      whereArgs: ['staff.attendance.$day.%'],
    );
    for (final s in syncedSettings) {
      try {
        final decoded =
            jsonDecode(s['value'] as String) as Map<String, Object?>;
        final name = (decoded['staff_name'] as String? ?? '').toLowerCase();
        final id = (decoded['staff_id'] as num?)?.toInt() ?? 0;
        final key = '${name}_$id';
        if (!merged.containsKey(key)) {
          merged[key] = decoded;
        }
      } catch (_) {}
    }
    final list = merged.values.toList();
    list.sort(
      (a, b) => ((b['check_in'] as String?) ?? '').compareTo(
        (a['check_in'] as String?) ?? '',
      ),
    );
    return list;
  }

  Future<List<Map<String, Object?>>> allAttendanceRecords() => db.rawQuery(
    '''SELECT a.*, m.name AS member_name, m.member_code, m.phone AS member_phone
    FROM attendance a
    JOIN members m ON m.id=a.member_id
    ORDER BY a.check_in DESC LIMIT 10000''',
  );

  Future<List<Map<String, Object?>>> allPaymentsWithDetails() => db.rawQuery(
    '''SELECT p.*, m.name AS member_name, m.member_code, m.phone AS member_phone, pl.name AS plan_name
    FROM payments p
    JOIN members m ON m.id=p.member_id
    JOIN plans pl ON pl.id=p.plan_id
    ORDER BY p.paid_at DESC LIMIT 10000''',
  );

  Future<List<Map<String, Object?>>> attendanceHistory(int id) => db.query(
    'attendance',
    where: 'member_id=?',
    whereArgs: [id],
    orderBy: 'check_in DESC',
    limit: 500,
  );

  static const int maxActiveReminderRules = 2;

  Future<List<Map<String, Object?>>> reminderRules() =>
      db.query('reminder_rules', orderBy: 'offset_days DESC');

  Future<int> activeReminderRulesCount({int? excludeId}) async {
    final rows = await db.query(
      'reminder_rules',
      columns: ['id'],
      where: excludeId == null ? 'enabled=1' : 'enabled=1 AND id!=?',
      whereArgs: excludeId == null ? null : [excludeId],
    );
    return rows.length;
  }

  Future<void> setReminderRule(int id, bool enabled) async {
    if (enabled) {
      final activeCount = await activeReminderRulesCount(excludeId: id);
      if (activeCount >= maxActiveReminderRules) {
        throw StateError(
          'Maximum $maxActiveReminderRules reminder rules can be active at a time. Turn one off first.',
        );
      }
    }
    await db.update(
      'reminder_rules',
      {'enabled': enabled ? 1 : 0},
      where: 'id=?',
      whereArgs: [id],
    );
  }

  Future<void> saveReminderRule(Map<String, Object?> data, {int? id}) async {
    final values = Map<String, Object?>.from(data);
    final wantsEnabled = values['enabled'] == 1 || values['enabled'] == true;
    if (wantsEnabled) {
      final activeCount = await activeReminderRulesCount(excludeId: id);
      if (activeCount >= maxActiveReminderRules) {
        values['enabled'] = 0;
      }
    }
    if (id == null) {
      values['id'] = newCloudSafeId();
      await db.insert(
        'reminder_rules',
        values,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } else {
      await db.update('reminder_rules', values, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> deleteReminderRule(int id) async {
    await db.delete('reminder_rules', where: 'id=?', whereArgs: [id]);
  }

  Future<void> deletePayment(int paymentId) async {
    await db.delete('payments', where: 'id=?', whereArgs: [paymentId]);
  }

  Future<void> setSetting(String key, String value) async {
    await db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (key == 'gym.logo_image.v1') {
      setCustomGymLogoBase64(value);
    }
  }

  Future<String> setting(String key, String fallback) async {
    final rows = await db.query(
      'settings',
      where: 'key=?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? fallback : rows.first['value']! as String;
  }

  static String formatSessionTimeStr(String timeStr) {
    if (timeStr.isEmpty) return '';
    final parts = timeStr.split(':');
    if (parts.length < 2) return timeStr;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return timeStr;
    final dt = DateTime(2026, 1, 1, hour, minute);
    return DateFormat('h:mm a').format(dt);
  }

  Future<Map<String, dynamic>> trainingSessionsFullConfig() async {
    final raw = await setting('gym.training_sessions_config_v2.v1', '');
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
      } catch (_) {}
    }

    final rawOld = await setting(
      'gym.training_session_labels.v1',
      jsonEncode(defaultTrainingSessionLabels),
    );
    Map<String, String> oldLabels = Map.from(defaultTrainingSessionLabels);
    try {
      final decoded = jsonDecode(rawOld);
      if (decoded is Map) {
        for (final k in decoded.keys) {
          oldLabels[k.toString()] = decoded[k].toString();
        }
      }
    } catch (_) {}

    final List<Map<String, String>> initialSessions = [];
    oldLabels.forEach((id, name) {
      initialSessions.add({
        'id': id,
        'name': name,
        'startTime': id == 'AM'
            ? '06:00'
            : id == 'PM'
            ? '16:00'
            : '06:00',
        'endTime': id == 'AM'
            ? '11:00'
            : id == 'PM'
            ? '21:00'
            : '21:00',
      });
    });

    return {'show_time': false, 'sessions': initialSessions};
  }

  Future<Map<String, String>> trainingSessionLabels() async {
    final config = await trainingSessionsFullConfig();
    final showTime = config['show_time'] == true;
    final rawList = config['sessions'] as List? ?? [];
    final map = <String, String>{};

    for (final item in rawList) {
      if (item is Map) {
        final id = (item['id'] as String? ?? '').trim();
        final name = (item['name'] as String? ?? id).trim();
        final start = (item['startTime'] as String? ?? '').trim();
        final end = (item['endTime'] as String? ?? '').trim();

        if (id.isEmpty) continue;

        if (showTime && start.isNotEmpty && end.isNotEmpty) {
          final sFormatted = formatSessionTimeStr(start);
          final eFormatted = formatSessionTimeStr(end);
          map[id] = '$name ($sFormatted – $eFormatted)';
        } else {
          map[id] = name.isNotEmpty ? name : id;
        }
      }
    }

    if (map.isEmpty) return defaultTrainingSessionLabels;
    return map;
  }

  Future<void> setTrainingSessionLabels(Map<String, String> labels) async {
    final normalized = {
      for (final key in defaultTrainingSessionLabels.keys)
        key: labels[key]?.trim().isNotEmpty == true
            ? labels[key]!.trim()
            : defaultTrainingSessionLabels[key]!,
    };
    await setSetting('gym.training_session_labels.v1', jsonEncode(normalized));
  }

  Future<void> saveTrainingSessionConfig({
    required bool showTime,
    required List<Map<String, String>> sessions,
  }) async {
    final config = {'show_time': showTime, 'sessions': sessions};
    await setSetting('gym.training_sessions_config_v2.v1', jsonEncode(config));

    final labelsMap = <String, String>{};
    for (final s in sessions) {
      final id = s['id'] ?? '';
      final name = s['name'] ?? id;
      if (id.isNotEmpty) labelsMap[id] = name;
    }
    await setSetting('gym.training_session_labels.v1', jsonEncode(labelsMap));
  }

  Future<Map<String, Object?>> backupData() async {
    const tables = [
      'gym_profile',
      'users',
      'plans',
      'members',
      'payments',
      'membership_history',
      'attendance',
      'reminder_rules',
      'notification_log',
      'settings',
    ];
    final result = <String, Object?>{
      'schemaVersion': 1,
      'createdAt': DateTime.now().toIso8601String(),
    };
    for (final table in tables) {
      result[table] = await db.query(table);
    }
    return result;
  }

  Future<void> restoreData(Map<String, Object?> backup) async {
    if (backup['schemaVersion'] != 1) {
      throw FormatException('Unsupported backup version.');
    }
    const tables = [
      'notification_log',
      'attendance',
      'membership_history',
      'payments',
      'members',
      'plans',
      'users',
      'reminder_rules',
      'settings',
      'gym_profile',
    ];
    await db.transaction((txn) async {
      for (final table in tables) {
        final rows = (backup[table] as List<Object?>?) ?? <Object?>[];
        if (rows.length > 200000) {
          throw FormatException('Backup record limit exceeded.');
        }
        await txn.delete(table);
        for (final row in rows) {
          await txn.insert(table, Map<String, Object?>.from(row! as Map));
        }
      }
    });
  }

  /// Seeds initial sample members, payments, and attendance so the user
  /// can immediately see members, dues, attendance, and payments in Firestore.
  Future<void> seedDemoData() async {
    final existing = await members(filter: 'All');
    if (existing.isNotEmpty) return;

    final planList = await plans();
    final planId = planList.isNotEmpty ? (planList.first['id'] as int) : 1;
    final now = DateTime.now();
    final today = now.toIso8601String().substring(0, 10);
    final pastDue = now
        .subtract(const Duration(days: 3))
        .toIso8601String()
        .substring(0, 10);
    final nextMonth = now
        .add(const Duration(days: 27))
        .toIso8601String()
        .substring(0, 10);

    // 1. Active member with paid fees
    final m1 = await saveMember({
      'name': 'Rahul Sharma',
      'phone': '9876543210',
      'email': 'rahul.sharma@example.com',
      'gender': 'Male',
      'join_date': now
          .subtract(const Duration(days: 30))
          .toIso8601String()
          .substring(0, 10),
      'plan_id': planId,
      'due_date': nextMonth,
      'status': 'ACTIVE',
    });
    await recordPayment(
      memberId: m1,
      amountMinor: 150000,
      mode: 'UPI',
      note: 'Monthly membership fee',
    );
    await checkIn(m1, allowExpired: true, source: 'manual');

    // 2. Member with fees due / overdue
    final m2 = await saveMember({
      'name': 'Priya Patel',
      'phone': '9876543211',
      'email': 'priya.patel@example.com',
      'gender': 'Female',
      'join_date': now
          .subtract(const Duration(days: 60))
          .toIso8601String()
          .substring(0, 10),
      'plan_id': planId,
      'due_date': pastDue,
      'status': 'ACTIVE',
    });
    await checkIn(m2, allowExpired: true, source: 'manual');

    // 3. New join member
    final m3 = await saveMember({
      'name': 'Amit Verma',
      'phone': '9876543212',
      'email': 'amit.v@example.com',
      'gender': 'Male',
      'join_date': today,
      'plan_id': planId,
      'due_date': nextMonth,
      'status': 'ACTIVE',
    });
    await recordPayment(
      memberId: m3,
      amountMinor: 150000,
      mode: 'Cash',
      note: 'Admission & Monthly plan',
    );
  }
}
