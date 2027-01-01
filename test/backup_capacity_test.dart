import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/backup.dart';
import 'package:miau_carro/backup_ui.dart';
import 'package:miau_carro/cloud_automation.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/records.dart';
import 'garage_test.dart' show MemoryGarage, v;

GarageSnapshot fixture(List<int> lengths) => GarageSnapshot(
  vehicles: [v('a')], activeId: 'a', welcomed: true,
  records: [
    VehicleRecord(id: 'repair', vehicleId: 'a', kind: 'repair',
      title: 'Revisão – óleo e filtros', day: '2027-01-01',
      attachments: [
        for (var i = 0; i < lengths.length; i++)
          RecordAttachment(id: '${i.toRadixString(16).padLeft(32, '0')}.pdf',
            name: 'Comprovante ${i+1}.pdf', mime: 'application/pdf', bytes: lengths[i]),
      ]),
  ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('three 9 MiB attachments exceed local limit before encryption', () {
    final size = BackupSize.fromSnapshot(fixture(List.filled(3, 9 * BackupSize.mib)));
    expect(size.attachmentCount, 3);
    expect(size.attachmentBytes, 27 * BackupSize.mib);
    expect(size.totalBytes, greaterThan(size.attachmentBytes));
    expect(size.fits(BackupSize.localLimit), isFalse);
    expect(size.blockingReason(BackupSize.localLimit), contains('acima do limite'));
    expect(() => size.requireFits(BackupSize.localLimit), throwsA(isA<BackupCapacityFailure>()));
  });
  test('size includes UTF-8 metadata, per-file headers and full encryption envelope', () {
    final snapshot = fixture([12345, 54321]);
    final json = snapshot.encode();
    final expectedJson = utf8.encode(json).length;
    final size = BackupSize.fromSnapshot(snapshot);
    expect(expectedJson, greaterThan(json.length));
    expect(size.jsonBytes, expectedJson);
    // Each .pdf ID is 36 ASCII bytes; writeUTF prefix 2; file size prefix 4.
    expect(size.totalBytes, 48 + 8 + expectedJson + 2 * (2 + 36 + 4) + 12345 + 54321);
    expect(size.fits(size.totalBytes), isTrue);
    expect(size.fits(size.totalBytes - 1), isFalse);
    expect(BackupSize.formatBytes(1), '1 B');
  });
  test('cloud has independent limit including encryption overhead', () {
    final size = BackupSize.fromSnapshot(fixture([3 * BackupSize.mib, 3 * BackupSize.mib]));
    expect(size.fits(BackupSize.localLimit), isTrue);
    expect(size.fits(BackupSize.cloudLimit), isFalse);
    expect(size.blockingReason(BackupSize.cloudLimit), contains('6,00 MiB'));
  });
  test('native encoder never called when over limit', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var calls = 0;
    messenger.setMockMethodCallHandler(BackupCodec.channel, (call) async {
      calls++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(BackupCodec.channel, null));
    final codec = BackupCodec();
    await expectLater(codec.encode(fixture(List.filled(3, 9 * BackupSize.mib)), 'senha-de-teste'),
      throwsA(isA<BackupCapacityFailure>()));
    await expectLater(codec.encode(fixture([6 * BackupSize.mib]), 'senha-de-teste', limit: BackupSize.cloudLimit),
      throwsA(isA<BackupCapacityFailure>()));
    expect(calls, 0);
  });
  testWidgets('oversize notice shown before password; restore remains available', (tester) async {
    final store = MemoryGarage();
    await store.write(fixture(List.filled(3, 9 * BackupSize.mib)));
    final garage = GarageController(store);
    await garage.load();
    final automation = CloudAutomation(garage);
    await tester.pumpWidget(MaterialApp(home: BackupPage(garage: garage, automation: automation)));
    await tester.pumpAndSettle();
    final button = find.ancestor(of: find.text('Exportar backup'), matching: find.byWidgetPredicate((w) => w is FilledButton));
    expect(button, findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(find.textContaining('Backup acima do limite'), findsOneWidget);
    expect(find.text('Proteger backup'), findsNothing);
    final restore = find.ancestor(of: find.text('Restaurar de arquivo'), matching: find.byWidgetPredicate((w) => w is OutlinedButton));
    await tester.scrollUntilVisible(restore, 150);
    expect(tester.widget<OutlinedButton>(restore).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
    automation.dispose();
    garage.dispose();
  });
  testWidgets('capacity updates after the user removes a large attachment', (tester) async {
    final store = MemoryGarage();
    final large = fixture(List.filled(3, 9 * BackupSize.mib));
    await store.write(large);
    final garage = GarageController(store);
    await garage.load();
    final automation = CloudAutomation(garage);
    await tester.pumpWidget(MaterialApp(home: BackupPage(garage: garage, automation: automation)));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.ancestor(of: find.text('Exportar backup'), matching: find.byWidgetPredicate((w) => w is FilledButton))).onPressed, isNull);
    await garage.restoreSnapshot(fixture([9 * BackupSize.mib]), large.encode());
    await tester.pumpAndSettle();
    expect(find.textContaining('Backup acima do limite'), findsNothing);
    expect(tester.widget<FilledButton>(find.ancestor(of: find.text('Exportar backup'), matching: find.byWidgetPredicate((w) => w is FilledButton))).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
    automation.dispose();
    garage.dispose();
  });
}
