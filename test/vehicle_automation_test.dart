import 'package:flutter_test/flutter_test.dart';
import 'package:miau_carro/care.dart';
import 'package:miau_carro/garage.dart';
import 'package:miau_carro/vehicle_research.dart';
import 'garage_test.dart' show MemoryGarage, v;

void main(){
  final now=DateTime(2027,1,1);
  test('starter car inspections are scheduled, not falsely completed or manufacturer replacements',(){
    final items=starterCareTasks('a','car',[],now);
    expect(items.length,7);
    expect(items.every((t)=>t.category=='check' && t.intervalKm==null && t.leadDays==0 && t.revision==0),isTrue);
    expect(items.first.dueDay,'2027-01-08');
    expect(items.singleWhere((t)=>t.id.endsWith(':washer')).dueDay,'2027-01-15');
    expect(items.any((t)=>t.id.endsWith(':chain')),isFalse);
    expect(starterCareTasks('a','motorcycle',[],now).any((t)=>t.id.endsWith(':chain')),isTrue);
  });
  test('recognized aliases and archived stable identities are not duplicated',(){
    final old=CareTask(id:'old',vehicleId:'a',title:'Verificar AGUA do radiador',intervalDays:7,dueDay:'2027-01-02');
    final archived=starterCareTasks('a','car',[],now).first.archive();
    final tasks=starterCareTasks('a','car',[old,archived],now);
    expect(tasks.any((t)=>t.id.endsWith(':coolant')||t.id.endsWith(':tires')),isFalse);
    expect(starterCareTasks('b','car',[old,archived],now).length,7);
  });
  test('vehicle creation and starter checks commit together; failed write keeps prior garage',()async{
    final store=MemoryGarage(),g=GarageController(store);await g.load();
    store.failWrite=true;
    await expectLater(g.save(v('a'),editing:false,addBasicCare:true,now:now),throwsStateError);
    expect(g.snapshot!.vehicles,isEmpty);
    expect(g.snapshot!.careTasks,isEmpty);
    store.failWrite=false;
    await g.save(v('a'),editing:false,addBasicCare:true,now:now);
    expect((await store.read()).careTasks.length,7);
    expect(g.snapshot!.careHistory,isEmpty);
    await g.addBasicCare('a',starterCare.map((s)=>s.key).toSet(),now:now);
    expect(g.snapshot!.careTasks.length,7);
    await g.save(v('b'),editing:false);
    expect(g.snapshot!.careTasks.where((t)=>t.vehicleId=='b'),isEmpty);
    await g.addBasicCare('b',{'tires'},now:now);
    expect(g.snapshot!.careTasks.where((t)=>t.vehicleId=='b').length,1);
    g.dispose();
  });
  test('manual search includes exact provided identity but not nickname or private id',(){
    final vehicle=Vehicle(id:'private-id',kind:'car',make:'Fiat',model:'Siena',year:2012,
      nickname:'private-nickname',transmission:'Dualogic');
    final url=vehicleSearch(vehicle,'manual',version:'1.6 16V',officialOnly:true);
    expect(url.scheme,'https');
    final query=url.queryParameters['q']!;
    for(final term in ['Fiat','Siena','2012','Dualogic','1.6 16V','filetype:pdf','site:servicos.fiat.com.br']){
      expect(query,contains(term));
    }
    expect(query,isNot(contains('private')));
    expect(vehicleSearch(vehicle,'specs').queryParameters['q'],isNot(contains('filetype:pdf')));
    expect(manufacturerManuals(vehicle)!.host,'servicos.fiat.com.br');
  });
  test('Honda car/moto portals and unknown brand fallback are scoped correctly',(){
    final car=Vehicle(id:'c',kind:'car',make:'Honda',model:'Fit');
    final moto=Vehicle(id:'m',kind:'motorcycle',make:'Honda',model:'CG');
    final unknown=Vehicle(id:'x',kind:'car',make:'Outra',model:'Modelo');
    expect(manufacturerManuals(car)!.path,contains('automoveis'));
    expect(manufacturerManuals(moto)!.path,contains('motos'));
    expect(manufacturerManuals(unknown),isNull);
    expect(vehicleSearch(unknown,'manual',officialOnly:true).queryParameters['q'],isNot(contains('site:')));
  });
}
