import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/main.dart';
import 'garage_test.dart' show MemoryGarage;

void main() {
  testWidgets('personal document can be created without a vehicle', (tester) async {
    final store = MemoryGarage();
    await store.write(GarageSnapshot(welcomed: true));
    await tester.pumpWidget(MiauCarro(storage: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Documentos pessoais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cadastrar CNH'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Escolher vencimento'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextButton).last);
    await tester.pumpAndSettle();
    final scroll = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Salvar registro'), 180, scrollable: scroll);
    await tester.tap(find.text('Salvar registro'));
    await tester.pumpAndSettle();
    final records = (await store.read()).records;
    expect(records.single.documentKind, 'cnh');
    expect(records.single.vehicleId, isNull);
    expect(tester.takeException(), isNull);
  });
}
