import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/care.dart';
import 'package:miau_carro/miau_travel_handoff.dart';
import 'package:miau_carro/records_ui.dart';

import 'garage_test.dart' show MemoryGarage, v;

void main() {
  testWidgets('paste prefills a new checklist but writes only on Save', (
    tester,
  ) async {
    final storage = MemoryGarage();
    final garage = GarageController(storage);
    await garage.load();
    final vehicle = v('synthetic');
    await garage.save(vehicle, editing: false);
    final raw = TravelHandoff(
      action: TravelHandoffAction.carro,
      title: 'Passeio sintético',
      start: '2027-07-15',
    ).encode();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': raw};
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: RecordForm(garage: garage, kind: 'trip', vehicle: vehicle),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar do Miau Viagens'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await storage.read()).records, isEmpty);
    await tester.tap(find.text('Importar do Miau Viagens'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preencher checklist'));
    await tester.pumpAndSettle();
    expect(find.text('Passeio sintético'), findsOneWidget);
    expect((await storage.read()).records, isEmpty);
    final scroll = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final save = find.text('Salvar registro');
    await tester.scrollUntilVisible(save, 160, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(save.hitTestable(), findsOneWidget);
    storage.failWrite = true;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect((await storage.read()).records, isEmpty);
    expect(find.text('Não foi possível salvar. Seus dados foram mantidos.'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Passeio sintético'), -200, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(find.text('Passeio sintético'), findsOneWidget);
    storage.failWrite = false;
    await tester.scrollUntilVisible(save, 200, scrollable: scroll);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final saved = (await storage.read()).records.single;
    expect(saved.title, 'Passeio sintético');
    expect(saved.day, '2027-07-15');
    expect(saved.vehicleId, vehicle.id);
    expect(saved.checks, isNotEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    garage.dispose();
  });

  test('copies only relevant active care into independent pending checks', () {
    final vehicle = v('a');
    CareTask task(String id, String vehicleId, {bool archived = false}) =>
        CareTask(
          id: id,
          vehicleId: vehicleId,
          title: 'Revisão $id',
          intervalDays: 30,
          dueDay: '2027-07-15',
          category: 'review',
          archived: archived,
        );
    final tasks = [
      task('relevant', 'a'),
      task('archived', 'a', archived: true),
      task('other', 'b'),
    ];
    final before = tasks.map((task) => task.toJson()).toList();
    final checks = tripChecksForVehicle(vehicle, tasks);
    expect(checks.any((check) => check.label == 'Revisão relevant'), isTrue);
    expect(checks.any((check) => check.label == 'Revisão archived'), isFalse);
    expect(checks.any((check) => check.label == 'Revisão other'), isFalse);
    expect(checks.every((check) => check.state == 'pending'), isTrue);
    expect(tasks.map((task) => task.toJson()).toList(), before);
  });

  for (final brightness in Brightness.values) {
    testWidgets('explicit import, preview and cancellation at 320dp 2x $brightness', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final storage = MemoryGarage();
      final garage = GarageController(storage);
      await garage.load();
      final first = v('first');
      final second = Vehicle(id: 'second', kind: 'car', make: 'Fiat', model: 'Uno', year: 2012);
      await garage.save(first, editing: false);
      await garage.save(second, editing: false);
      final before = storage.data;
      final raw = TravelHandoff(
        action: TravelHandoffAction.carro,
        title: 'Viagem sintética',
        start: '2027-07-15',
      ).encode();
      String clipboard = 'invalid';
      int reads = 0;
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          reads++;
          return {'text': clipboard};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: RecordsPage(garage: garage, vehicleId: first.id, initialKind: 'trip'),
      ));
      await tester.pumpAndSettle();
      expect(reads, 0);
      Future<void> begin() async {
        final button = find.text('Importar do Miau Viagens');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      Future<void> chooseSecond() async {
        final option = find.text('Colar e conferir: ${second.name}');
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pumpAndSettle();
      }
      await begin();
      final cancel = find.text('Cancelar');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(reads, 0);
      await begin();
      await chooseSecond();
      expect(reads, 1);
      expect(find.textContaining('Não foi possível importar'), findsOneWidget);
      expect(storage.data, before);
      clipboard = raw;
      await begin();
      await chooseSecond();
      expect(find.textContaining('Viagem sintética'), findsOneWidget);
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(storage.data, before);
      await begin();
      await chooseSecond();
      final confirm = find.text('Preencher checklist');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('Viagem sintética'), findsOneWidget);
      expect(find.text(second.name), findsWidgets);
      expect(storage.data, before);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      garage.dispose();
    });
  }

  testWidgets('rejects clipboard response after garage context changes', (tester) async {
    final storage = MemoryGarage();
    final garage = GarageController(storage);
    await garage.load();
    final vehicle = v('a');
    await garage.save(vehicle, editing: false);
    await garage.save(v('b'), editing: false);
    final pending = Completer<Object?>();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return pending.future;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
      home: RecordForm(garage: garage, kind: 'trip', vehicle: vehicle),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar do Miau Viagens'));
    await tester.pump();
    await garage.select('b');
    pending.complete({'text': TravelHandoff(
      action: TravelHandoffAction.carro,
      title: 'Não importar',
      start: '2027-07-15',
    ).encode()});
    await tester.pumpAndSettle();
    expect(find.text('Não importar'), findsNothing);
    expect(find.textContaining('A garagem mudou'), findsOneWidget);
    expect((await storage.read()).records, isEmpty);
    await tester.pumpWidget(const SizedBox());
    garage.dispose();
  });
}
