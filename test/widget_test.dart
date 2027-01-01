import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/main.dart';
import 'package:miau_carro/garage.dart';
import 'garage_test.dart' show MemoryGarage;

void main() {
  testWidgets('welcome, cadastro, retorno e persistência simulada', (tester) async {
    final store = MemoryGarage();
    await tester.pumpWidget(MiauCarro(storage: store)); await tester.pumpAndSettle();
    await tester.tap(find.text('Cadastrar veículo')); await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Marca'), 'Fiat');
    await tester.enterText(find.widgetWithText(TextFormField, 'Modelo'), 'Siena');
    await tester.ensureVisible(find.text('Salvar veículo')); await tester.tap(find.text('Salvar veículo'));
    await tester.pumpAndSettle(); expect(find.text('Fiat Siena'), findsOneWidget);
    expect((await store.read()).active!.model, 'Siena'); expect(tester.takeException(), isNull);
  });
  testWidgets('garagem vazia em largura estreita', (tester) async {
    tester.view.physicalSize = const Size(320, 640); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    final store = MemoryGarage(); await store.write(GarageSnapshot(welcomed: true));
    await tester.pumpWidget(MiauCarro(storage: store)); await tester.pumpAndSettle();
    expect(find.text('Sua garagem está vazia'), findsOneWidget); expect(tester.takeException(), isNull);
  });
}
