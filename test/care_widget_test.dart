import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/main.dart';
import 'package:miau_carro/care_ui.dart';
import 'package:miau_carro/garage.dart';
import 'garage_test.dart' show MemoryGarage, v;

Future<void> scrollToAction(
  WidgetTester tester,
  Type page,
  String label,
  double delta,
) async {
  final pageFinder = find.byType(page);
  expect(pageFinder, findsOneWidget);
  final lists = find.descendant(
    of: pageFinder,
    matching: find.byType(ListView),
  );
  expect(lists, findsOneWidget);
  // Scroll the page's outer vertical list, not an editable field's scrollable.
  final scrollable = find.descendant(
    of: lists,
    matching: find.byWidgetPredicate(
      (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  ).first;
  final action = find.descendant(of: pageFinder, matching: find.text(label));
  await tester.scrollUntilVisible(action, delta, scrollable: scrollable);
  expect(action.hitTestable(), findsOneWidget);
  await tester.tap(action);
}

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
    await scrollToAction(tester, CareForm, 'Salvar lembrete', 180);
    await tester.pumpAndSettle();
    expect((await store.read()).careTasks.single.intervalDays, 7);
    expect(find.text('Verificar líquido de arrefecimento'), findsOneWidget);
    await scrollToAction(tester, CarePanel, 'Registrar realizado', 100);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Observação (opcional)'), 'Conferido');
    await tester.pump();
    await scrollToAction(tester, CareCompletion, 'Confirmar registro', 120);
    await tester.pumpAndSettle();
    expect((await store.read()).careHistory.single.note, 'Conferido');
    expect(tester.takeException(), isNull);
  });
}
