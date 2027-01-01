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
    final save = find.text('Salvar veículo');
    await tester.ensureVisible(save); await tester.pumpAndSettle();
    await tester.tap(save); await tester.pumpAndSettle();
    expect(find.text('Preencha este campo'), findsNWidgets(2));
    expect((await store.read()).vehicles, isEmpty);
    final make = find.widgetWithText(TextFormField, 'Marca');
    final model = find.widgetWithText(TextFormField, 'Modelo');
    await tester.ensureVisible(make); await tester.pumpAndSettle();
    await tester.enterText(make, 'Fiat');
    await tester.ensureVisible(model); await tester.pumpAndSettle();
    await tester.enterText(model, 'Siena');
    await tester.ensureVisible(save); await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle(); expect(find.text('Fiat Siena'), findsOneWidget);
    expect((await store.read()).active!.model, 'Siena');
    expect((await store.read()).careTasks, isNotEmpty); expect(tester.takeException(), isNull);
  });
  testWidgets('garagem vazia em largura estreita', (tester) async {
    tester.view.physicalSize = const Size(320, 640); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    final store = MemoryGarage(); await store.write(GarageSnapshot(welcomed: true));
    await tester.pumpWidget(MiauCarro(storage: store)); await tester.pumpAndSettle();
    expect(find.text('Sua garagem está vazia'), findsOneWidget); expect(tester.takeException(), isNull);
  });
}
