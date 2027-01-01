import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_carro/care.dart';
import 'package:miau_carro/expenses.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/records.dart';
import 'garage_test.dart' show MemoryGarage, v;

VehicleRecord doc(String id, {String? vehicle = 'a', int revision = 0, bool renewed = false}) =>
  VehicleRecord(id: id, kind: 'document', title: vehicle == null ? 'CNH' : 'IPVA',
    day: '2027-02-01', documentKind: vehicle == null ? 'cnh' : 'ipva',
    vehicleId: vehicle, revision: revision, renewed: renewed, leadDays: 15);
ExpenseEntry expense() => ExpenseEntry(id: 'e', vehicleId: 'a', day: '2027-01-01',
  category: 'maintenance', cents: 2000, createdAt: DateTime(2027, 1, 1));

void main() {
  test('document uses explicit civil due date; renewed stops attention', () {
    final d = doc('d');
    expect(d.needsAttention(DateTime(2027, 1, 16)), isFalse);
    expect(d.needsAttention(DateTime(2027, 1, 17)), isTrue);
    expect(d.daysUntil(DateTime(2027, 2, 2)), -1);
    expect(doc('d', renewed: true).needsAttention(DateTime(2027, 2, 2)), isFalse);
    expect(() => VehicleRecord(id: 'x', kind: 'document', title: 'CNH', day: '2027-02-01',
      vehicleId: 'a', documentKind: 'cnh'), throwsFormatException);
  });
  test('checklist keeps problems separate and defaults differ by vehicle', () {
    final a = defaultTripChecks(motorcycle: false);
    final b = defaultTripChecks(motorcycle: true);
    expect(a.any((c) => c.id == 'spare'), isTrue);
    expect(b.any((c) => c.id == 'spare'), isFalse);
    expect(b.any((c) => c.id == 'chain'), isTrue);
    expect(a.every((c) => c.state == 'pending'), isTrue);
    final trip = VehicleRecord(id: 't', vehicleId: 'a', kind: 'trip', title: 'Viagem',
      day: '2027-01-02', checks: a);
    final checks = [...trip.checks];
    checks[0] = checks[0].withState('problem');
    final next = trip.withChecks(checks);
    expect(next.revision, 1);
    expect(next.checks.first.state, 'problem');
    expect(trip.checks.first.state, 'pending');
    expect(VehicleRecord.fromJson(next.toJson()).checks.first.state, 'problem');
  });
  test('attachment validates bounded metadata and rejects traversal or MIME mismatch', () {
    const id = '0123456789abcdef0123456789abcdef.pdf';
    final a = RecordAttachment(id: id, name: 'Nota.pdf', mime: 'application/pdf', bytes: 123);
    expect(RecordAttachment.fromJson(a.toJson()).id, id);
    expect(() => RecordAttachment(id: '../nota.pdf', name: 'nota', mime: 'application/pdf', bytes: 1), throwsFormatException);
    expect(() => RecordAttachment(id: id, name: 'nota', mime: 'image/png', bytes: 1), throwsFormatException);
    expect(() => RecordAttachment(id: id, name: 'nota', mime: 'application/pdf', bytes: 10485761), throwsFormatException);
  });
  test('migration from v3 preserves expenses and care; truncated v4 rejected', () {
    final task = CareTask(id: 'c', vehicleId: 'a', title: 'Óleo', intervalDays: 7, dueDay: '2027-01-02');
    final snapshot = GarageSnapshot(vehicles: [v('a')], activeId: 'a',
      careTasks: [task], expenses: [expense()]);
    final data = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    data['schema'] = 3;
    data.remove('records');
    final migrated = GarageSnapshot.decode(jsonEncode(data));
    expect(migrated.careTasks.single.id, 'c');
    expect(migrated.expenses.single.cents, 2000);
    expect(migrated.records, isEmpty);
    data['schema'] = 4;
    expect(() => GarageSnapshot.decode(jsonEncode(data)), throwsFormatException);
  });
  test('records survive other writes, personal CNH survives vehicle deletion', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await g.save(v('b'), editing: false);
    await g.saveRecord(doc('d'));
    await g.saveRecord(doc('p', vehicle: null));
    await g.saveRecord(doc('b-doc', vehicle: 'b'));
    await g.saveExpense(expense(), now: DateTime(2027, 1, 1, 12));
    await g.saveCare(CareTask(id: 'c', vehicleId: 'a', title: 'Óleo', intervalDays: 7, dueDay: '2027-01-02'));
    await g.updateOdometer('a', 500);
    await g.select('b');
    await g.saveRecord(doc('d', revision: 1, renewed: true), expectedRevision: 0);
    await expectLater(g.removeRecord('d', 0), throwsStateError);
    g.dispose();
    final reopened = GarageController(store);
    await reopened.load();
    expect(reopened.snapshot!.records.length, 3);
    expect(reopened.snapshot!.careTasks.length, 1);
    expect(reopened.snapshot!.expenses.length, 1);
    await reopened.remove('a');
    expect(reopened.snapshot!.records.map((r) => r.id).toSet(), {'p', 'b-doc'});
    await reopened.remove('b');
    expect(reopened.snapshot!.records.single.id, 'p');
    reopened.dispose();
  });
  test('failed save preserves snapshot and rejects duplicates or stale edits', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    store.failWrite = true;
    await expectLater(g.saveRecord(doc('d')), throwsStateError);
    expect(g.snapshot!.records, isEmpty);
    store.failWrite = false;
    await g.saveRecord(doc('d'));
    await expectLater(g.saveRecord(doc('d')), throwsStateError);
    await expectLater(g.saveRecord(doc('d', revision: 2), expectedRevision: 1), throwsStateError);
    expect((await store.read()).records.single.revision, 0);
    g.dispose();
  });
  test('repair reference cost never creates a duplicate expense', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await g.saveRecord(VehicleRecord(id: 'r', vehicleId: 'a', kind: 'repair',
      title: 'Troca de peça', day: '2027-01-01', workshop: 'Oficina', parts: 'Filtro',
      costCents: 2000));
    expect(g.snapshot!.expenses, isEmpty);
    expect((await store.read()).records.single.costCents, 2000);
    g.dispose();
  });
  test('orphan record and repeated attachment cannot enter snapshot', () {
    final file = RecordAttachment(id: '0123456789abcdef0123456789abcdef.png', name: 'foto',
      mime: 'image/png', bytes: 10);
    VehicleRecord issue(String id) => VehicleRecord(id: id, vehicleId: 'a', kind: 'issue',
      title: 'Ruído', day: '2027-01-01', attachments: [file]);
    expect(() => GarageSnapshot(records: [doc('d')]), throwsFormatException);
    expect(() => GarageSnapshot(vehicles: [v('a')], activeId: 'a',
      records: [issue('1'), issue('2')]), throwsFormatException);
  });
}
