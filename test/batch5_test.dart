import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/theme_settings.dart';
import 'package:miau_carro/carro_cloud.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/care.dart';
import 'package:miau_carro/expenses.dart';
import 'package:miau_carro/records.dart';
import 'package:miau_carro/main.dart';
import 'garage_test.dart' show MemoryGarage, v;

class MemoryTheme implements ThemeStore {
  String? value;
  bool fail = false;
  @override Future<String?> read() async => value;
  @override Future<void> write(String next) async {
    if (fail) throw StateError('write');
    value = next;
  }
}
VehicleRecord document(String id, {String? vehicle}) => VehicleRecord(
  id:id, vehicleId:vehicle, kind:'document', title:vehicle == null ? 'CNH' : 'Seguro',
  documentKind:vehicle == null ? 'cnh' : 'insurance',day:'2027-03-01');
GarageSnapshot example() => GarageSnapshot(vehicles:[v('a'),v('b')],activeId:'a',welcomed:true,
  careTasks:[CareTask(id:'c',vehicleId:'a',title:'Óleo',intervalDays:7,dueDay:'2027-01-01')],
  expenses:[ExpenseEntry(id:'e',vehicleId:'a',day:'2027-01-01',category:'maintenance',cents:1990,createdAt:DateTime(2027,1,1))],
  records:[
    document('personal'),document('doc',vehicle:'a'),
    VehicleRecord(id:'issue',vehicleId:'a',kind:'issue',title:'Ruído',day:'2027-01-01'),
    VehicleRecord(id:'private',vehicleId:'a',kind:'repair',title:'Peça',day:'2027-01-01',
      attachments:[RecordAttachment(id:'0123456789abcdef0123456789abcdef.pdf',name:'nota.pdf',mime:'application/pdf',bytes:10)]),
    VehicleRecord(id:'b-issue',vehicleId:'b',kind:'issue',title:'Outro',day:'2027-01-01'),
  ]);

void main() {
  test('appearance persists three modes and defaults to system', () async {
    final store = MemoryTheme();
    final a = CarroTheme(store);
    await a.load();
    expect(a.mode,ThemeMode.system);
    await a.setMode(ThemeMode.dark);
    expect(store.value,'dark');
    a.dispose();
    final b = CarroTheme(store);
    await b.load();
    expect(b.mode,ThemeMode.dark);
    await b.setMode(ThemeMode.light);
    expect(store.value,'light');
    await b.setMode(ThemeMode.system);
    expect(store.value,'system');
    b.dispose();
  });
  test('failed theme write preserves last saved choice',() async {
    final store = MemoryTheme()..value='light';
    final a=CarroTheme(store); await a.load(); store.fail=true;
    await a.setMode(ThemeMode.dark);
    expect(a.mode,ThemeMode.light);
    expect(a.failed,true);
    expect(store.value,'light');
    a.dispose();
  });
  test('shared payload excludes personal and vehicle documents and attachments',(){
    final source=example();
    final subset=sharedSubset(source,'a');
    expect(subset.vehicles.single.id,'a');
    expect(subset.records.single.id,'issue');
    expect(subset.expenses.single.id,'e');
    expect(subset.careTasks.single.id,'c');
    expect(validateShared(jsonDecode(subset.encode()),'a').encode(),subset.encode());
    expect(()=>validateShared(jsonDecode(source.encode()),'a'),throwsA(isA<CloudFailure>()));
  });
  test('receiving shared scope preserves other vehicles and private records',(){
    final source=example();
    final remote=GarageSnapshot(vehicles:[v('a')],activeId:'a',welcomed:true);
    final merged=mergeShared(source,remote);
    expect(merged.vehicles.map((v)=>v.id).toSet(),{'a','b'});
    expect(merged.records.map((r)=>r.id).toSet(),{'personal','doc','private','b-issue'});
    expect(merged.expenses,isEmpty);
    expect(merged.careTasks,isEmpty);
  });
  test('private identity collision fails before mutation',(){
    final local=example();
    final remote=GarageSnapshot(vehicles:[v('a')],activeId:'a',welcomed:true,
      records:[VehicleRecord(id:'private',vehicleId:'a',kind:'issue',title:'X',day:'2027-01-01')]);
    expect(()=>mergeShared(local,remote),throwsA(isA<CloudFailure>()));
    expect(local.records.length,5);
  });
  test('restore requires unchanged local snapshot, preserves previous on failure',() async {
    final store=MemoryGarage();
    final g=GarageController(store); await g.load();
    final empty=g.snapshot!.encode();
    await g.save(v('c'),editing:false);
    await expectLater(g.restoreSnapshot(example(),empty),throwsStateError);
    final local=g.snapshot!.encode();
    store.failWrite=true;
    await expectLater(g.restoreSnapshot(example(),local),throwsStateError);
    expect(g.snapshot!.activeId,'c');
    store.failWrite=false;
    await g.restoreSnapshot(example(),local);
    expect((await store.read()).records.length,5);
    expect((await store.read()).expenses.single.cents,1990);
    g.dispose();
  });
  testWidgets('appearance applied to MaterialApp and retained on restart',(tester) async {
    final storage=MemoryGarage(); await storage.write(GarageSnapshot(welcomed:true));
    final appearance=MemoryTheme()..value='dark';
    await tester.pumpWidget(MiauCarro(storage:storage,themeStore:appearance));
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,ThemeMode.dark);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(MiauCarro(storage:storage,themeStore:appearance));
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,ThemeMode.dark);
  });
}
