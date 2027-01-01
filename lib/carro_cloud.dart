import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'garage.dart';
import 'records.dart';

class CloudFailure implements Exception {
  const CloudFailure(this.message, {this.code});
  final String message;
  final String? code;
}

/// Existing Miau Auth project. This is the public client key, never service-role.
class CarroCloud {
  static const origin = 'https://gpdlrimrskohvgcanuod.supabase.co';
  static const publicKey = 'sb_publishable_s_rss8MaInl5RhnhbaltRQ_ey0oqBMM';
  // Cloud data paths must not activate before the isolated schema is validated.
  static const enabled = bool.fromEnvironment('MIAU_CARRO_CLOUD', defaultValue: true);
  static const oauthClientId = String.fromEnvironment('MIAU_CARRO_OAUTH_CLIENT_ID');
  static const oauthRedirect = 'https://miau-conta.vercel.app/callback/miau-carro';
  static bool get oauthReady => RegExp(r'^[a-fA-F0-9-]{36} = 'miau_carro_session_v1';
  static const cloudLimit = 6 * 1024 * 1024;
  final FlutterSecureStorage storage = const FlutterSecureStorage();
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  Map<String, dynamic>? _session;
  String? get userId => (_session?['user'] as Map?)?['id'] as String?;
  String? get email => (_session?['user'] as Map?)?['email'] as String?;
  String? get _token => _session?['access_token'] as String?;
  void dispose() => _http.close(force: true);

  Future<dynamic> _send(String method, String path, {Map<String,String>? query,
    Object? body, String? token, String? prefer, bool form = false}) async {
    try {
      return await (() async {
        final uri = Uri.parse('$origin$path').replace(queryParameters: query);
        final request = await _http.openUrl(method, uri);
        request.followRedirects = false;
        request.headers.set('apikey', publicKey);
        request.headers.set('Content-Type', form ? 'application/x-www-form-urlencoded' : 'application/json');
        if (token != null) request.headers.set('Authorization', 'Bearer $token');
        if (prefer != null) request.headers.set('Prefer', prefer);
        if (body != null) request.write(form ? Uri(queryParameters: body as Map<String,String>).query : jsonEncode(body));
        final response = await request.close();
        final out = BytesBuilder(copy: false);
        await for (final part in response) {
          if (out.length + part.length > 10 * 1024 * 1024) {
            throw const CloudFailure('Resposta maior que o limite.');
          }
          out.add(part);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 409) throw const CloudFailure('Há uma versão diferente na nuvem. Consulte antes de enviar.');
          if (response.statusCode == 429) throw const CloudFailure('Aguarde antes de repetir a operação.');
          String? code;
          try {
            final parsed = jsonDecode(utf8.decode(out.takeBytes()));
            if (parsed is Map) code = (parsed['error_code'] ?? parsed['code'] ?? parsed['error'])?.toString();
          } catch (_) { /* never expose raw server output */ }
          throw CloudFailure(switch (code) {
            'email_not_confirmed' => 'Confirme o e-mail antes de entrar.',
            'invalid_credentials' || 'invalid_grant' => 'Credenciais inválidas ou sessão expirada.',
            'otp_expired' => 'Código expirado. Solicite outro.',
            'weak_password' => 'Escolha uma senha mais forte.',
            _ => 'Não foi possível concluir com a Conta Miau. Confira acesso e configuração.',
          }, code: code);
        }
        if (out.length == 0) return null;
        return jsonDecode(utf8.decode(out.takeBytes()));
      })().timeout(const Duration(seconds: 45));
    } on CloudFailure { rethrow; }
    catch (_) { throw const CloudFailure('Falha de conexão ou resposta inválida. Os dados locais foram mantidos.'); }
  }
  Future<void> _accept(dynamic data, {String? expectedId, bool oauth = false}) async {
    if (data is! Map<String,dynamic> || data['access_token'] is! String ||
        data['refresh_token'] is! String) {
      throw const CloudFailure('Sessão inválida.');
    }
    final user = await _verifiedUser(data['access_token'] as String, oauth: oauth);
    if (user['id'] is! String ||
        (expectedId != null && user['id'] != expectedId)) {
      throw const CloudFailure('Identidade não confirmada.');
    }
    final seconds = (data['expires_in'] as num?)?.toInt() ?? 3600;
    final session = {...data, if (oauth) 'oauth_client_id': oauthClientId, 'user': user, 'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds};
    await storage.write(key: sessionKey, value: jsonEncode(session));
    _session = session;
  }
  Future<Map<String,dynamic>> _verifiedUser(String token, {required bool oauth}) async {
    final result = await _send('GET', oauth ? '/auth/v1/oauth/userinfo' : '/auth/v1/user', token: token);
    if (result is! Map<String,dynamic>) throw const CloudFailure('Identidade inválida.');
    if (oauth) {
      if (result['sub'] is! String || result['email_verified'] != true) {
        throw const CloudFailure('Identidade não confirmada.');
      }
      return {'id':result['sub'], 'email':result['email']};
    }
    if (result['id'] is! String || result['email_confirmed_at'] == null) {
      throw const CloudFailure('Confirme o e-mail da Conta Miau.');
    }
    return result;
  }
  Future<void> _refresh(Map<String,dynamic> old) async {
    final id = (old['user'] as Map)['id'] as String;
    final oauth = old['oauth_client_id'] != null;
    if (oauth && (!oauthReady || old['oauth_client_id'] != oauthClientId)) {
      throw const CloudFailure('Configuração de acesso mudou. Entre novamente.');
    }
    final result = oauth
      ? await _send('POST','/auth/v1/oauth/token', form:true, body:<String,String>{
          'grant_type':'refresh_token','client_id':oauthClientId,'refresh_token':old['refresh_token'] as String})
      : await _send('POST','/auth/v1/token',query:{'grant_type':'refresh_token'},body:{'refresh_token':old['refresh_token']});
    if (oauth && result is Map<String,dynamic> && result['refresh_token'] == null) result['refresh_token'] = old['refresh_token'];
    await _accept(result, expectedId:id, oauth:oauth);
  }
  Future<void> load() async {
    if (_session != null) return;
    final raw = await storage.read(key: sessionKey);
    if (raw == null) return;
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String,dynamic> || parsed['refresh_token'] is! String ||
        parsed['access_token'] is! String || parsed['user'] is! Map ||
        (parsed['user'] as Map)['id'] is! String) {
      throw const CloudFailure('Sessão local inválida. Saia da conta para entrar novamente.');
    }
    final expiry = parsed['expires_at'] as num? ?? 0;
    final id = (parsed['user'] as Map)['id'] as String;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      await _refresh(parsed);
    } else {
      final user = await _verifiedUser(parsed['access_token'] as String, oauth: parsed['oauth_client_id'] != null);
      if (user['id'] != id) throw const CloudFailure('Identidade não confirmada.');
      _session = parsed;
    }
  }
  static String _address(String value) {
    final address = value.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':_address(address), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    final token = _token;
    await cancelOAuth();
    await storage.delete(key: sessionKey);
    _session = null;
    if (token != null) {
      try { await _send('POST','/auth/v1/logout',query:{'scope':'local'},token:token); } catch (_) { /* local logout remains available offline */ }
    }
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      await _refresh(_session!);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final rows=<Map<String,dynamic>>[];
    // Small pages keep even maximum-sized payloads under the HTTP response cap.
    for (var offset=0;;offset+=4) {
      final data=await _rest('GET','miau_carro_shared',query:{
        'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
        'order':'id.asc','limit':'4','offset':offset.toString(),
      });
      final page=(data as List).cast<Map<String,dynamic>>();
      rows.addAll(page);
      if (page.length<4) break;
      if (rows.length>400) throw const CloudFailure('Muitos compartilhamentos. Revise a lista antes de sincronizar.');
    }
    return rows;
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
).hasMatch(oauthClientId);
  static const oauthPending = 'miau_carro_oauth_pending';
  static const sessionKey = 'miau_carro_session_v1';
  static const cloudLimit = 6 * 1024 * 1024;
  final FlutterSecureStorage storage = const FlutterSecureStorage();
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  Map<String, dynamic>? _session;
  String? get userId => (_session?['user'] as Map?)?['id'] as String?;
  String? get email => (_session?['user'] as Map?)?['email'] as String?;
  String? get _token => _session?['access_token'] as String?;
  void dispose() => _http.close(force: true);

  Future<dynamic> _send(String method, String path, {Map<String,String>? query,
    Object? body, String? token, String? prefer}) async {
    try {
      return await (() async {
        final uri = Uri.parse('$origin$path').replace(queryParameters: query);
        final request = await _http.openUrl(method, uri);
        request.followRedirects = false;
        request.headers.set('apikey', publicKey);
        request.headers.set('Content-Type', 'application/json');
        if (token != null) request.headers.set('Authorization', 'Bearer $token');
        if (prefer != null) request.headers.set('Prefer', prefer);
        if (body != null) request.write(jsonEncode(body));
        final response = await request.close();
        final out = BytesBuilder(copy: false);
        await for (final part in response) {
          if (out.length + part.length > 10 * 1024 * 1024) {
            throw const CloudFailure('Resposta maior que o limite.');
          }
          out.add(part);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 409) throw const CloudFailure('Há uma versão diferente na nuvem. Consulte antes de enviar.');
          if (response.statusCode == 429) throw const CloudFailure('Aguarde antes de repetir a operação.');
          throw const CloudFailure('Não foi possível concluir com a Conta Miau. Confira acesso e configuração.');
        }
        if (out.length == 0) return null;
        return jsonDecode(utf8.decode(out.takeBytes()));
      })().timeout(const Duration(seconds: 45));
    } on CloudFailure { rethrow; }
    catch (_) { throw const CloudFailure('Falha de conexão ou resposta inválida. Os dados locais foram mantidos.'); }
  }
  Future<void> _accept(dynamic data, {String? expectedId}) async {
    if (data is! Map<String,dynamic> || data['access_token'] is! String ||
        data['refresh_token'] is! String) {
      throw const CloudFailure('Sessão inválida.');
    }
    final user = await _send('GET', '/auth/v1/user', token: data['access_token'] as String);
    if (user is! Map<String,dynamic> || user['id'] is! String ||
        (expectedId != null && user['id'] != expectedId)) {
      throw const CloudFailure('Identidade não confirmada.');
    }
    final seconds = (data['expires_in'] as num?)?.toInt() ?? 3600;
    final session = {...data, 'user': user, 'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds};
    await storage.write(key: sessionKey, value: jsonEncode(session));
    _session = session;
  }
  Future<void> load() async {
    final raw = await storage.read(key: sessionKey);
    if (raw == null) return;
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String,dynamic> || parsed['refresh_token'] is! String ||
        parsed['access_token'] is! String || parsed['user'] is! Map ||
        (parsed['user'] as Map)['id'] is! String) {
      throw const CloudFailure('Sessão local inválida. Saia da conta para entrar novamente.');
    }
    final expiry = parsed['expires_at'] as num? ?? 0;
    final id = (parsed['user'] as Map)['id'] as String;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':parsed['refresh_token']});
      await _accept(result, expectedId: id);
    } else {
      final user = await _send('GET', '/auth/v1/user', token: parsed['access_token'] as String);
      if (user is! Map || user['id'] != id) throw const CloudFailure('Identidade não confirmada.');
      _session = parsed;
    }
  }
  Future<void> signIn(String address, String password) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':address.trim(), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    await storage.delete(key: sessionKey);
    _session = null;
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':_session!['refresh_token']});
      await _accept(result, expectedId: id);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final data = await _rest('GET','miau_carro_shared',query:{
      'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
      'order':'updated_at.desc','limit':'100',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
).hasMatch(address)) throw const CloudFailure('Informe um e-mail válido.');
    return address;
  }
  static void _newPassword(String password) {
    if (password.length < 8 || password.length > 256) throw const CloudFailure('Use uma senha de 8 a 256 caracteres.');
  }
  static String _code(String value) {
    final code = value.trim();
    if (!RegExp(r'^\d{6,10}
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':address.trim(), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    await storage.delete(key: sessionKey);
    _session = null;
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':_session!['refresh_token']});
      await _accept(result, expectedId: id);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final data = await _rest('GET','miau_carro_shared',query:{
      'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
      'order':'updated_at.desc','limit':'100',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
).hasMatch(oauthClientId);
  static const oauthPending = 'miau_carro_oauth_pending';
  static const sessionKey = 'miau_carro_session_v1';
  static const cloudLimit = 6 * 1024 * 1024;
  final FlutterSecureStorage storage = const FlutterSecureStorage();
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  Map<String, dynamic>? _session;
  String? get userId => (_session?['user'] as Map?)?['id'] as String?;
  String? get email => (_session?['user'] as Map?)?['email'] as String?;
  String? get _token => _session?['access_token'] as String?;
  void dispose() => _http.close(force: true);

  Future<dynamic> _send(String method, String path, {Map<String,String>? query,
    Object? body, String? token, String? prefer}) async {
    try {
      return await (() async {
        final uri = Uri.parse('$origin$path').replace(queryParameters: query);
        final request = await _http.openUrl(method, uri);
        request.followRedirects = false;
        request.headers.set('apikey', publicKey);
        request.headers.set('Content-Type', 'application/json');
        if (token != null) request.headers.set('Authorization', 'Bearer $token');
        if (prefer != null) request.headers.set('Prefer', prefer);
        if (body != null) request.write(jsonEncode(body));
        final response = await request.close();
        final out = BytesBuilder(copy: false);
        await for (final part in response) {
          if (out.length + part.length > 10 * 1024 * 1024) {
            throw const CloudFailure('Resposta maior que o limite.');
          }
          out.add(part);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 409) throw const CloudFailure('Há uma versão diferente na nuvem. Consulte antes de enviar.');
          if (response.statusCode == 429) throw const CloudFailure('Aguarde antes de repetir a operação.');
          throw const CloudFailure('Não foi possível concluir com a Conta Miau. Confira acesso e configuração.');
        }
        if (out.length == 0) return null;
        return jsonDecode(utf8.decode(out.takeBytes()));
      })().timeout(const Duration(seconds: 45));
    } on CloudFailure { rethrow; }
    catch (_) { throw const CloudFailure('Falha de conexão ou resposta inválida. Os dados locais foram mantidos.'); }
  }
  Future<void> _accept(dynamic data, {String? expectedId}) async {
    if (data is! Map<String,dynamic> || data['access_token'] is! String ||
        data['refresh_token'] is! String) {
      throw const CloudFailure('Sessão inválida.');
    }
    final user = await _send('GET', '/auth/v1/user', token: data['access_token'] as String);
    if (user is! Map<String,dynamic> || user['id'] is! String ||
        (expectedId != null && user['id'] != expectedId)) {
      throw const CloudFailure('Identidade não confirmada.');
    }
    final seconds = (data['expires_in'] as num?)?.toInt() ?? 3600;
    final session = {...data, 'user': user, 'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds};
    await storage.write(key: sessionKey, value: jsonEncode(session));
    _session = session;
  }
  Future<void> load() async {
    final raw = await storage.read(key: sessionKey);
    if (raw == null) return;
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String,dynamic> || parsed['refresh_token'] is! String ||
        parsed['access_token'] is! String || parsed['user'] is! Map ||
        (parsed['user'] as Map)['id'] is! String) {
      throw const CloudFailure('Sessão local inválida. Saia da conta para entrar novamente.');
    }
    final expiry = parsed['expires_at'] as num? ?? 0;
    final id = (parsed['user'] as Map)['id'] as String;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':parsed['refresh_token']});
      await _accept(result, expectedId: id);
    } else {
      final user = await _send('GET', '/auth/v1/user', token: parsed['access_token'] as String);
      if (user is! Map || user['id'] != id) throw const CloudFailure('Identidade não confirmada.');
      _session = parsed;
    }
  }
  Future<void> signIn(String address, String password) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':address.trim(), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    await storage.delete(key: sessionKey);
    _session = null;
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':_session!['refresh_token']});
      await _accept(result, expectedId: id);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final data = await _rest('GET','miau_carro_shared',query:{
      'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
      'order':'updated_at.desc','limit':'100',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
).hasMatch(code)) throw const CloudFailure('Informe o código do e-mail.');
    return code;
  }
  Future<bool> signUp(String address, String password) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    _newPassword(password);
    final result = await _send('POST','/auth/v1/signup',body:{'email':_address(address),'password':password});
    if (result is Map<String,dynamic> && result['access_token'] != null) {
      await _accept(result);
      return true;
    }
    return false;
  }
  Future<void> resendSignup(String address) async {
    await _send('POST','/auth/v1/resend',body:{'email':_address(address),'type':'signup'});
  }
  Future<void> confirmSignup(String address, String code) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST','/auth/v1/verify',body:{'email':_address(address),'token':_code(code),'type':'email'});
    if (result is! Map<String,dynamic> || result['user'] is! Map ||
        (result['user'] as Map)['email']?.toString().toLowerCase()!=address.trim().toLowerCase()) {
      throw const CloudFailure('Identidade de confirmação inválida.');
    }
    await _accept(result);
  }
  Future<void> requestRecovery(String address) async {
    await _send('POST','/auth/v1/recover',body:{'email':_address(address)});
  }
  /// Recovery token is never installed as an app session or used for backup.
  Future<void> resetPassword(String address,String code,String password) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    _newPassword(password);
    final recovery = await _send('POST','/auth/v1/verify',body:{'email':_address(address),'token':_code(code),'type':'recovery'});
    if (recovery is! Map<String,dynamic> || recovery['access_token'] is! String) {
      throw const CloudFailure('Recuperação inválida.');
    }
    final token = recovery['access_token'] as String;
    final user = await _verifiedUser(token,oauth:false);
    if (user['email']?.toString().toLowerCase()!=address.trim().toLowerCase()) throw const CloudFailure('Conta de recuperação não corresponde.');
    try {
      final updated = await _send('PUT','/auth/v1/user',token:token,body:{'password':password});
      if (updated is! Map || updated['id']!=user['id']) throw const CloudFailure('Não foi possível confirmar a troca de senha.');
    } finally {
      try { await _send('POST','/auth/v1/logout',query:{'scope':'local'},token:token); } catch (_) { /* never persist the recovery session */ }
    }
  }
  static String _random() {
    final random = Random.secure();
    return base64Url.encode(List<int>.generate(32,(_)=>random.nextInt(256))).replaceAll('=','');
  }
  Future<Uri> beginOAuth() async {
    if (!oauthReady || userId != null) throw const CloudFailure('Acesso central indisponível.');
    final state=_random(), verifier=_random();
    final challenge=base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=','');
    await storage.write(key:oauthPending,value:jsonEncode({'state':state,'verifier':verifier,
      'created':DateTime.now().millisecondsSinceEpoch,'client':oauthClientId}));
    return Uri.parse('$origin/auth/v1/oauth/authorize').replace(queryParameters:{
      'response_type':'code','client_id':oauthClientId,'redirect_uri':oauthRedirect,'scope':'email',
      'state':state,'code_challenge':challenge,'code_challenge_method':'S256',
    });
  }
  Future<void> cancelOAuth() => storage.delete(key:oauthPending);
  Future<void> completeOAuth(Uri uri) async {
    if (!oauthReady || userId != null) throw const CloudFailure('Acesso central indisponível.');
    final raw=await storage.read(key:oauthPending);
    if (raw==null) throw const CloudFailure('Solicitação de acesso ausente.');
    final pending=jsonDecode(raw) as Map<String,dynamic>;
    final params=uri.queryParametersAll;
    final elapsed=DateTime.now().millisecondsSinceEpoch-(pending['created'] as int);
    if (uri.hasFragment || uri.replace(query:'').toString().replaceFirst(RegExp(r'\?
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':address.trim(), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    await storage.delete(key: sessionKey);
    _session = null;
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':_session!['refresh_token']});
      await _accept(result, expectedId: id);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final data = await _rest('GET','miau_carro_shared',query:{
      'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
      'order':'updated_at.desc','limit':'100',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
).hasMatch(oauthClientId);
  static const oauthPending = 'miau_carro_oauth_pending';
  static const sessionKey = 'miau_carro_session_v1';
  static const cloudLimit = 6 * 1024 * 1024;
  final FlutterSecureStorage storage = const FlutterSecureStorage();
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  Map<String, dynamic>? _session;
  String? get userId => (_session?['user'] as Map?)?['id'] as String?;
  String? get email => (_session?['user'] as Map?)?['email'] as String?;
  String? get _token => _session?['access_token'] as String?;
  void dispose() => _http.close(force: true);

  Future<dynamic> _send(String method, String path, {Map<String,String>? query,
    Object? body, String? token, String? prefer}) async {
    try {
      return await (() async {
        final uri = Uri.parse('$origin$path').replace(queryParameters: query);
        final request = await _http.openUrl(method, uri);
        request.followRedirects = false;
        request.headers.set('apikey', publicKey);
        request.headers.set('Content-Type', 'application/json');
        if (token != null) request.headers.set('Authorization', 'Bearer $token');
        if (prefer != null) request.headers.set('Prefer', prefer);
        if (body != null) request.write(jsonEncode(body));
        final response = await request.close();
        final out = BytesBuilder(copy: false);
        await for (final part in response) {
          if (out.length + part.length > 10 * 1024 * 1024) {
            throw const CloudFailure('Resposta maior que o limite.');
          }
          out.add(part);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 409) throw const CloudFailure('Há uma versão diferente na nuvem. Consulte antes de enviar.');
          if (response.statusCode == 429) throw const CloudFailure('Aguarde antes de repetir a operação.');
          throw const CloudFailure('Não foi possível concluir com a Conta Miau. Confira acesso e configuração.');
        }
        if (out.length == 0) return null;
        return jsonDecode(utf8.decode(out.takeBytes()));
      })().timeout(const Duration(seconds: 45));
    } on CloudFailure { rethrow; }
    catch (_) { throw const CloudFailure('Falha de conexão ou resposta inválida. Os dados locais foram mantidos.'); }
  }
  Future<void> _accept(dynamic data, {String? expectedId}) async {
    if (data is! Map<String,dynamic> || data['access_token'] is! String ||
        data['refresh_token'] is! String) {
      throw const CloudFailure('Sessão inválida.');
    }
    final user = await _send('GET', '/auth/v1/user', token: data['access_token'] as String);
    if (user is! Map<String,dynamic> || user['id'] is! String ||
        (expectedId != null && user['id'] != expectedId)) {
      throw const CloudFailure('Identidade não confirmada.');
    }
    final seconds = (data['expires_in'] as num?)?.toInt() ?? 3600;
    final session = {...data, 'user': user, 'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds};
    await storage.write(key: sessionKey, value: jsonEncode(session));
    _session = session;
  }
  Future<void> load() async {
    final raw = await storage.read(key: sessionKey);
    if (raw == null) return;
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String,dynamic> || parsed['refresh_token'] is! String ||
        parsed['access_token'] is! String || parsed['user'] is! Map ||
        (parsed['user'] as Map)['id'] is! String) {
      throw const CloudFailure('Sessão local inválida. Saia da conta para entrar novamente.');
    }
    final expiry = parsed['expires_at'] as num? ?? 0;
    final id = (parsed['user'] as Map)['id'] as String;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':parsed['refresh_token']});
      await _accept(result, expectedId: id);
    } else {
      final user = await _send('GET', '/auth/v1/user', token: parsed['access_token'] as String);
      if (user is! Map || user['id'] != id) throw const CloudFailure('Identidade não confirmada.');
      _session = parsed;
    }
  }
  Future<void> signIn(String address, String password) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':address.trim(), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    await storage.delete(key: sessionKey);
    _session = null;
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':_session!['refresh_token']});
      await _accept(result, expectedId: id);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final data = await _rest('GET','miau_carro_shared',query:{
      'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
      'order':'updated_at.desc','limit':'100',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
),'')!=oauthRedirect ||
        elapsed<0 || elapsed>600000 || pending['client']!=oauthClientId ||
        params['state']?.length!=1 || params['state']!.single!=pending['state']) {
      throw const CloudFailure('Retorno de acesso inválido ou expirado.');
    }
    // Consume only the matching transaction, before exchanging the code.
    await cancelOAuth();
    if (params.containsKey('error') || params['code']?.length!=1 || params['code']!.single.isEmpty) {
      throw const CloudFailure('A autorização não foi concluída.');
    }
    final result=await _send('POST','/auth/v1/oauth/token',form:true,body:<String,String>{
      'grant_type':'authorization_code','client_id':oauthClientId,'redirect_uri':oauthRedirect,
      'code':params['code']!.single,'code_verifier':pending['verifier'] as String,
    });
    await _accept(result,oauth:true);
  }
  Future<void> signIn(String address, String password) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':address.trim(), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    await storage.delete(key: sessionKey);
    _session = null;
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':_session!['refresh_token']});
      await _accept(result, expectedId: id);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final data = await _rest('GET','miau_carro_shared',query:{
      'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
      'order':'updated_at.desc','limit':'100',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
).hasMatch(oauthClientId);
  static const oauthPending = 'miau_carro_oauth_pending';
  static const sessionKey = 'miau_carro_session_v1';
  static const cloudLimit = 6 * 1024 * 1024;
  final FlutterSecureStorage storage = const FlutterSecureStorage();
  final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  Map<String, dynamic>? _session;
  String? get userId => (_session?['user'] as Map?)?['id'] as String?;
  String? get email => (_session?['user'] as Map?)?['email'] as String?;
  String? get _token => _session?['access_token'] as String?;
  void dispose() => _http.close(force: true);

  Future<dynamic> _send(String method, String path, {Map<String,String>? query,
    Object? body, String? token, String? prefer}) async {
    try {
      return await (() async {
        final uri = Uri.parse('$origin$path').replace(queryParameters: query);
        final request = await _http.openUrl(method, uri);
        request.followRedirects = false;
        request.headers.set('apikey', publicKey);
        request.headers.set('Content-Type', 'application/json');
        if (token != null) request.headers.set('Authorization', 'Bearer $token');
        if (prefer != null) request.headers.set('Prefer', prefer);
        if (body != null) request.write(jsonEncode(body));
        final response = await request.close();
        final out = BytesBuilder(copy: false);
        await for (final part in response) {
          if (out.length + part.length > 10 * 1024 * 1024) {
            throw const CloudFailure('Resposta maior que o limite.');
          }
          out.add(part);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 409) throw const CloudFailure('Há uma versão diferente na nuvem. Consulte antes de enviar.');
          if (response.statusCode == 429) throw const CloudFailure('Aguarde antes de repetir a operação.');
          throw const CloudFailure('Não foi possível concluir com a Conta Miau. Confira acesso e configuração.');
        }
        if (out.length == 0) return null;
        return jsonDecode(utf8.decode(out.takeBytes()));
      })().timeout(const Duration(seconds: 45));
    } on CloudFailure { rethrow; }
    catch (_) { throw const CloudFailure('Falha de conexão ou resposta inválida. Os dados locais foram mantidos.'); }
  }
  Future<void> _accept(dynamic data, {String? expectedId}) async {
    if (data is! Map<String,dynamic> || data['access_token'] is! String ||
        data['refresh_token'] is! String) {
      throw const CloudFailure('Sessão inválida.');
    }
    final user = await _send('GET', '/auth/v1/user', token: data['access_token'] as String);
    if (user is! Map<String,dynamic> || user['id'] is! String ||
        (expectedId != null && user['id'] != expectedId)) {
      throw const CloudFailure('Identidade não confirmada.');
    }
    final seconds = (data['expires_in'] as num?)?.toInt() ?? 3600;
    final session = {...data, 'user': user, 'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds};
    await storage.write(key: sessionKey, value: jsonEncode(session));
    _session = session;
  }
  Future<void> load() async {
    final raw = await storage.read(key: sessionKey);
    if (raw == null) return;
    final parsed = jsonDecode(raw);
    if (parsed is! Map<String,dynamic> || parsed['refresh_token'] is! String ||
        parsed['access_token'] is! String || parsed['user'] is! Map ||
        (parsed['user'] as Map)['id'] is! String) {
      throw const CloudFailure('Sessão local inválida. Saia da conta para entrar novamente.');
    }
    final expiry = parsed['expires_at'] as num? ?? 0;
    final id = (parsed['user'] as Map)['id'] as String;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':parsed['refresh_token']});
      await _accept(result, expectedId: id);
    } else {
      final user = await _send('GET', '/auth/v1/user', token: parsed['access_token'] as String);
      if (user is! Map || user['id'] != id) throw const CloudFailure('Identidade não confirmada.');
      _session = parsed;
    }
  }
  Future<void> signIn(String address, String password) async {
    if (userId != null) throw const CloudFailure('Saia da conta atual primeiro.');
    final result = await _send('POST', '/auth/v1/token', query: {'grant_type':'password'},
      body: {'email':address.trim(), 'password':password});
    await _accept(result);
  }
  Future<void> signOut() async {
    // Local sign-out remains available even offline. No garage data deleted.
    await storage.delete(key: sessionKey);
    _session = null;
  }
  Future<String> _access() async {
    if (!enabled) throw const CloudFailure('Integração de nuvem ainda não habilitada.');
    final id = userId;
    if (id == null) throw const CloudFailure('Entre na Conta Miau.');
    final expiry = _session!['expires_at'] as num? ?? 0;
    if (expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60) {
      final result = await _send('POST', '/auth/v1/token',
        query: {'grant_type':'refresh_token'}, body: {'refresh_token':_session!['refresh_token']});
      await _accept(result, expectedId: id);
    }
    return _token!;
  }
  Future<dynamic> _rest(String method, String path, {Map<String,String>? query, Object? body, String? prefer}) async {
    final token = await _access();
    return _send(method, '/rest/v1/$path', query: query, body: body, token: token, prefer: prefer);
  }
  String _baselineKey(String id) {
    final user = userId;
    if (user == null) throw const CloudFailure('Entre na Conta Miau.');
    return 'miau_carro_shared_baseline_${user}_$id';
  }
  Future<int?> baseline(String id) async => int.tryParse(await storage.read(key: _baselineKey(id)) ?? '');
  Future<void> markBaseline(String id, int revision) => storage.write(key: _baselineKey(id), value: revision.toString());

  Future<List<Map<String,dynamic>>> backups() async {
    final data = await _rest('GET','miau_carro_backups', query: {
      'select':'id,created_at', 'order':'created_at.desc', 'limit':'3',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> uploadBackup(String id, Uint8List bytes) async {
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup maior que 6 MB. Use o arquivo local.');
    await _rest('POST','rpc/miau_carro_save_backup',body:{'p_id':id,'p_ciphertext':base64Encode(bytes)});
  }
  Future<Uint8List> downloadBackup(String id) async {
    final data = await _rest('GET','miau_carro_backups',query:{'id':'eq.$id','select':'ciphertext','limit':'1'});
    final rows = data as List;
    if (rows.length != 1) throw const CloudFailure('Backup não encontrado.');
    final bytes = base64Decode((rows.single as Map)['ciphertext'] as String);
    if (bytes.length > cloudLimit) throw const CloudFailure('Backup fora do limite.');
    return bytes;
  }
  Future<void> deleteBackup(String id) async {
    final result = await _rest('DELETE','miau_carro_backups',query:{'id':'eq.$id'},prefer:'return=representation');
    if (result is! List || result.length != 1) throw const CloudFailure('Backup não encontrado ou não excluído.');
  }
  Future<List<Map<String,dynamic>>> garages() async {
    final data = await _rest('GET','miau_carro_shared',query:{
      'select':'id,owner_id,member_id,vehicle_id,revision,updated_at,payload',
      'order':'updated_at.desc','limit':'100',
    });
    return (data as List).cast<Map<String,dynamic>>();
  }
  Future<void> createShared(String id, String partner, GarageSnapshot subset) async {
    await _rest('POST','miau_carro_shared',body:{
      'id':id,'owner_id':userId,'member_id':partner,
      'vehicle_id':subset.activeId,'revision':0,'payload':jsonDecode(subset.encode()),
    });
  }
  Future<void> publish(String id, int revision, GarageSnapshot subset) async {
    final data = await _rest('PATCH','miau_carro_shared',query:{
      'id':'eq.$id','revision':'eq.$revision',
    },body:{'payload':jsonDecode(subset.encode()),'revision':revision+1},
      prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Versão alterada por outra pessoa. Atualize a lista antes de tentar novamente.');
  }
  Future<void> revoke(String id) async {
    final data = await _rest('DELETE','miau_carro_shared',query:{'id':'eq.$id'},prefer:'return=representation');
    if (data is! List || data.length != 1) throw const CloudFailure('Somente o proprietário pode revogar este compartilhamento.');
  }
}

/// Private documents and files are never placed in the shared payload.
GarageSnapshot sharedSubset(GarageSnapshot source, String vehicleId) {
  final vehicle = source.vehicles.firstWhere((v) => v.id == vehicleId);
  return GarageSnapshot(vehicles:[vehicle], activeId:vehicleId, welcomed:true,
    careTasks:source.careTasks.where((r)=>r.vehicleId==vehicleId).toList(),
    careHistory:source.careHistory.where((r)=>r.vehicleId==vehicleId).toList(),
    expenses:source.expenses.where((r)=>r.vehicleId==vehicleId).toList(),
    records:source.records.where((r)=>r.vehicleId==vehicleId && r.kind!='document' && r.attachments.isEmpty).toList());
}
GarageSnapshot validateShared(Object? payload, String vehicleId) {
  final s = GarageSnapshot.decode(jsonEncode(payload));
  if (s.vehicles.length != 1 || s.activeId != vehicleId ||
      s.records.any((r)=>r.kind=='document'||r.vehicleId==null||r.attachments.isNotEmpty)) {
    throw const CloudFailure('Conteúdo compartilhado inválido.');
  }
  return s;
}

/// Explicitly replace shared vehicle scope; preserve local private records.
GarageSnapshot mergeShared(GarageSnapshot local, GarageSnapshot remote) {
  final id = remote.activeId!;
  final privateRecords = local.records.where((r)=>r.vehicleId!=id || r.kind=='document' || r.attachments.isNotEmpty).toList();
  final privateIds = privateRecords.map((r)=>r.id).toSet();
  final remoteIds = remote.records.map((r)=>r.id).toSet();
  if (privateIds.any(remoteIds.contains)) {
    throw const CloudFailure('Um registro local privado coincide com o compartilhado. Resolva-o antes de importar.');
  }
  final vehicles = [...local.vehicles.where((v)=>v.id!=id),remote.active!];
  return GarageSnapshot(vehicles:vehicles, activeId:local.activeId??id, welcomed:true,
    careTasks:[...local.careTasks.where((r)=>r.vehicleId!=id),...remote.careTasks],
    careHistory:[...local.careHistory.where((r)=>r.vehicleId!=id),...remote.careHistory],
    expenses:[...local.expenses.where((r)=>r.vehicleId!=id),...remote.expenses],
    records:<VehicleRecord>[...privateRecords,...remote.records]);
}
