import 'package:flutter_test/flutter_test.dart';
import 'package:miau_carro/carro_cloud.dart';
import 'package:miau_carro/cloud_automation.dart';
import 'package:miau_carro/expenses.dart';
import 'package:miau_carro/garage.dart';
import 'garage_test.dart' show v;

ExpenseEntry expense(String id,int cents,{int revision=0})=>ExpenseEntry(
  id:id,vehicleId:'a',day:'2027-01-01',category:'maintenance',cents:cents,
  revision:revision,createdAt:DateTime(2027,1,1));
GarageSnapshot snapshot(List<ExpenseEntry> rows)=>GarageSnapshot(
  vehicles:[v('a')],activeId:'a',welcomed:true,expenses:rows);
void main() {
  test('disjoint changes merge with same baseline, without duplication',(){
    final base=snapshot([expense('old',100)]);
    final local=snapshot([expense('old',100),expense('left',200)]);
    final remote=snapshot([expense('old',100),expense('right',300)]);
    final combined=reconcileShared(local,remote,SharedVersion(0,entityHashes(base)));
    expect(combined.expenses.map((e)=>e.id).toSet(),{'old','left','right'});
    expect(combined.expenses.fold<int>(0,(n,e)=>n+e.cents),600);
    expect(sameScope(combined,reconcileShared(combined,remote,SharedVersion(0,entityHashes(base)))),true);
  });
  test('same record divergent changes require explicit choice',(){
    final base=snapshot([expense('a1',100)]);
    final local=snapshot([expense('a1',200,revision:1),expense('local',10)]);
    final remote=snapshot([expense('a1',300,revision:1),expense('remote',20)]);
    final version=SharedVersion(0,entityHashes(base));
    expect(()=>reconcileShared(local,remote,version),throwsA(isA<SyncConflict>()));
    final chosen=reconcileShared(local,remote,version,preferLocal:false);
    expect(chosen.expenses.firstWhere((e)=>e.id=='a1').cents,300);
    expect(chosen.expenses.length,3);
  });
  test('known deletion propagates, concurrent edit to deleted row conflicts',(){
    final base=snapshot([expense('a1',100)]);
    final deleted=snapshot([]);
    expect(reconcileShared(deleted,base,SharedVersion(0,entityHashes(base))).expenses,isEmpty);
    expect(()=>reconcileShared(deleted,snapshot([expense('a1',200,revision:1)]),SharedVersion(0,entityHashes(base))),throwsA(isA<SyncConflict>()));
  });
  test('empty baseline permits new distinct entries, not silent overwrite',(){
    final base=snapshot([]);
    final local=snapshot([expense('a1',100)]);
    final remote=snapshot([expense('a1',200)]);
    expect(()=>reconcileShared(local,remote,SharedVersion(0,entityHashes(base))),throwsA(isA<SyncConflict>()));
  });
  test('baseline serialization and order-independent scope comparison',(){
    final a=snapshot([expense('a1',100),expense('a2',200)]);
    final b=snapshot([expense('a2',200),expense('a1',100)]);
    expect(sameScope(a,b),true);
    final version=SharedVersion(7,entityHashes(a));
    expect(SharedVersion.fromJson(version.toJson().map((k,v)=>MapEntry(k,v))).hashes,version.hashes);
    expect(sharedSubset(a,'a').expenses.length,2);
  });
}
