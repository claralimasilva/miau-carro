import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/main.dart';
import 'package:miau_carro/garage.dart';
import 'garage_test.dart' show MemoryGarage, v;

void main() {
  testWidgets('create a reminder and complete it with a note', (tester) async {
    final store = MemoryGarage();
    await store.write(GarageSnapshot(vehicles: [v('a')], activeId: 'a', welcomed: true));
    await tester.pumpWidget(MiauCarro(storage: store));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cuidados'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Novo cuidado'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrefecimento'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Salvar lembrete'), 180);
    await tester.tap(find.text('Salvar lembrete'));
    await tester.pumpAndSettle();
    expect((await store.read()).careTasks.single.intervalDays, 7);
    expect(find.text('Verificar líquido de arrefecimento'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Registrar realizado'), 100);
    await tester.tap(find.text('Registrar realizado'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Observação (opcional)'), 'Conferido');
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Confirmar registro'), 120);
    await tester.tap(find.text('Confirmar registro'));
    await tester.pumpAndSettle();
    expect((await store.read()).careHistory.single.note, 'Conferido');
    expect(tester.takeException(), isNull);
  });
}
