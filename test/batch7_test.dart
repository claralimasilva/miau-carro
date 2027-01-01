import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_carro/agenda_report.dart';
import 'package:miau_carro/agenda_report_ui.dart';
import 'package:miau_carro/care.dart';
import 'package:miau_carro/expenses.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/records.dart';
import 'garage_test.dart' show MemoryGarage, v;

Vehicle car(String nickname,{int km=100})=>Vehicle(id:'a',kind:'car',make:'Fiat',model:'Siena',
  nickname:nickname,odometer:km,odometerAt:DateTime.utc(2027,1,1));

GarageSnapshot fixture()=>GarageSnapshot(vehicles:[car('Carro A'),v('b')],activeId:'a',welcomed:true,
  careTasks:[
    CareTask(id:'due',vehicleId:'a',title:'Óleo',intervalDays:30,dueDay:'2027-01-15'),
    CareTask(id:'km',vehicleId:'a',title:'Revisão por km',intervalKm:1000,dueKm:1200),
    CareTask(id:'archived',vehicleId:'a',title:'Arquivado',intervalDays:30,dueDay:'2027-01-01',archived:true),
    CareTask(id:'other',vehicleId:'b',title:'Outro cuidado',intervalDays:30,dueDay:'2027-01-02'),
  ],
  careHistory:[CareRecord(id:'h',taskId:'due',vehicleId:'a',title:'Troca realizada',day:'2026-12-15',completedAt:DateTime.utc(2026,12,15))],
  expenses:[
    ExpenseEntry(id:'e',vehicleId:'a',day:'2027-01-01',category:'maintenance',cents:12345,createdAt:DateTime.utc(2027,1,1)),
    ExpenseEntry(id:'f',vehicleId:'b',day:'2027-01-01',category:'maintenance',cents:800,createdAt:DateTime.utc(2027,1,1)),
  ],
  records:[
    VehicleRecord(id:'d',kind:'document',documentKind:'cnh',title:'CNH pessoal',day:'2027-02-01'),
    VehicleRecord(id:'renewed',kind:'document',documentKind:'insurance',vehicleId:'a',title:'Renovado',day:'2027-01-10',renewed:true),
    VehicleRecord(id:'m',kind:'document',documentKind:'manual-note',vehicleId:'a',title:'Pressão privada',day:'2027-01-01',renewed:true,notes:'Manual p. 12'),
    VehicleRecord(id:'repair',kind:'repair',vehicleId:'a',title:'=1+1',day:'2027-01-01',costCents:12345,notes:'Nota privada'),
    VehicleRecord(id:'d2',kind:'document',documentKind:'ipva',vehicleId:'b',title:'Outro IPVA',day:'2027-01-01'),
  ]);

void main(){
  test('agenda excludes archived, renewed, private manual and other vehicle',(){
    final rows=agendaEntries(fixture(),'a');
    expect(rows.map((e)=>e.id).toList(),['due','d','km']);
    expect(rows.last.day,isNull);
    expect(rows.last.km,1200);
    expect(agendaEntries(fixture(),null).single.id,'d');
  });
  test('reports use scoped history and never double count repair reference',(){
    final report=VehicleReport(fixture(),'a','2027');
    expect(report.totalCents,12345);
    expect(report.rows.length,2);
    final csv=report.csv();
    expect(csv,contains('123,45'));
    expect(csv,contains('"\'=1+1"'));
    expect(csv, isNot(contains('Nota privada')));
    expect(csv, isNot(contains('CNH pessoal')));
    expect(csv,isNot(contains('Pressão privada')));
    expect(VehicleReport(fixture(),'a','').rows.length,3);
  });
  test('CSV escapes formulas, quotes, separator and multiline text',(){
    expect(VehicleReport.csvCell('  @SUM(A1)'),'"\'  @SUM(A1)"');
    expect(VehicleReport.csvCell('a;"b"'),'"a;""b"""');
    expect(VehicleReport.csvCell('abc\nxyz'),'"abc\nxyz"');
    expect(VehicleReport.csvCell('123,45'),'"123,45"');
  });
  test('stale vehicle edit preserves newer odometer',()async{
    final store=MemoryGarage(),g=GarageController(store);await g.load();
    final original=car('Antes');
    await g.save(original,editing:false);
    await g.updateOdometer('a',300,now:DateTime.utc(2027,1,2));
    await g.save(car('Novo nome'),editing:true,expected:original);
    expect(g.snapshot!.active!.nickname,'Novo nome');
    expect(g.snapshot!.active!.odometer,300);
    expect((await store.read()).active!.odometer,300);
    g.dispose();
  });
  test('stale metadata edit and stale correction are rejected',()async{
    final store=MemoryGarage(),g=GarageController(store);await g.load();
    final original=car('Antes');
    await g.save(original,editing:false);
    await g.save(car('Outro nome'),editing:true,expected:original);
    await expectLater(g.save(car('Antigo'),editing:true,expected:original),throwsStateError);
    await g.updateOdometer('a',300,now:DateTime.utc(2027,1,2));
    await expectLater(g.updateOdometer('a',50,correction:true,expected:original),throwsStateError);
    expect(g.snapshot!.active!.nickname,'Outro nome');
    expect(g.snapshot!.active!.odometer,300);
    g.dispose();
  });
  testWidgets('calendar and report fit narrow large-text dark layout',(tester)async{
    await tester.binding.setSurfaceSize(const Size(320,640));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final store=MemoryGarage();await store.write(fixture());
    final g=GarageController(store);await g.load();
    Widget app(Widget page)=>MaterialApp(theme:ThemeData.dark(),
      builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:TextScaler.linear(2)),child:child!),
      home:page);
    await tester.pumpWidget(app(AgendaPage(garage:g,vehicleId:'a')));
    await tester.pumpAndSettle();
    expect(find.text('Lista mensal em formato acessível.'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(app(ReportsPage(garage:g,vehicleId:'a')));
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());g.dispose();
  });
}
