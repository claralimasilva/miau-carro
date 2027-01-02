import 'dart:convert';
import 'care.dart';
import 'expenses.dart';
import 'records.dart';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class Vehicle {
  Vehicle({required this.id, required this.kind, required this.make,
    required this.model, this.year, this.nickname = '', this.transmission = '',
    this.odometer, this.odometerAt}) {
    if (id.isEmpty || !['car', 'motorcycle'].contains(kind) ||
        make.trim().isEmpty || model.trim().isEmpty ||
        (year != null && (year! < 1886 || year! > DateTime.now().year + 1)) ||
        (odometer != null && (odometer! < 0 || odometer! > 9999999)) ||
        ((odometer == null) != (odometerAt == null))) {
      throw const FormatException('Veículo inválido');
    }
  }
  final String id, kind, make, model, nickname, transmission;
  final int? year, odometer;
  final DateTime? odometerAt;
  String get name => nickname.trim().isEmpty ? '$make $model' : nickname;
  Map<String, Object?> toJson() => {'id': id, 'kind': kind, 'make': make,
    'model': model, 'year': year, 'nickname': nickname,
    'transmission': transmission, 'odometer': odometer,
    'odometerAt': odometerAt?.toIso8601String()};
  factory Vehicle.fromJson(Map<String, dynamic> j) => Vehicle(
    id: j['id'] as String, kind: j['kind'] as String, make: j['make'] as String,
    model: j['model'] as String, year: j['year'] as int?,
    nickname: j['nickname'] as String, transmission: j['transmission'] as String,
    odometer: j['odometer'] as int?, odometerAt: j['odometerAt'] == null
      ? null : DateTime.parse(j['odometerAt'] as String));
  Vehicle withOdometer(int km, DateTime now) => Vehicle(id: id, kind: kind,
    make: make, model: model, year: year, nickname: nickname,
    transmission: transmission, odometer: km, odometerAt: now.toUtc());
}

class GarageSnapshot {
  GarageSnapshot({List<Vehicle> vehicles = const [], this.activeId,
    this.welcomed = false, List<CareTask> careTasks = const [],
    List<CareRecord> careHistory = const [], List<ExpenseEntry> expenses = const [], List<VehicleRecord> records = const []}) : vehicles = List.unmodifiable(vehicles),
    careTasks = List.unmodifiable(careTasks), careHistory = List.unmodifiable(careHistory), expenses = List.unmodifiable(expenses), records = List.unmodifiable(records) {
    final ids = this.vehicles.map((v) => v.id).toSet();
    if (ids.length != this.vehicles.length ||
        (ids.isEmpty ? activeId != null : !ids.contains(activeId))) {
      throw const FormatException('Garagem inconsistente');
    }
    final tasks = {for (final t in this.careTasks) t.id: t};
    if (tasks.length != this.careTasks.length ||
        this.careTasks.any((t) => !ids.contains(t.vehicleId)) ||
        this.careHistory.map((r) => r.id).toSet().length != this.careHistory.length ||
        this.careHistory.any((r) => tasks[r.taskId]?.vehicleId != r.vehicleId)) {
      throw const FormatException('Histórico de cuidados inconsistente');
    }
    if (this.expenses.map((e) => e.id).toSet().length != this.expenses.length ||
        this.expenses.any((e) => !ids.contains(e.vehicleId))) {
      throw const FormatException('Gastos inconsistentes');
    }
    final attachmentIds = this.records.expand((r) => r.attachments).map((a) => a.id).toList();
    if (this.records.map((r) => r.id).toSet().length != this.records.length ||
        this.records.any((r) => r.vehicleId != null && !ids.contains(r.vehicleId)) ||
        attachmentIds.toSet().length != attachmentIds.length) {
      throw const FormatException('Registros inconsistentes');
    }
  }
  final List<Vehicle> vehicles;
  final List<CareTask> careTasks;
  final List<CareRecord> careHistory;
  final List<ExpenseEntry> expenses;
  final List<VehicleRecord> records;
  final String? activeId;
  final bool welcomed;
  Vehicle? get active => activeId == null ? null : vehicles.firstWhere((v) => v.id == activeId);
  String encode() => jsonEncode({'schema': 4, 'welcomed': welcomed,
    'activeId': activeId, 'vehicles': vehicles.map((v) => v.toJson()).toList(),
    'careTasks': careTasks.map((t) => t.toJson()).toList(),
    'careHistory': careHistory.map((r) => r.toJson()).toList(),
    'expenses': expenses.map((e) => e.toJson()).toList(),
    'records': records.map((r) => r.toJson()).toList()});
  factory GarageSnapshot.decode(String raw) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    if (j['schema'] != 1 && j['schema'] != 2 && j['schema'] != 3 && j['schema'] != 4) {
      throw const FormatException('Versão não suportada');
    }
    if (j['schema'] != 1 && (j['careTasks'] is! List || j['careHistory'] is! List)) {
      throw const FormatException('Cuidados incompletos');
    }
    if ((j['schema'] == 3 || j['schema'] == 4) && j['expenses'] is! List) {
      throw const FormatException('Gastos incompletos');
    }
    if (j['schema'] == 4 && j['records'] is! List) throw const FormatException('Registros incompletos');
    return GarageSnapshot(welcomed: j['welcomed'] as bool,
      activeId: j['activeId'] as String?, vehicles: (j['vehicles'] as List)
        .map((v) => Vehicle.fromJson(v as Map<String, dynamic>)).toList(),
      careTasks: j['schema'] == 1 ? const [] : (j['careTasks'] as List)
        .map((t) => CareTask.fromJson(t as Map<String, dynamic>)).toList(),
      careHistory: j['schema'] == 1 ? const [] : (j['careHistory'] as List)
        .map((r) => CareRecord.fromJson(r as Map<String, dynamic>)).toList(),
      expenses: (j['schema'] == 3 || j['schema'] == 4) ? (j['expenses'] as List)
        .map((e) => ExpenseEntry.fromJson(e as Map<String, dynamic>)).toList() : const [],
      records: j['schema'] == 4 ? (j['records'] as List).map((r) => VehicleRecord.fromJson(r as Map<String, dynamic>)).toList() : const []);
  }
}

abstract interface class GarageStorage {
  Future<GarageSnapshot> read();
  Future<void> write(GarageSnapshot snapshot);
}

/// A single SQLite transaction commits the vehicle list and its active ID.
abstract interface class TripDraftStorage {
  Future<String?> readTripDraft(String vehicleId);
  Future<void> writeTripDraft(String vehicleId, String payload);
  Future<void> deleteTripDraft(String vehicleId);
}

class SqliteGarageStorage implements GarageStorage, TripDraftStorage {
  Future<Database>? _opening;
  Future<Database> _db() async {
    try {
      return await (_opening ??= _open());
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }
  Future<Database> _open() async => openDatabase(
    p.join(await getDatabasesPath(), 'miau_carro.db'), version: 2,
    onCreate: (db, version) async {
      await db.execute('CREATE TABLE garage (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
      await db.execute('CREATE TABLE trip_drafts (vehicle_id TEXT PRIMARY KEY, payload TEXT NOT NULL)');
    },
    onUpgrade: (db, oldVersion, newVersion) async {
      if (oldVersion < 2) {
        await db.execute('CREATE TABLE IF NOT EXISTS trip_drafts (vehicle_id TEXT PRIMARY KEY, payload TEXT NOT NULL)');
      }
    });
  @override
  Future<String?> readTripDraft(String vehicleId) async {
    final rows = await (await _db()).query('trip_drafts', where: 'vehicle_id = ?', whereArgs: [vehicleId]);
    return rows.isEmpty ? null : rows.single['payload'] as String;
  }
  @override
  Future<void> writeTripDraft(String vehicleId, String payload) async {
    await (await _db()).insert('trip_drafts', {'vehicle_id': vehicleId, 'payload': payload}, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  @override
  Future<void> deleteTripDraft(String vehicleId) async {
    await (await _db()).delete('trip_drafts', where: 'vehicle_id = ?', whereArgs: [vehicleId]);
  }
  @override
  Future<GarageSnapshot> read() async {
    final db = await _db();
    final rows = await db.query('garage', where: 'id = 1');
    return rows.isEmpty ? GarageSnapshot() : GarageSnapshot.decode(rows.single['payload'] as String);
  }
  @override
  Future<void> write(GarageSnapshot snapshot) async {
    final db = await _db();
    await db.transaction((txn) async {
      await txn.insert('garage', {'id': 1, 'payload': snapshot.encode()},
        conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }
}

class GarageController extends ChangeNotifier {
  GarageController(this.storage);
  final GarageStorage storage;
  GarageSnapshot? snapshot;
  bool busy = false;
  bool loadFailed = false;
  bool _disposed = false;
  void _emit() { if (!_disposed) notifyListeners(); }
  @override
  void dispose() { _disposed = true; super.dispose(); }
  Future<void> load() async {
    if (busy || _disposed) return;
    busy = true; _emit();
    try {
      snapshot = await storage.read();
      loadFailed = false;
    } catch (_) {
      loadFailed = true;
    } finally { busy = false; _emit(); }
  }
  Future<void> _change(GarageSnapshot Function(GarageSnapshot) transform) async {
    if (_disposed || busy || loadFailed || snapshot == null) {
      throw StateError('Garagem indisponível');
    }
    busy = true; _emit();
    try {
      final next = transform(snapshot!);
      if (!identical(next,snapshot)) {
        await storage.write(next);
        snapshot = next;
      }
    } finally { busy = false; _emit(); }
  }
  /// Explicit full restore, guarded against local changes while a preview was open.
  Future<void> restoreSnapshot(GarageSnapshot restored, String expectedLocal) => _change((s) {
    if (s.encode() != expectedLocal) throw StateError('Garagem mudou durante a restauração');
    return restored;
  });

  Future<void> welcome() => _change((s) => GarageSnapshot(vehicles: s.vehicles,
    activeId: s.activeId, welcomed: true, careTasks: s.careTasks, careHistory: s.careHistory, expenses: s.expenses, records: s.records));
  Future<void> save(Vehicle v, {required bool editing, Vehicle? expected, bool addBasicCare = false, DateTime? now}) => _change((s) {
    final index = s.vehicles.indexWhere((item) => item.id == v.id);
    if (editing != (index >= 0)) throw StateError('Identidade inválida');
    final items = [...s.vehicles];
    if (editing) {
      final current = items[index];
      if (expected != null && (expected.id != current.id ||
          expected.kind != current.kind || expected.make != current.make ||
          expected.model != current.model || expected.year != current.year ||
          expected.nickname != current.nickname || expected.transmission != current.transmission)) {
        throw StateError('Dados do veículo alterados. Reabra a edição.');
      }
      items[index] = Vehicle(id: v.id, kind: v.kind, make: v.make, model: v.model,
        year: v.year, nickname: v.nickname, transmission: v.transmission,
        odometer: current.odometer, odometerAt: current.odometerAt);
    } else { items.add(v); }
    final basics = !editing && addBasicCare ? starterCareTasks(v.id,v.kind,s.careTasks,now??DateTime.now()) : const <CareTask>[];
    return GarageSnapshot(vehicles: items, activeId: s.activeId ?? v.id, welcomed: true, careTasks: [...s.careTasks,...basics], careHistory: s.careHistory, expenses: s.expenses, records: s.records);
  });
  Future<void> addBasicCare(String id,Set<String> selected,{DateTime? now}) => _change((s) {
    final v=s.vehicles.firstWhere((v)=>v.id==id);
    final added=starterCareTasks(id,v.kind,s.careTasks,now??DateTime.now(),selected:selected);
    if (added.isEmpty) return s;
    return _withCare(s,[...s.careTasks,...added],s.careHistory);
  });
  Future<void> select(String id) => _change((s) => GarageSnapshot(
    vehicles: s.vehicles, activeId: id, welcomed: s.welcomed, careTasks: s.careTasks, careHistory: s.careHistory, expenses: s.expenses, records: s.records));
  Future<void> remove(String id) => _change((s) {
    if (!s.vehicles.any((v) => v.id == id)) throw StateError('Veículo ausente');
    final items = s.vehicles.where((v) => v.id != id).toList();
    return GarageSnapshot(vehicles: items,
      activeId: s.activeId == id ? (items.isEmpty ? null : items.first.id) : s.activeId,
      welcomed: s.welcomed,
      careTasks: s.careTasks.where((t) => t.vehicleId != id).toList(),
      careHistory: s.careHistory.where((r) => r.vehicleId != id).toList(),
      expenses: s.expenses.where((e) => e.vehicleId != id).toList(),
      records: s.records.where((r) => r.vehicleId != id).toList());
  });
  Future<void> updateOdometer(String id, int km, {bool correction = false, DateTime? now, Vehicle? expected}) => _change((s) {
    final v = s.vehicles.firstWhere((v) => v.id == id);
    if (correction && expected != null && (expected.id != v.id || expected.odometer != v.odometer || expected.odometerAt != v.odometerAt)) {
      throw StateError('A leitura mudou. Reabra a correção.');
    }
    if (!correction && v.odometer != null && km < v.odometer!) {
      throw StateError('Correção explícita necessária');
    }
    final updated = v.withOdometer(km, now ?? DateTime.now());
    return GarageSnapshot(vehicles: s.vehicles.map((x) => x.id == id ? updated : x).toList(),
      activeId: s.activeId, welcomed: s.welcomed, careTasks: s.careTasks, careHistory: s.careHistory, expenses: s.expenses, records: s.records);
  });

  GarageSnapshot _withCare(GarageSnapshot s, List<CareTask> tasks, List<CareRecord> history) =>
      GarageSnapshot(vehicles: s.vehicles, activeId: s.activeId, welcomed: s.welcomed,
        careTasks: tasks, careHistory: history, expenses: s.expenses, records: s.records);

  Future<void> saveExpense(ExpenseEntry entry, {int? expectedRevision, bool updateKm = false, DateTime? now}) => _change((s) {
    final vehicle = s.vehicles.firstWhere((v) => v.id == entry.vehicleId);
    final at = now ?? DateTime.now();
    if (entry.day.compareTo(civilDay(at.toLocal())) > 0) throw StateError('Data futura');
    final index = s.expenses.indexWhere((e) => e.id == entry.id);
    final items = [...s.expenses];
    if (expectedRevision == null) {
      if (index >= 0 || entry.revision != 0) throw StateError('Gasto duplicado');
      items.add(entry);
    } else {
      if (index < 0 || items[index].revision != expectedRevision ||
          entry.revision != expectedRevision + 1 || items[index].vehicleId != entry.vehicleId ||
          items[index].isFuel != entry.isFuel) {
        throw StateError('Gasto alterado');
      }
      items[index] = entry;
    }
    final vehicles = [...s.vehicles];
    if (updateKm) {
      if (expectedRevision != null || !entry.isFuel || entry.day != civilDay(at.toLocal()) ||
          (vehicle.odometer != null && entry.odometer! < vehicle.odometer!)) {
        throw StateError('Atualização de km inválida');
      }
      vehicles[vehicles.indexOf(vehicle)] = vehicle.withOdometer(entry.odometer!, at);
    }
    return GarageSnapshot(vehicles: vehicles, activeId: s.activeId, welcomed: s.welcomed,
      careTasks: s.careTasks, careHistory: s.careHistory, expenses: items, records: s.records);
  });

  Future<void> removeExpense(String id, int expectedRevision) => _change((s) {
    final entry = s.expenses.firstWhere((e) => e.id == id);
    if (entry.revision != expectedRevision) throw StateError('Gasto alterado');
    return GarageSnapshot(vehicles: s.vehicles, activeId: s.activeId, welcomed: s.welcomed,
      careTasks: s.careTasks, careHistory: s.careHistory,
      expenses: s.expenses.where((e) => e.id != id).toList(), records: s.records);
  });

  GarageSnapshot _withRecords(GarageSnapshot s, List<VehicleRecord> records) =>
      GarageSnapshot(vehicles: s.vehicles, activeId: s.activeId, welcomed: s.welcomed,
        careTasks: s.careTasks, careHistory: s.careHistory, expenses: s.expenses, records: records);

  Future<void> saveRecord(VehicleRecord record, {int? expectedRevision}) => _change((s) {
    final index = s.records.indexWhere((r) => r.id == record.id);
    final items = [...s.records];
    if (expectedRevision == null) {
      if (index >= 0 || record.revision != 0) throw StateError('Registro duplicado');
      items.add(record);
    } else {
      if (index < 0 || items[index].revision != expectedRevision ||
          record.revision != expectedRevision + 1 || items[index].kind != record.kind ||
          items[index].vehicleId != record.vehicleId) {
        throw StateError('Registro alterado');
      }
      items[index] = record;
    }
    return _withRecords(s, items);
  });

  Future<void> removeRecord(String id, int expectedRevision) => _change((s) {
    final item = s.records.firstWhere((r) => r.id == id);
    if (item.revision != expectedRevision) throw StateError('Registro alterado');
    return _withRecords(s, s.records.where((r) => r.id != id).toList());
  });

  Future<void> saveCare(CareTask task, {int? expectedRevision}) => _change((s) {
    final index = s.careTasks.indexWhere((t) => t.id == task.id);
    final tasks = [...s.careTasks];
    if (expectedRevision == null) {
      if (index >= 0 || task.revision != 0 || task.archived) {
        throw StateError('Identidade do lembrete inválida');
      }
      tasks.add(task);
    } else {
      if (index < 0 || tasks[index].archived || tasks[index].vehicleId != task.vehicleId ||
          tasks[index].revision != expectedRevision || task.revision != expectedRevision + 1 ||
          task.archived) {
        throw StateError('Lembrete alterado ou indisponível');
      }
      tasks[index] = task;
    }
    return _withCare(s, tasks, s.careHistory);
  });

  Future<void> archiveCare(String id, int expectedRevision) => _change((s) {
    final task = s.careTasks.firstWhere((t) => t.id == id);
    if (task.archived || task.revision != expectedRevision) {
      throw StateError('Lembrete alterado ou indisponível');
    }
    return _withCare(s, s.careTasks.map((t) => t.id == id ? task.archive() : t).toList(), s.careHistory);
  });

  Future<void> snoozeCare(String id, int expectedRevision, int days, {DateTime? now}) => _change((s) {
    final task = s.careTasks.firstWhere((t) => t.id == id);
    if (task.revision != expectedRevision || task.archived) throw StateError('Lembrete alterado');
    final next = task.snooze((now ?? DateTime.now()).toLocal(), days);
    return _withCare(s, s.careTasks.map((t) => t.id == id ? next : t).toList(), s.careHistory);
  });

  Future<void> completeCare(String id, int expectedRevision, {DateTime? now, String note = ''}) => _change((s) {
    final task = s.careTasks.firstWhere((t) => t.id == id);
    if (task.archived || task.revision != expectedRevision) {
      throw StateError('Lembrete alterado ou indisponível');
    }
    final vehicle = s.vehicles.firstWhere((v) => v.id == task.vehicleId);
    final at = now ?? DateTime.now();
    final local = at.toLocal();
    final next = task.afterCompletion(local, vehicle.odometer);
    final record = CareRecord(
      id: '${task.id}:${task.revision}', taskId: task.id,
      vehicleId: task.vehicleId, title: task.title, day: civilDay(local),
      completedAt: at.toUtc(), odometer: vehicle.odometer, note: note.trim(),
    );
    return _withCare(s, s.careTasks.map((t) => t.id == id ? next : t).toList(),
      [...s.careHistory, record]);
  });
}
