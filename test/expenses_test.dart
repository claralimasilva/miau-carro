import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/care.dart';
import 'package:miau_carro/expenses.dart';
import 'garage_test.dart' show MemoryGarage, v;

ExpenseEntry fill(String id, String day, int km, int ml, {
  String vehicle = 'a', String fuel = 'gasoline', bool full = true,
  bool missed = false, int cents = 15000, int revision = 0,
}) => ExpenseEntry(id: id, vehicleId: vehicle, day: day, category: 'fuel',
  cents: cents, createdAt: DateTime.parse(day), odometer: km,
  milliliters: ml, fuelType: fuel, fullTank: full, missedFill: missed, revision: revision);
ExpenseEntry expense(String id, {String vehicle = 'a', int cents = 1999}) => ExpenseEntry(
  id: id, vehicleId: vehicle, day: '2027-01-01', category: 'maintenance',
  cents: cents, createdAt: DateTime(2027, 1, 1));

void main() {
  test('decimal parsing is exact and rejects ambiguity, zero and excess places', () {
    expect(parsePositiveDecimal('99,99', 2), 9999);
    expect(parsePositiveDecimal('12.345', 3), 12345);
    expect(parsePositiveDecimal('8', 2), 800);
    expect(parsePositiveDecimal('0,01', 2), 1);
    for (final input in ['-2', '1.000,00', '1,001', '0', '', 'NaN', '2e3']) {
      expect(parsePositiveDecimal(input, 2), isNull);
    }
    expect(decimalUnits(12345, 3), '12,345');
  });
  test('full-to-full includes partial fills and excludes baseline liters/cost', () {
    final e = [
      fill('1', '2026-12-29', 1000, 40000),
      fill('2', '2027-01-01', 1150, 10000, full: false, cents: 6000),
      fill('3', '2027-01-03', 1450, 35000, cents: 21000),
      fill('4', '2027-01-05', 1600, 15000, full: false),
    ];
    final c = fuelCycles(e, 'a').single;
    expect(c.km, 450);
    expect(c.milliliters, 45000);
    expect(c.cents, 27000);
    final s = ExpenseSummary(e, 'a', '2027-01');
    expect(s.consumption['gasoline']!.kmPerLiter, 10);
    expect(s.consumption['gasoline']!.costPerKm, closeTo(0.6, 0.000001));
    expect(s.fillCount, 3);
    expect(s.totalCents, 42000);
  });
  test('fuel changes, missed fills and decreasing odometer reset cycles', () {
    final e = [
      fill('1', '2027-01-01', 1000, 40000),
      fill('2', '2027-01-02', 1300, 30000, fuel: 'ethanol'),
      fill('3', '2027-01-03', 1600, 30000, fuel: 'ethanol', missed: true),
      fill('4', '2027-01-04', 1500, 25000, fuel: 'ethanol'),
      fill('5', '2027-01-05', 1750, 25000, fuel: 'ethanol'),
    ];
    final c = fuelCycles(e, 'a').single;
    expect(c.fuelType, 'ethanol');
    expect(c.km, 250);
  });
  test('weighted consumption and no double counting across categories or vehicles', () {
    final e = [
      fill('1', '2027-01-01', 1000, 40000),
      fill('2', '2027-01-03', 1100, 20000, cents: 10000),
      fill('3', '2027-01-04', 1500, 30000, cents: 20000),
      fill('4', '2027-01-05', 1550, 10000, vehicle: 'b'),
      expense('5'), expense('6', vehicle: 'b'),
    ];
    final s = ExpenseSummary(e, 'a', '2027');
    expect(s.totalCents, 46999);
    expect(s.byCategory['fuel'], 45000);
    expect(s.byCategory['maintenance'], 1999);
    expect(s.consumption['gasoline']!.kmPerLiter, 10);
    expect(s.consumption['gasoline']!.costPerKm, closeTo(0.6, 0.000001));
    expect(ExpenseSummary(e, 'a', '2026').totalCents, 0);
  });
  test('v2 migration preserves care and refuses truncated v3', () {
    final task = CareTask(id: 'care', vehicleId: 'a', title: 'Óleo', intervalDays: 7, dueDay: '2027-01-01');
    final data = jsonDecode(GarageSnapshot(vehicles: [v('a')], activeId: 'a',
      welcomed: true, careTasks: [task]).encode()) as Map<String, dynamic>;
    data['schema'] = 2;
    data.remove('expenses');
    final old = GarageSnapshot.decode(jsonEncode(data));
    expect(old.careTasks.single.title, 'Óleo');
    expect(old.activeId, 'a');
    expect(old.expenses, isEmpty);
    data['schema'] = 3;
    expect(() => GarageSnapshot.decode(jsonEncode(data)), throwsFormatException);
  });
  test('save, edit, selection, care changes and reload preserve spending', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    await g.save(v('b'), editing: false);
    final at = DateTime(2027, 1, 1, 12);
    await g.saveExpense(fill('f', '2027-01-01', 3000, 25000), updateKm: true, now: at);
    expect(g.snapshot!.vehicles.first.odometer, 3000);
    await g.saveExpense(expense('e', vehicle: 'b'), now: at);
    await g.select('b');
    await g.saveCare(CareTask(id: 'care', vehicleId: 'a', title: 'Óleo', intervalDays: 7, dueDay: '2027-01-01'));
    await g.saveExpense(fill('f', '2027-01-01', 2900, 24000, revision: 1), expectedRevision: 0, now: at);
    expect(g.snapshot!.vehicles.first.odometer, 3000);
    await expectLater(g.removeExpense('f', 0), throwsStateError);
    g.dispose();
    final reopened = GarageController(store);
    await reopened.load();
    expect(reopened.snapshot!.expenses.length, 2);
    expect(reopened.snapshot!.careTasks.length, 1);
    expect(reopened.snapshot!.activeId, 'b');
    await reopened.remove('b');
    expect(reopened.snapshot!.expenses.single.id, 'f');
    await reopened.removeExpense('f', 1);
    expect(reopened.snapshot!.expenses, isEmpty);
    expect(reopened.snapshot!.active!.odometer, 3000);
    reopened.dispose();
  });
  test('failed transaction preserves both odometer and ledger; retry is single', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    final at = DateTime(2027, 1, 1, 12);
    final e = fill('f', '2027-01-01', 3000, 25000);
    store.failWrite = true;
    await expectLater(g.saveExpense(e, updateKm: true, now: at), throwsStateError);
    expect(g.snapshot!.expenses, isEmpty);
    expect(g.snapshot!.active!.odometer, isNull);
    store.failWrite = false;
    await g.saveExpense(e, updateKm: true, now: at);
    await expectLater(g.saveExpense(e, now: at), throwsStateError);
    expect((await store.read()).expenses.length, 1);
    expect((await store.read()).active!.odometer, 3000);
    g.dispose();
  });
  test('historical fill never reduces or refreshes current odometer', () async {
    final store = MemoryGarage();
    final g = GarageController(store);
    await g.load();
    await g.save(v('a'), editing: false);
    final at = DateTime(2027, 1, 2, 12);
    await g.updateOdometer('a', 5000, now: at);
    final old = fill('f', '2027-01-01', 4900, 25000);
    await expectLater(g.saveExpense(old, updateKm: true, now: at), throwsStateError);
    await g.saveExpense(old, now: at);
    expect(g.snapshot!.active!.odometer, 5000);
    expect(g.snapshot!.active!.odometerAt, at.toUtc());
    g.dispose();
  });
  test('reject invalid fuel entry and orphan/duplicate record', () {
    expect(() => fill('f', '2027-01-01', 100, 0), throwsFormatException);
    expect(() => GarageSnapshot(vehicles: [v('a')], activeId: 'a',
      expenses: [expense('e', vehicle: 'b')]), throwsFormatException);
    expect(() => GarageSnapshot(vehicles: [v('a')], activeId: 'a',
      expenses: [expense('e'), expense('e')]), throwsFormatException);
  });
}
