import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_carro/care.dart';
import 'package:miau_carro/garage.dart';
import 'garage_test.dart' show MemoryGarage, v;

CareTask task({String id = 't', String vehicleId = 'a', int revision = 0}) =>
    CareTask(id: id, vehicleId: vehicleId, title: 'Revisão',
      intervalDays: 7, dueDay: '2027-01-08', intervalKm: 1000,
      dueKm: 5000, revision: revision);

void main() {
  test('snooze does not alter deadline; completion clears it', () {
    final t = CareTask(id: 't', vehicleId: 'a', title: 'Óleo',
      intervalDays: 7, dueDay: '2027-01-01', category: 'review',
      leadDays: 1, reminderMinute: 660);
    final delayed = t.snooze(DateTime(2027, 1, 1), 3);
    expect(delayed.dueDay, t.dueDay);
    expect(delayed.isSnoozed(DateTime(2027, 1, 3)), isTrue);
    expect(delayed.isSnoozed(DateTime(2027, 1, 4)), isFalse);
    expect(delayed.status(DateTime(2027, 1, 3), null), CareStatus.due);
    final next = CareTask.fromJson(delayed.toJson()).afterCompletion(DateTime(2027, 1, 3), null);
    expect(next.snoozedUntilDay, isNull);
    expect(next.dueDay, '2027-01-10');
    expect(next.category, 'review');
    expect(next.leadDays, 1);
    expect(next.reminderMinute, 660);
  });
  test('snooze persists without a completion record and rejects old revision', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await g.saveCare(task());
    await g.snoozeCare('t', 0, 3, now: DateTime(2027, 1, 1));
    await expectLater(g.snoozeCare('t', 0, 1), throwsStateError);
    final saved = await store.read();
    expect(saved.careHistory, isEmpty);
    expect(saved.careTasks.single.snoozedUntilDay, '2027-01-04');
    expect(saved.careTasks.single.dueDay, '2027-01-08');
    g.dispose();
  });
  test('either limit wins; unknown odometer is not OK', () {
    final t = task();
    expect(t.status(DateTime(2027, 1, 1), 5000), CareStatus.due);
    expect(t.status(DateTime(2027, 1, 8), 1), CareStatus.due);
    expect(t.status(DateTime(2027, 1, 5), 1), CareStatus.upcoming);
    expect(t.status(DateTime(2027, 1, 1), null), CareStatus.mileageUnknown);
    expect(t.status(DateTime(2027, 1, 1), 2000), CareStatus.scheduled);
  });

  test('completion uses real date and odometer, not old due date', () {
    final t = task().afterCompletion(DateTime(2027, 1, 3), 4200);
    expect(t.dueDay, '2027-01-10');
    expect(t.dueKm, 5200);
    expect(t.revision, 1);
    expect(() => task().afterCompletion(DateTime(2027, 1, 3), null), throwsStateError);
  });

  test('civil day arithmetic survives month and leap day boundaries', () {
    final t = CareTask(id: 'x', vehicleId: 'a', title: 'Óleo',
      intervalDays: 1, dueDay: '2028-02-28');
    expect(t.afterCompletion(DateTime(2028, 2, 28), null).dueDay, '2028-02-29');
    expect(() => parseCivilDay('2027-02-29'), throwsFormatException);
    expect(() => parseCivilDay('2027-1-01'), throwsFormatException);
    expect(() => CareTask(id: 'x', vehicleId: 'a', title: 'Óleo',
      intervalDays: 0, dueDay: '2027-01-01'), throwsFormatException);
  });

  test('legacy snapshot migrates without losing garage or active vehicle', () {
    final legacy = jsonEncode({'schema': 1, 'welcomed': true,
      'activeId': 'a', 'vehicles': [v('a').toJson()]});
    final s = GarageSnapshot.decode(legacy);
    expect(s.activeId, 'a');
    expect(s.welcomed, true);
    expect(s.careTasks, isEmpty);
    expect(s.careHistory, isEmpty);
    expect(jsonDecode(s.encode())['schema'], 3);
    expect(() => GarageSnapshot.decode('{"schema":2}'), throwsFormatException);
  });

  test('care history and next occurrence persist atomically; stale action rejected', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await g.updateOdometer('a', 4200);
    await g.saveCare(task());
    await g.completeCare('t', 0, now: DateTime(2027, 1, 3), note: 'Conferido');
    await expectLater(g.completeCare('t', 0), throwsStateError);
    final snapshot = await store.read();
    expect(snapshot.careHistory.single.note, 'Conferido');
    expect(snapshot.careHistory.single.day, '2027-01-03');
    expect(snapshot.careHistory.single.odometer, 4200);
    expect(snapshot.careTasks.single.dueKm, 5200);
    expect(snapshot.careTasks.single.dueDay, '2027-01-10');
    g.dispose();
  });

  test('failed write keeps due date and history; retry records once', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await g.updateOdometer('a', 4200);
    await g.saveCare(task());
    final before = store.data;
    store.failWrite = true;
    await expectLater(g.completeCare('t', 0), throwsStateError);
    expect(store.data, before);
    expect(g.snapshot!.careHistory, isEmpty);
    expect(g.snapshot!.careTasks.single.revision, 0);
    store.failWrite = false;
    await g.completeCare('t', 0);
    expect(g.snapshot!.careHistory.length, 1);
    g.dispose();
  });

  test('garage changes preserve scoped tasks; archive preserves history', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await g.save(v('b'), editing: false);
    await g.updateOdometer('a', 4200);
    await g.saveCare(task());
    await g.saveCare(task(id: 'u', vehicleId: 'b'));
    await g.select('b');
    await g.completeCare('t', 0);
    await g.archiveCare('t', 1);
    expect(g.snapshot!.careTasks.first.archived, true);
    expect(g.snapshot!.careHistory.single.vehicleId, 'a');
    await g.remove('b');
    expect(g.snapshot!.careTasks.single.id, 't');
    expect(g.snapshot!.careHistory.single.vehicleId, 'a');
    await g.remove('a');
    expect(g.snapshot!.careTasks, isEmpty);
    expect(g.snapshot!.careHistory, isEmpty);
    g.dispose();
  });

  test('unknown vehicle and stale revision cannot create or replace care', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await expectLater(g.saveCare(task(vehicleId: 'missing')), throwsFormatException);
    await g.saveCare(task());
    await expectLater(g.saveCare(task(revision: 2), expectedRevision: 1), throwsStateError);
    expect(g.snapshot!.careTasks.single.revision, 0);
    g.dispose();
  });
}
