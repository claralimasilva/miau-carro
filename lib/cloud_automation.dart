import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'backup.dart';
import 'carro_cloud.dart';
import 'garage.dart';

String _digest(Object? value) => sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// Baseline keeps only per-entity digests, scoped to account and sharing.
class SharedVersion {
  SharedVersion(this.revision, this.hashes);
  final int revision;
  final Map<String,String> hashes;
  Map<String,Object> toJson() => {'revision':revision,'hashes':hashes};
  factory SharedVersion.fromJson(Map<String,dynamic> data) => SharedVersion(
    data['revision'] as int, Map<String,String>.from(data['hashes'] as Map));
}
const _scopes = ['vehicles','careTasks','careHistory','expenses','records'];
Map<String,Map<String,dynamic>> _entities(GarageSnapshot snapshot) {
  final data=jsonDecode(snapshot.encode()) as Map<String,dynamic>;
  return {
    for (final key in _scopes)
      for (final item in (data[key] as List).cast<Map<String,dynamic>>())
        '$key:${item['id']}':item,
  };
}
Map<String,String> entityHashes(GarageSnapshot snapshot) => _entities(snapshot).map((key,value)=>MapEntry(key,_digest(value)));

bool sameScope(GarageSnapshot a, GarageSnapshot b) {
  final x=entityHashes(a), y=entityHashes(b);
  return x.length==y.length && x.entries.every((e)=>y[e.key]==e.value);
}

/// Three-way merge: absent is deletion only relative to a known complete
/// baseline. Simultaneous divergent modifications to one entity are conflicts.
class SyncConflict implements Exception {
  const SyncConflict(this.ids);
  final List<String> ids;
}
GarageSnapshot reconcileShared(GarageSnapshot local, GarageSnapshot remote, SharedVersion base, {bool? preferLocal}) {
  final l=_entities(local), r=_entities(remote);
  final keys={...base.hashes.keys,...l.keys,...r.keys}.toList()..sort();
  final selected=<String,Map<String,dynamic>>{};
  final conflicts=<String>[];
  for (final key in keys) {
    final left=l[key], right=r[key], before=base.hashes[key];
    final lh=left==null?null:_digest(left), rh=right==null?null:_digest(right);
    Map<String,dynamic>? choice;
    if (lh==rh || rh==before) {
      choice=left;
    } else if (lh==before) {
      choice=right;
    } else if (preferLocal != null) {
      choice=preferLocal?left:right;
    } else {
      conflicts.add(key);
      continue;
    }
    if (choice!=null) selected[key]=choice;
  }
  if (conflicts.isNotEmpty) throw SyncConflict(conflicts);
  try {
    return validateShared({
      'schema':4,'welcomed':true,'activeId':remote.activeId,
      for (final scope in _scopes)
        scope:[for (final e in selected.entries) if (e.key.startsWith('$scope:')) e.value],
    }, remote.activeId!);
  } catch (_) { throw const SyncConflict(['integridade']); }
}

/// Single client, single operation at a time. No network for guests, no
/// automatic transfer until the owner explicitly enables it. Work resumes
/// from the durable SQLite snapshot and a per-account baseline after restart.
class CloudAutomation extends ChangeNotifier with WidgetsBindingObserver {
  CloudAutomation(this.garage, {CarroCloud? client}) : cloud=client??CarroCloud();
  final GarageController garage;
  final CarroCloud cloud;
  final BackupCodec codec=BackupCodec();
  static const oauthChannel=MethodChannel('br.com.miau.carro/oauth');
  bool busy=false, _disposed=false, _foreground=true, _started=false;
  bool automaticBackup=false;
  bool _tickPending=false;
  bool _oauthSignal=false, _checkedStartup=false;
  DateTime? _finishUntil;
  DateTime? _lastTick;
  GarageSnapshot? _observedSnapshot;
  bool get _canFinish => !_disposed && (_foreground || (_finishUntil?.isAfter(DateTime.now()) ?? false));
  int cloudRevision=0;
  Set<String> automaticShares={};
  Map<String,String> shareStatus={};
  String? status;
  Timer? _timer, _debounce;
  String? _loadedUser;
  String? get userId=>cloud.userId;
  void _emit() { if (!_disposed) notifyListeners(); }

  String _key(String suffix) {
    final id=cloud.userId;
    if (id==null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_${id}_$suffix';
  }
  Future<String> _baselineKey(String id) async {
    final epoch=await cloud.storage.read(key:'miau_carro_baseline_epoch') ?? 'initial';
    return _key('baseline_${epoch}_$id');
  }
  Future<SharedVersion?> readVersion(String id) async {
    final raw=await cloud.storage.read(key:await _baselineKey(id));
    if (raw==null) return null;
    return SharedVersion.fromJson(jsonDecode(raw) as Map<String,dynamic>);
  }
  Future<void> remember(String id,int revision,GarageSnapshot snapshot) async {
    await cloud.storage.write(key:await _baselineKey(id),value:jsonEncode(SharedVersion(revision,entityHashes(snapshot)).toJson()));
  }

  Future<void> _readConfig() async {
    final user=cloud.userId;
    if (user==null) {
      automaticBackup=false; automaticShares={}; shareStatus={}; _loadedUser=null; return;
    }
    if (_loadedUser==user) return;
    final owner=await cloud.storage.read(key:'miau_carro_auto_owner');
    if (owner!=user) {
      automaticBackup=false; automaticShares={}; shareStatus={}; _loadedUser=user; return;
    }
    automaticBackup=await cloud.storage.read(key:_key('auto_backup'))!=null;
    final list=await cloud.storage.read(key:_key('auto_shares'));
    automaticShares=list==null?{}:(jsonDecode(list) as List).cast<String>().toSet();
    shareStatus={};
    _loadedUser=user;
  }

  void start() {
    if (_started || _disposed || !CarroCloud.enabled) return;
    _started=true;
    WidgetsBinding.instance.addObserver(this);
    garage.addListener(_changed);
    if (CarroCloud.oauthReady) {
      oauthChannel.setMethodCallHandler((call) async {
        if (call.method=='callbackReady') {
          _oauthSignal=true;
          _tickPending=true;
          schedule(immediate:true);
        }
      });
    }
    _timer=Timer.periodic(const Duration(minutes:2),(_)=>schedule(immediate:true));
    schedule(immediate:true);
  }
  void _changed() {
    if (!garage.busy && !garage.loadFailed && !identical(_observedSnapshot,garage.snapshot)) {
      _observedSnapshot=garage.snapshot;
      if (!_foreground) { _tickPending=true; } else { schedule(); }
    }
  }
  void schedule({bool immediate=false}) {
    if (!_started || _disposed || !_foreground) return;
    if (busy) { _tickPending=true; return; }
    _tickPending=false;
    _debounce?.cancel();
    _debounce=Timer(immediate?Duration.zero:const Duration(seconds:5),()=>unawaited(tick()));
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasForeground=_foreground;
    _foreground=state==AppLifecycleState.resumed;
    if (_foreground) {
      _finishUntil=null;
      final elapsed=_lastTick==null?null:DateTime.now().difference(_lastTick!);
      // OAuth callbacks and durable local changes still schedule immediately.
      if(_tickPending || _oauthSignal || elapsed==null || elapsed.isNegative || elapsed>=const Duration(seconds:45)) {
        schedule(immediate:true);
      }
    } else {
      // Let already authorized in-flight work finish during a bounded grace
      // while Android keeps the process alive; never start new background ticks.
      if (wasForeground && busy) _finishUntil=DateTime.now().add(const Duration(seconds:20));
      if (state==AppLifecycleState.detached) _finishUntil=null;
      if (_debounce?.isActive==true) _tickPending=true;
      _debounce?.cancel();
    }
  }
  Future<void> exclusive(Future<void> Function() action) async {
    if (busy || _disposed) throw const CloudFailure('Sincronização em andamento. Tente novamente.');
    busy=true; _emit();
    try { await action(); await _readConfig(); }
    finally {
      busy=false; _emit();
      if (_tickPending && _foreground && !_disposed) {
        _tickPending=false;
        schedule(immediate:true);
      }
    }
  }
  Future<void> ensureLoaded() async {
    await cloud.load();
    await _readConfig();
  }
  Future<void> openOAuth() async {
    final uri=await cloud.beginOAuth();
    try { await oauthChannel.invokeMethod<void>('open',uri.toString()); }
    catch (_) { await cloud.cancelOAuth(); rethrow; }
  }
  Future<void> _consumeOAuth() async {
    if (!CarroCloud.oauthReady || cloud.userId!=null) return;
    final raw=await oauthChannel.invokeMethod<String>('consume');
    if (raw==null) return;
    await cloud.completeOAuth(Uri.parse(raw));
    await _readConfig();
    status='Conta Miau conectada.';
  }
  Future<void> _authorizeAutomation() async {
    final owner=await cloud.storage.read(key:'miau_carro_auto_owner');
    if (owner!=cloud.userId) {
      await cloud.storage.delete(key:_key('auto_backup'));
      await cloud.storage.delete(key:_key('auto_shares'));
      await cloud.storage.delete(key:_key('last_backup'));
      await cloud.storage.delete(key:_key('pending_backup'));
      await cloud.storage.write(key:'miau_carro_auto_owner',value:cloud.userId!);
      automaticBackup=false; automaticShares={};
    }
  }
  Future<void> setBackup(String? password) async {
    if (password!=null) await _authorizeAutomation();
    final key=_key('auto_backup');
    if (password==null) {
      await cloud.storage.delete(key:key);
      await cloud.storage.delete(key:_key('pending_backup'));
      automaticBackup=false;
    } else {
      // Explicit opt-in; the password stays in Android Keystore-backed storage.
      await cloud.storage.write(key:key,value:password);
      automaticBackup=true;
      await cloud.storage.delete(key:_key('last_backup'));
      await cloud.storage.delete(key:_key('pending_backup'));
    }
    _emit();
  }
  Future<void> setSharing(String id,bool enable) async {
    if (enable) await _authorizeAutomation();
    final next={...automaticShares};
    if (enable) {
      if (await readVersion(id)==null) throw const CloudFailure('Receba a versão inicial primeiro.');
      final rows=await cloud.garages();
      final target=rows.where((r)=>r['id']==id);
      if (target.isEmpty) throw const CloudFailure('Compartilhamento indisponível.');
      final vehicle=target.first['vehicle_id'];
      if (rows.any((r)=>r['id']!=id && next.contains(r['id']) && r['vehicle_id']==vehicle)) {
        throw const CloudFailure('Este veículo já sincroniza com outro compartilhamento. Desative-o antes.');
      }
      next.add(id);
    } else {
      next.remove(id);
    }
    await cloud.storage.write(key:_key('auto_shares'),value:jsonEncode(next.toList()));
    automaticShares=next; shareStatus.remove(id); _emit();
  }
  /// Whole-garage restore or logout suspends automatic transfer before
  /// committing restored data, including after process restart.
  Future<void> pauseAll() async {
    await cloud.storage.delete(key:'miau_carro_auto_owner');
    await cloud.storage.write(key:'miau_carro_baseline_epoch',value:const Uuid().v4());
    if (cloud.userId!=null) {
      await cloud.storage.delete(key:_key('auto_backup'));
      await cloud.storage.delete(key:_key('auto_shares'));
      await cloud.storage.delete(key:_key('last_backup'));
      await cloud.storage.delete(key:_key('pending_backup'));
    }
    automaticBackup=false; automaticShares={}; shareStatus={}; _emit();
  }
  Future<void> signOut() async {
    await pauseAll();
    await cloud.signOut();
    _loadedUser=null;
  }

  Future<void> _backup() async {
    final snapshot=garage.snapshot;
    if (!automaticBackup || snapshot==null || garage.busy || garage.loadFailed) return;
    final secret=await cloud.storage.read(key:_key('auto_backup'));
    if (secret==null) return;
    final hash=_digest(snapshot.encode());
    final raw=await cloud.storage.read(key:_key('last_backup'));
    final last=raw==null?null:jsonDecode(raw) as Map<String,dynamic>;
    final at=DateTime.tryParse(last?['at']?.toString()??'');
    if (last?['hash']==hash || (at!=null && !DateTime.now().difference(at).isNegative && DateTime.now().difference(at)<const Duration(hours:24))) return;
    final reason=BackupSize.fromSnapshot(snapshot).blockingReason(BackupSize.cloudLimit);
    if (reason!=null) {
      status='Backup automático pausado: $reason';
      return;
    }
    final bytes=await codec.encode(snapshot,secret,limit:BackupSize.cloudLimit);
    if (!_canFinish) return;
    // Reuse the persisted id when a server commit succeeded but its response was lost.
    final pendingRaw=await cloud.storage.read(key:_key('pending_backup'));
    final pending=pendingRaw==null?null:jsonDecode(pendingRaw) as Map<String,dynamic>;
    final id=pending?['hash']==hash && pending?['id'] is String ? pending!['id'] as String : const Uuid().v4();
    await cloud.storage.write(key:_key('pending_backup'),value:jsonEncode({'hash':hash,'id':id}));
    await cloud.uploadBackup(id,bytes);
    await cloud.storage.write(key:_key('last_backup'),value:jsonEncode({'hash':hash,'at':DateTime.now().toUtc().toIso8601String()}));
    await cloud.storage.delete(key:_key('pending_backup'));
    cloudRevision++;
    status='Backup automático enviado.';
  }

  Future<void> _sync(Map<String,dynamic> row, {bool? preferLocal}) async {
    final id=row['id'] as String, vehicle=row['vehicle_id'] as String;
    final local=garage.snapshot;
    if (local==null || garage.busy || garage.loadFailed) return;
    if (!local.vehicles.any((v)=>v.id==vehicle)) {
      shareStatus[id]='Veículo não está neste aparelho. Receba manualmente.';
      return;
    }
    final baseline=await readVersion(id);
    if (baseline==null) {
      shareStatus[id]='Receba a versão inicial.';
      return;
    }
    final remote=validateShared(row['payload'],vehicle);
    final here=sharedSubset(local,vehicle);
    final revision=row['revision'] as int;
    if (revision<baseline.revision) throw const CloudFailure('Versão remota regressiva.');
    final combined=reconcileShared(here,remote,baseline,preferLocal:preferLocal);
    // Validate the entire local merge (including private collisions) before
    // any remote writes. CAS prevents overwriting a newer remote revision.
    final merged=mergeShared(local,combined);
    if (!_canFinish) return;
    if (garage.snapshot?.encode()!=local.encode() || garage.busy) return;
    var next=revision;
    // Commit received changes locally before sending. A failed local write
    // must never publish a merge that this device cannot persist.
    final changedLocal=!sameScope(here,combined);
    if (changedLocal) {
      await garage.restoreSnapshot(merged,local.encode());
    }
    final expected=changedLocal?merged.encode():local.encode();
    if (!_canFinish || garage.busy || garage.snapshot?.encode()!=expected) return;
    if (!sameScope(remote,combined)) {
      await cloud.publish(id,revision,combined); next++;
    }
    if (garage.snapshot?.encode()!=expected || garage.busy) {
      _tickPending=true;
      return;
    }
    if (next!=baseline.revision || changedLocal) {
      await remember(id,next,combined);
    }
    if (next!=baseline.revision || !sameScope(here,combined)) cloudRevision++;
    shareStatus[id]='Sincronizado';
  }
  Future<void> resolveConflict(String id,bool preferLocal) async {
    final rows=await cloud.garages();
    final matching=rows.where((r)=>r['id']==id);
    if (matching.isEmpty) throw const CloudFailure('Compartilhamento indisponível.');
    await _sync(matching.first,preferLocal:preferLocal);
  }
  Future<void> tick() async {
    if (!_foreground || _disposed || !CarroCloud.enabled) return;
    if (busy) { _tickPending=true; return; }
    if (_checkedStartup && !_oauthSignal && !automaticBackup && automaticShares.isEmpty) return;
    _lastTick=DateTime.now();
    try {
      await exclusive(() async {
        await ensureLoaded();
        _oauthSignal=false;
        await _consumeOAuth();
        _checkedStartup=true;
        if (cloud.userId==null || _disposed || !_foreground) return;
        if (automaticShares.isNotEmpty) {
          final rows=await cloud.garages();
          final ids=rows.map((r)=>r['id'] as String).toSet();
          for (final id in automaticShares.difference(ids)) {
            if (shareStatus[id]!='Acesso encerrado ou compartilhamento indisponível. Dados locais mantidos.') cloudRevision++;
            shareStatus[id]='Acesso encerrado ou compartilhamento indisponível. Dados locais mantidos.';
          }
          for (final row in rows.where((r)=>automaticShares.contains(r['id']))) {
            if (_disposed || !_foreground) break;
            final id=row['id'] as String;
            try { await _sync(row); }
            on SyncConflict catch (e) { shareStatus[id]='Conflito em ${e.ids.length} registro(s). Resolva antes de sincronizar.'; }
            on CloudFailure catch (e) { shareStatus[id]=e.message; }
            catch (_) { shareStatus[id]='Alteração ou falha de conexão. Os dados foram mantidos.'; }
          }
        }
        if (!_disposed && _foreground) await _backup();
      });
    } catch (_) { status='Nuvem indisponível. Os dados locais serão mantidos até a próxima tentativa.'; _emit(); }
  }
  @override void dispose() {
    _disposed=true; _debounce?.cancel(); _timer?.cancel();
    if (_started) {
      garage.removeListener(_changed); WidgetsBinding.instance.removeObserver(this);
      if (CarroCloud.oauthReady) oauthChannel.setMethodCallHandler(null);
    }
    cloud.dispose(); super.dispose();
  }
}
