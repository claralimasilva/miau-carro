import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/main.dart';
import 'package:miau_carro/garage.dart';
import 'garage_test.dart' show MemoryGarage, v;

void main() {
  testWidgets('save nonfuel expense and show exact total', (tester) async {
    final store = MemoryGarage();
    await store.write(GarageSnapshot(vehicles: [v('a')], activeId: 'a', welcomed: true));
    await tester.pumpWidget(MiauCarro(storage: store));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Gastos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registrar gasto'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Valor total (R\$)'), '59,90');
    await tester.pump();
    final scroll = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Salvar registro'), 150, scrollable: scroll);
    await tester.tap(find.text('Salvar registro'));
    await tester.pumpAndSettle();
    expect((await store.read()).expenses.single.cents, 5990);
    expect(find.text('R\$ 59,90'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
