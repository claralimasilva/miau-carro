import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/backup.dart';
import 'package:miau_carro/carro_cloud.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/manual_ui.dart';
import 'package:miau_carro/manual_catalog.dart';
import 'package:miau_carro/records.dart';
import 'garage_test.dart' show MemoryGarage, v;

RecordAttachment pdf()=>RecordAttachment(id:'0123456789abcdef0123456789abcdef.pdf',
  name:'Manual.pdf',mime:'application/pdf',bytes:3000);
GarageSnapshot fixture()=>GarageSnapshot(vehicles:[v('a'),v('b')],activeId:'a',welcomed:true,
  records:[manualRecord('a','Manual edição A',pdf(),notes:'Modelo exato'),
    manualNote('a','Pressão dos pneus','Manual edição A, p. 16: conferir unidade.'),
    manualNote('b','Outro veículo','Página 10')]);

void main(){
  test('catalog separates exact editions, similar models and vehicle types',(){
    final grand=Vehicle(id:'a',kind:'car',make:'Fiat',model:'Grand Siena',year:2014);
    final prior=Vehicle(id:'b',kind:'car',make:'Fiat',model:'Gran Siena',year:2012);
    final siena=Vehicle(id:'c',kind:'car',make:'Fiat',model:'Siena',year:2014);
    expect(manualsFor(grand).first.exactYear(grand),true);
    expect(manualsFor(prior).every((m)=>!m.exactYear(prior)),true);
    expect(manualsFor(prior).first.edition,2014);
    expect(manualsFor(siena),isEmpty);
    final source=manualsFor(grand).first;
    expect(source.record(grand,pdf()).id,source.recordId(grand.id));
    expect(source.recordId(grand.id),isNot(source.recordId(prior.id)));
    expect(source.record(grand,pdf()).isManual,true);
    expect(source.record(grand,pdf()).notes,contains(source.url));
    expect(manualsFor(Vehicle(id:'d',kind:'car',make:'Honda',model:'CG 160 Fan',year:2019)),isEmpty);
  });
  testWidgets('manual oficial baixa, salva e abre local sem nova busca',(tester)async{
    final store=MemoryGarage();
    final car=Vehicle(id:'a',kind:'car',make:'Fiat',model:'Grand Siena',year:2014);
    await store.write(GarageSnapshot(vehicles:[car],activeId:'a',welcomed:true));
    final g=GarageController(store);await g.load();
    const channel=MethodChannel('br.com.miau.carro/record_files');
    final calls=<MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,(call)async{
      calls.add(call);
      if(call.method=='downloadPdf')return pdf().toJson();
      if(call.method=='open')return null;
      throw StateError('Unexpected method');
    });
    addTearDown(()=>tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,null));
    await tester.pumpWidget(MaterialApp(home:ManualPage(garage:g,vehicleId:'a')));
    await tester.pumpAndSettle();
    final tile=find.text('Fiat Grand Siena · 2014');
    await tester.scrollUntilVisible(tile,150);
    await tester.tap(tile);await tester.pumpAndSettle();
    expect(calls.map((c)=>c.method),['downloadPdf','open']);
    expect((calls.first.arguments as Map)['url'],manualsFor(car).first.url);
    expect((await store.read()).records.single.id,manualsFor(car).first.recordId('a'));
    await tester.scrollUntilVisible(tile,-150);await tester.pumpAndSettle();
    await tester.tap(tile);await tester.pumpAndSettle();
    expect(calls.map((c)=>c.method),['downloadPdf','open','open']);
    expect((await store.read()).records.length,1);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());g.dispose();
  });
  testWidgets('outra edição exige confirmação antes de baixar',(tester)async{
    final store=MemoryGarage();
    final car=Vehicle(id:'a',kind:'car',make:'Fiat',model:'Grand Siena',year:2012);
    await store.write(GarageSnapshot(vehicles:[car],activeId:'a',welcomed:true));
    final g=GarageController(store);await g.load();
    const channel=MethodChannel('br.com.miau.carro/record_files');
    var downloads=0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,(call)async{
      if(call.method=='downloadPdf')downloads++;
      return null;
    });
    addTearDown(()=>tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,null));
    await tester.pumpWidget(MaterialApp(home:ManualPage(garage:g,vehicleId:'a')));
    await tester.pumpAndSettle();
    final tile=find.text('Fiat Grand Siena · 2014');
    await tester.scrollUntilVisible(tile,150);
    await tester.tap(tile);await tester.pump();
    await tester.pump(const Duration(milliseconds:400));
    expect(find.text('Abrir outra edição?'),findsOneWidget);
    expect(find.byType(LinearProgressIndicator),findsNothing);
    await tester.tap(find.text('Cancelar'));await tester.pumpAndSettle();
    expect(downloads,0);
    expect((await store.read()).records,isEmpty);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());g.dispose();
  });
  test('manual and notes round-trip in private document scope',(){
    final s=fixture(), restored=GarageSnapshot.decode(s.encode());
    expect(restored.records.length,3);
    expect(restored.records.every((r)=>r.isManual),true);
    expect(restored.records.every((r)=>!r.needsAttention(DateTime(2200,1,1))),true);
    expect(restored.records.first.attachments.single.name,'Manual.pdf');
    expect(restored.encode(),s.encode());
    expect(BackupSize.fromSnapshot(restored).attachmentBytes,3000);
  });
  test('manual PDF and source notes are never shared',(){
    final s=fixture();
    final subset=sharedSubset(s,'a');
    expect(subset.records,isEmpty);
    expect(validateShared(jsonDecode(subset.encode()),'a').records,isEmpty);
    final merged=mergeShared(s,subset);
    expect(merged.records.map((r)=>r.id).toSet(),s.records.map((r)=>r.id).toSet());
  });
  test('manual requires vehicle, PDF and no expiration notification',(){
    expect(()=>VehicleRecord(id:'m',kind:'document',documentKind:'manual',vehicleId:'a',
      title:'Manual',day:'2027-01-01',attachments:[pdf()]),throwsFormatException);
    expect(()=>VehicleRecord(id:'m',kind:'document',documentKind:'manual',vehicleId:'a',
      title:'Manual',day:'2027-01-01',renewed:true),throwsFormatException);
    expect(()=>VehicleRecord(id:'m',kind:'document',documentKind:'manual-note',vehicleId:'a',
      title:'Nota',day:'2027-01-01',renewed:true),throwsFormatException);
    final image=RecordAttachment(id:'0123456789abcdef0123456789abcdef.png',name:'imagem.png',mime:'image/png',bytes:100);
    expect(()=>manualRecord('a','Manual',image),throwsFormatException);
  });
  test('emergency checklist is editable and vehicle-specific',(){
    final car=emergencyTripChecks(motorcycle:false), moto=emergencyTripChecks(motorcycle:true);
    expect(car.map((c)=>c.id).toSet().length,car.length);
    expect(car.firstWhere((c)=>c.id=='repair').label,contains('Estepe'));
    expect(moto.firstWhere((c)=>c.id=='repair').label,contains('motocicleta'));
    expect(car.every((c)=>c.state=='pending'),true);
    expect(car.first.withState('ok').state,'ok');
  });
  test('removing vehicle removes only its manuals and notes',()async{
    final store=MemoryGarage();await store.write(fixture());
    final g=GarageController(store);await g.load();
    await g.remove('a');
    expect(g.snapshot!.records.single.vehicleId,'b');
    expect((await store.read()).records.single.title,'Outro veículo');
    g.dispose();
  });
  testWidgets('manual page scopes private content to chosen vehicle',(tester)async{
    final store=MemoryGarage();await store.write(fixture());
    final g=GarageController(store);await g.load();
    await tester.pumpWidget(MaterialApp(home:ManualPage(garage:g,vehicleId:'a')));
    await tester.pumpAndSettle();
    expect(find.text('Manual edição A'),findsOneWidget);
    expect(find.text('Outro veículo'),findsNothing);
    await tester.scrollUntilVisible(find.text('Pressão dos pneus'),150);
    expect(find.text('Pressão dos pneus'),findsOneWidget);
    await tester.pumpWidget(const SizedBox());g.dispose();
  });
}
