import 'dart:convert';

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
    this.welcomed = false}) : vehicles = List.unmodifiable(vehicles) {
    final ids = this.vehicles.map((v) => v.id).toSet();
    if (ids.length != this.vehicles.length ||
        (ids.isEmpty ? activeId != null : !ids.contains(activeId))) {
      throw const FormatException('Garagem inconsistente');
    }
  }
  final List<Vehicle> vehicles;
  final String? activeId;
  final bool welcomed;
  Vehicle? get active => activeId == null ? null : vehicles.firstWhere((v) => v.id == activeId);
  String encode() => jsonEncode({'schema': 1, 'welcomed': welcomed,
    'activeId': activeId, 'vehicles': vehicles.map((v) => v.toJson()).toList()});
  factory GarageSnapshot.decode(String raw) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    if (j['schema'] != 1) throw const FormatException('Versão não suportada');
    return GarageSnapshot(welcomed: j['welcomed'] as bool,
      activeId: j['activeId'] as String?, vehicles: (j['vehicles'] as List)
        .map((v) => Vehicle.fromJson(v as Map<String, dynamic>)).toList());
  }
}

abstract interface class GarageStorage {
  Future<GarageSnapshot> read();
  Future<void> write(GarageSnapshot snapshot);
}

/// A single SQLite transaction commits the vehicle list and its active ID.
class SqliteGarageStorage implements GarageStorage {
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
    p.join(await getDatabasesPath(), 'miau_carro.db'), version: 1,
    onCreate: (db, version) async {
      await db.execute('CREATE TABLE garage (id INTEGER PRIMARY KEY CHECK(id = 1), payload TEXT NOT NULL)');
    });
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
      await storage.write(next);
      snapshot = next;
    } finally { busy = false; _emit(); }
  }
  Future<void> welcome() => _change((s) => GarageSnapshot(vehicles: s.vehicles,
    activeId: s.activeId, welcomed: true));
  Future<void> save(Vehicle v, {required bool editing}) => _change((s) {
    final index = s.vehicles.indexWhere((item) => item.id == v.id);
    if (editing != (index >= 0)) throw StateError('Identidade inválida');
    final items = [...s.vehicles];
    if (editing) { items[index] = v; } else { items.add(v); }
    return GarageSnapshot(vehicles: items, activeId: s.activeId ?? v.id, welcomed: true);
  });
  Future<void> select(String id) => _change((s) => GarageSnapshot(
    vehicles: s.vehicles, activeId: id, welcomed: s.welcomed));
  Future<void> remove(String id) => _change((s) {
    if (!s.vehicles.any((v) => v.id == id)) throw StateError('Veículo ausente');
    final items = s.vehicles.where((v) => v.id != id).toList();
    return GarageSnapshot(vehicles: items,
      activeId: s.activeId == id ? (items.isEmpty ? null : items.first.id) : s.activeId,
      welcomed: s.welcomed);
  });
  Future<void> updateOdometer(String id, int km, {bool correction = false, DateTime? now}) => _change((s) {
    final v = s.vehicles.firstWhere((v) => v.id == id);
    if (!correction && v.odometer != null && km < v.odometer!) {
      throw StateError('Correção explícita necessária');
    }
    final updated = v.withOdometer(km, now ?? DateTime.now());
    return GarageSnapshot(vehicles: s.vehicles.map((x) => x.id == id ? updated : x).toList(),
      activeId: s.activeId, welcomed: s.welcomed);
  });
}
