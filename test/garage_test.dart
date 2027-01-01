import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_carro/garage.dart';

class MemoryGarage implements GarageStorage {
  String? data;
  bool failRead = false, failWrite = false;
  Completer<void>? gate;
  @override Future<GarageSnapshot> read() async {
    if (failRead) throw const FormatException('read');
    return data == null ? GarageSnapshot() : GarageSnapshot.decode(data!);
  }
  @override Future<void> write(GarageSnapshot s) async {
    if (gate != null) await gate!.future;
    if (failWrite) throw StateError('write');
    data = s.encode();
  }
}
Vehicle v(String id) => Vehicle(id: id, kind: 'car', make: 'Fiat', model: 'Siena', year: 2012);
void main() {
  test('create, select, reopen, remove active and final vehicle', () async {
    final store = MemoryGarage(); final a = GarageController(store); await a.load();
    await a.save(v('a'), editing: false); await a.save(v('b'), editing: false);
    await a.select('b'); a.dispose();
    final b = GarageController(store); await b.load();
    expect(b.snapshot!.activeId, 'b'); expect(b.snapshot!.welcomed, true);
    await b.remove('b'); expect(b.snapshot!.activeId, 'a');
    await b.remove('a'); expect(b.snapshot!.activeId, isNull); b.dispose();
  });
  test('failed write does not change visible or persisted state', () async {
    final store = MemoryGarage(); final g = GarageController(store); await g.load();
    await g.save(v('a'), editing: false); final before = store.data;
    store.failWrite = true;
    await expectLater(g.save(v('b'), editing: false), throwsStateError);
    expect(store.data, before); expect(g.snapshot!.vehicles.length, 1); expect(g.busy, false); g.dispose();
  });
  test('failed read blocks writes and retry recovers', () async {
    final store = MemoryGarage()..data = '{invalid'; final g = GarageController(store); await g.load();
    expect(g.loadFailed, true); await expectLater(g.welcome(), throwsStateError);
    expect(store.data, '{invalid'); store.data = null; await g.load();
    expect(g.loadFailed, false); g.dispose();
  });
  test('duplicate concurrent save is rejected before commit', () async {
    final store = MemoryGarage(); final g = GarageController(store); await g.load();
    store.gate = Completer<void>(); final pending = g.save(v('a'), editing: false);
    await expectLater(g.save(v('a'), editing: false), throwsStateError);
    expect(g.snapshot!.vehicles, isEmpty); store.gate!.complete(); await pending;
    expect(g.snapshot!.vehicles.length, 1); g.dispose();
  });
  test('odometer correction explicit, scoped and persisted', () async {
    final store = MemoryGarage(); final g = GarageController(store); await g.load();
    await g.save(v('a'), editing: false); await g.save(v('b'), editing: false);
    await g.updateOdometer('a', 100); await expectLater(g.updateOdometer('a', 99), throwsStateError);
    await g.updateOdometer('a', 99, correction: true);
    expect((await store.read()).vehicles.first.odometer, 99);
    expect((await store.read()).vehicles.last.odometer, isNull); g.dispose();
  });
  test('invalid records and unknown schema fail closed', () {
    expect(() => GarageSnapshot(vehicles: [v('a'), v('a')], activeId: 'a'), throwsFormatException);
    expect(() => GarageSnapshot.decode('{"schema":3}'), throwsFormatException);
    expect(() => v('a').withOdometer(-1, DateTime.now()), throwsFormatException);
  });
}
