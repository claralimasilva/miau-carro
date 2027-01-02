import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/garage.dart';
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
    await tester.tap(find.text('Colar do Miau Viagens'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await storage.read()).records, isEmpty);
    await tester.tap(find.text('Colar do Miau Viagens'));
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
}
