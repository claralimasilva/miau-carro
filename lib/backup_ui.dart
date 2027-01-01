import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'backup.dart';
import 'carro_cloud.dart';
import 'garage.dart';
import 'cloud_automation.dart';
import 'google_mark.dart';

class BackupSettings extends StatelessWidget {
  const BackupSettings({super.key, required this.garage, required this.automation});
  final GarageController garage;
  final CloudAutomation automation;
  @override Widget build(BuildContext context) => Column(children: [
    ListTile(leading: const Icon(Icons.backup_outlined), title: const Text('Backup e restauração'),
      subtitle: const Text('Cópia criptografada, incluindo anexos'),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BackupPage(garage: garage, automation: automation)))),
    ListTile(leading: const Icon(Icons.person_outline), title: const Text('Conta Miau e garagem compartilhada'),
      subtitle: const Text(CarroCloud.enabled ? 'Acesso opcional, backups e compartilhamento' : 'Integração de nuvem aguardando validação'),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CloudPage(garage: garage, automation: automation)))),
  ]);
}

Future<String?> backupPassword(BuildContext context, {required bool create}) async {
  return showDialog<String>(context: context, builder: (_) => _PasswordDialog(create: create));
}
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.create});
  final bool create;
  @override State<_PasswordDialog> createState() => _PasswordDialogState();
}
class _PasswordDialogState extends State<_PasswordDialog> {
  final first = TextEditingController(), second = TextEditingController();
  String? error;
  @override void dispose() { first.dispose(); second.dispose(); super.dispose(); }
  void submit() {
    if (first.text.length < 10 || first.text.length > 256 ||
        (widget.create && first.text != second.text)) {
      setState(() => error = 'Use de 10 a 256 caracteres e confira a confirmação.');
      return;
    }
    Navigator.pop(context, first.text);
  }
  @override Widget build(BuildContext context) => AlertDialog(
    scrollable: true, title: Text(widget.create ? 'Proteger backup' : 'Senha do backup'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('A senha é exclusiva da cópia. Não pode ser recuperada pela Conta Miau.'),
      const SizedBox(height: 12),
      TextField(controller: first, obscureText: true, autocorrect: false, enableSuggestions: false,
        decoration: const InputDecoration(labelText: 'Senha do backup', border: OutlineInputBorder())),
      if (widget.create) ...[
        const SizedBox(height: 12),
        TextField(controller: second, obscureText: true, autocorrect: false, enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Repetir senha', border: OutlineInputBorder())),
      ],
      if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(onPressed: submit, child: Text(widget.create ? 'Proteger' : 'Abrir cópia')),
    ]);
}
Future<bool> confirmRestore(BuildContext context, GarageSnapshot snapshot) async =>
  await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
    scrollable: true, title: const Text('Substituir a garagem deste aparelho?'),
    content: Text('A cópia contém ${snapshot.vehicles.length} veículo(s), ${snapshot.careTasks.length} cuidado(s), ${snapshot.expenses.length} gasto(s) e ${snapshot.records.length} registro(s). Ela substituirá os dados atuais e pausará as automações de nuvem. Exporte uma cópia de segurança antes de continuar.'),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restaurar backup'))],
  )) ?? false;

/// One compact status and action group; recalculated when garage changes.
class BackupCapacity extends StatelessWidget {
  const BackupCapacity({super.key, required this.garage, required this.limit, required this.actions});
  final GarageController garage;
  final int limit;
  final Widget Function(bool fits) actions;
  @override Widget build(BuildContext context) => ListenableBuilder(
    listenable: garage, builder: (context, _) {
      final snapshot = garage.snapshot;
      if (snapshot == null || garage.loadFailed) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Tamanho indisponível. Carregue a garagem antes de criar uma cópia.'),
          actions(false),
        ]);
      }
      final size = BackupSize.fromSnapshot(snapshot);
      final reason = size.blockingReason(limit);
      final color = Theme.of(context).colorScheme;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Tamanho estimado: ${BackupSize.formatBytes(size.totalBytes)} de ${BackupSize.formatBytes(limit)}',
          style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text('${size.attachmentCount} anexo(s) · ${BackupSize.formatBytes(size.attachmentBytes)} em arquivos'),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: (size.totalBytes / limit).clamp(0.0, 1.0).toDouble(),
          color: reason == null ? null : color.error, semanticsLabel: 'Ocupação do limite do backup'),
        if (reason != null) ...[
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.warning_amber_rounded, color: color.error),
            const SizedBox(width: 8),
            Expanded(child: Text(reason, style: TextStyle(color: color.error))),
          ]),
        ],
        const SizedBox(height: 12),
        actions(reason == null && !garage.busy),
      ]);
    });
}

class BackupPage extends StatefulWidget {
  const BackupPage({super.key, required this.garage, required this.automation});
  final GarageController garage;
  final CloudAutomation automation;
  @override State<BackupPage> createState() => _BackupPageState();
}
class _BackupPageState extends State<BackupPage> {
  final codec = BackupCodec();
  bool busy = false;
  String? message;
  Future<void> run(Future<void> Function() action) async {
    if (busy || widget.garage.busy || widget.garage.loadFailed || widget.garage.snapshot == null) return;
    setState(() { busy = true; message = null; });
    try { await widget.automation.exclusive(action); }
    on BackupCapacityFailure catch (e) { if (mounted) setState(() => message = e.message); }
    catch (_) { if (mounted) setState(() => message = 'Não foi possível concluir. Confira a senha, o arquivo e o limite de 24 MiB. Os registros atuais foram preservados se a restauração não foi confirmada.'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> export() => run(() async {
    final snapshot = widget.garage.snapshot!;
    BackupSize.fromSnapshot(snapshot).requireFits(BackupSize.localLimit);
    final password = await backupPassword(context, create: true);
    if (password == null || !mounted) return;
    final bytes = await codec.encode(snapshot, password);
    if (!mounted) return;
    final saved = await codec.saveFile(bytes);
    if (mounted) setState(() => message = saved ? 'Backup criptografado salvo.' : 'Exportação cancelada.');
  });
  Future<void> restore() => run(() async {
    final local = widget.garage.snapshot!.encode();
    final bytes = await codec.chooseFile();
    if (!mounted || bytes == null) return;
    final password = await backupPassword(context, create: false);
    if (!mounted || password == null) return;
    final preview = await codec.preview(bytes, password);
    if (!mounted) return;
    final confirm = await confirmRestore(context, preview);
    if (!confirm || !mounted) return;
    if (widget.garage.snapshot?.encode() != local) throw StateError('Dados alterados');
    await widget.automation.pauseAll();
    await codec.restoreFiles(bytes, password, preview);
    await widget.garage.restoreSnapshot(preview, local);
    if (mounted) setState(() => message = 'Garagem restaurada neste aparelho.');
  });
  @override Widget build(BuildContext context) => PopScope(canPop: !busy, child: Scaffold(
    appBar: AppBar(title: const Text('Backup e restauração')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      Text('Cópia local', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text('Inclui veículos, cuidados, gastos, documentos, histórico e anexos. Funciona sem login e sem internet. Limite de 24 MiB por arquivo. Guarde a senha e a cópia em local seguro.'),
      const SizedBox(height: 16),
      BackupCapacity(garage: widget.garage, limit: BackupSize.localLimit,
        actions: (fits) => FilledButton.icon(onPressed: busy || !fits ? null : export,
          icon: const Icon(Icons.save_alt), label: const Text('Exportar backup'))),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: busy ? null : restore, icon: const Icon(Icons.restore),
        label: const Text('Restaurar de arquivo')),
      if (busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
      if (message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(message!)),
    ])),
  ));
}

class CloudPage extends StatefulWidget {
  const CloudPage({super.key, required this.garage, required this.automation});
  final GarageController garage;
  final CloudAutomation automation;
  @override State<CloudPage> createState() => _CloudPageState();
}
class _CloudPageState extends State<CloudPage> {
  CloudAutomation get automation => widget.automation;
  CarroCloud get cloud => automation.cloud;
  final codec = BackupCodec();
  final email = TextEditingController(), password = TextEditingController(), member = TextEditingController();
  final code = TextEditingController();
  String? challengeEmail;
  bool recovery = false;
  bool _manualBusy = false;
  bool get busy => _manualBusy || automation.busy;
  String? message;
  List<Map<String,dynamic>> backups = [], shared = [];
  @override void initState() {
    super.initState(); automation.addListener(_changed);
    if (CarroCloud.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !busy) run(() async { await automation.ensureLoaded(); await refresh(); });
      });
    }
  }
  String? _visibleUser;
  bool _needsRefresh=true;
  int _visibleRevision=-1;
  void _changed() {
    if (!mounted) return;
    if (_visibleRevision!=automation.cloudRevision) {
      _visibleRevision=automation.cloudRevision;
      _needsRefresh=true;
    }
    if (_visibleUser!=cloud.userId) {
      _visibleUser=cloud.userId; backups=[]; shared=[]; _needsRefresh=true;
    }
    setState(() {});
    if (!busy && cloud.userId!=null && _needsRefresh) {
      _needsRefresh=false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (busy) { _needsRefresh=true; return; }
        run(refresh);
      });
    }
  }
  @override void dispose() {
    automation.removeListener(_changed);
    email.dispose(); password.dispose(); member.dispose(); code.dispose(); super.dispose();
  }
  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() { _manualBusy = true; message = null; });
    try { await automation.exclusive(action); }
    on BackupCapacityFailure catch (e) { if (mounted) setState(() => message = e.message); }
    on CloudFailure catch (e) { if (mounted) setState(() => message = e.message); }
    catch (_) { if (mounted) setState(() => message = 'Não foi possível concluir. Os dados locais permanecem disponíveis.'); }
    finally { if (mounted) setState(() => _manualBusy = false); automation.schedule(immediate: true); }
  }
  Future<void> refresh() async {
    if (cloud.userId == null) return;
    final b = await cloud.backups(), s = await cloud.garages();
    for (final row in s) { validateShared(row['payload'], row['vehicle_id'] as String); }
    if (mounted) setState(() { _visibleUser=cloud.userId; _visibleRevision=automation.cloudRevision; _needsRefresh=false; backups = b; shared = s; });
  }
  Future<void> login() => run(() async {
    if (email.text.trim().isEmpty || password.text.isEmpty) throw const CloudFailure('Informe e-mail e senha da Conta Miau.');
    try {
      await cloud.cancelOAuth();
      await cloud.signIn(email.text, password.text);
    } on CloudFailure catch (e) {
      if (e.code=='email_not_confirmed' && mounted) {
        setState(() { challengeEmail=email.text.trim(); recovery=false; });
      }
      rethrow;
    } finally { if (mounted) password.clear(); }
    await refresh();
  });
  Future<void> register() => run(() async {
    final address=email.text.trim();
    await cloud.cancelOAuth();
    final connected=await cloud.signUp(address,password.text);
    if (!mounted) return;
    password.clear();
    if (!connected) {
      setState(() { challengeEmail=address; recovery=false; message='Confira o e-mail de confirmação da Conta Miau.'; });
    } else { await refresh(); }
  });
  Future<void> beginRecovery() => run(() async {
    final address=email.text.trim();
    await cloud.cancelOAuth();
    await cloud.requestRecovery(address);
    if (mounted) {
      setState(() {
        challengeEmail=address; recovery=true;
        message='Se existir uma conta, siga as instruções recebidas. Se o e-mail trouxer um código, informe-o aqui.';
      });
    }
  });
  Future<void> verifyCode() => run(() async {
    final address=challengeEmail;
    if (address==null) return;
    if (recovery) {
      await cloud.resetPassword(address,code.text,password.text);
      if (!mounted) return;
      setState(() { challengeEmail=null; recovery=false; message='Senha alterada. Entre novamente.'; });
    } else {
      await cloud.confirmSignup(address,code.text);
      if (!mounted) return;
      setState(() { challengeEmail=null; recovery=false; });
      await refresh();
    }
    if (mounted) { code.clear(); password.clear(); }
  });
  Future<void> toggleBackup(bool enable) => run(() async {
    if (!enable) {
      await automation.setBackup(null);
      return;
    }
    final snapshot = widget.garage.snapshot;
    if (snapshot == null || widget.garage.loadFailed || widget.garage.busy) throw const CloudFailure('Garagem indisponível.');
    BackupSize.fromSnapshot(snapshot).requireFits(BackupSize.cloudLimit);
    final yes=await confirm('Ativar backup automático?',
      'A senha ficará protegida no armazenamento seguro deste aparelho. A cópia criptografada incluirá documentos e anexos. O envio ocorre ao abrir e usar o aplicativo, quando houver alteração, no máximo uma vez a cada 24 horas. Guarde a senha para restaurar em outro dispositivo.',
      'Ativar backup');
    if (!mounted || !yes) return;
    final secret=await backupPassword(context,create:true);
    if (!mounted || secret==null) return;
    await automation.setBackup(secret);
  });
  Future<void> toggleSharing(String id,bool enable) => run(() async {
    if (enable) {
      final ok=await confirm('Sincronizar automaticamente?',
        'Alterações deste veículo serão enviadas e recebidas durante o uso do aplicativo. Mudanças independentes são mescladas; conflitos ficam parados até sua decisão.',
        'Ativar sincronização');
      if (!mounted || !ok) return;
    }
    await automation.setSharing(id,enable);
  });
  Future<void> resolve(String id) => run(() async {
    final keep=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      scrollable:true,title:const Text('Resolver registros em conflito'),
      content:const Text('As alterações independentes serão preservadas. Escolha a origem apenas dos registros que foram alterados de formas incompatíveis. Exporte um backup se precisar guardar ambas as versões.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        OutlinedButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Preferir nuvem')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Preferir aparelho')),
      ]));
    if (!mounted || keep==null) return;
    await automation.resolveConflict(id,keep);
    await refresh();
  });
  Future<void> upload() => run(() async {
    final snapshot = widget.garage.snapshot;
    if (snapshot == null || widget.garage.busy || widget.garage.loadFailed) throw const CloudFailure('Garagem indisponível.');
    BackupSize.fromSnapshot(snapshot).requireFits(BackupSize.cloudLimit);
    final secret = await backupPassword(context, create: true);
    if (!mounted || secret == null) return;
    final bytes = await codec.encode(snapshot, secret, limit: BackupSize.cloudLimit);
    await cloud.uploadBackup(const Uuid().v4(), bytes);
    await refresh();
    if (mounted) setState(() => message = 'Backup criptografado enviado.');
  });
  Future<void> download(String id) => run(() async {
    if (widget.garage.snapshot == null || widget.garage.busy || widget.garage.loadFailed) throw const CloudFailure('Garagem indisponível.');
    final local = widget.garage.snapshot!.encode();
    final bytes = await cloud.downloadBackup(id);
    if (!mounted) return;
    final secret = await backupPassword(context, create: false);
    if (!mounted || secret == null) return;
    final preview = await codec.preview(bytes, secret);
    if (!mounted) return;
    final ok = await confirmRestore(context, preview);
    if (!ok || !mounted) return;
    if (widget.garage.snapshot?.encode() != local) throw const CloudFailure('Garagem mudou. Tente novamente.');
    await automation.pauseAll();
    await codec.restoreFiles(bytes, secret, preview);
    await widget.garage.restoreSnapshot(preview, local);
    if (mounted) setState(() => message = 'Backup restaurado neste aparelho.');
  });
  Future<bool> confirm(String title, String body, String action) async =>
    await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(title), content: Text(body), scrollable: true, actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
      ])) ?? false;
  Future<void> share() => run(() async {
    final snapshot = widget.garage.snapshot;
    final vehicle = snapshot?.active;
    final recipient = member.text.trim();
    if (snapshot == null || vehicle == null || widget.garage.busy || widget.garage.loadFailed) {
      throw const CloudFailure('Selecione um veículo disponível.');
    }
    if (!RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$').hasMatch(recipient) ||
        recipient == cloud.userId) {
      throw const CloudFailure('Informe o ID de outra Conta Miau.');
    }
    final ok = await confirm('Compartilhar ${vehicle.name}?','A outra conta poderá ler e publicar alterações de cuidados, despesas e registros mecânicos sem anexos. CNH, documentos e arquivos ficam privados. Dados compartilhados não têm criptografia ponta a ponta.','Compartilhar');
    if (!mounted || !ok) return;
    if (widget.garage.snapshot?.encode()!=snapshot.encode()) throw const CloudFailure('Garagem mudou. Confira o veículo antes de compartilhar.');
    final sharingId = const Uuid().v4();
    await cloud.createShared(sharingId, recipient, sharedSubset(snapshot, vehicle.id));
    await automation.remember(sharingId, 0, sharedSubset(snapshot, vehicle.id));
    if (mounted) member.clear();
    await refresh();
    if (mounted) setState(() => message = 'Garagem compartilhada com a conta indicada.');
  });
  Future<void> pull(Map<String,dynamic> row) => run(() async {
    if (widget.garage.snapshot == null || widget.garage.busy || widget.garage.loadFailed) throw const CloudFailure('Garagem indisponível.');
    final current = await cloud.garages();
    final match=current.where((r)=>r['id']==row['id']);
    if (match.isEmpty) throw const CloudFailure('Compartilhamento indisponível.');
    row=match.first;
    if (!mounted) return;
    final local = widget.garage.snapshot!;
    final remote = validateShared(row['payload'], row['vehicle_id'] as String);
    final merged = mergeShared(local, remote);
    final ok = await confirm('Receber versão ${row['revision']}?',
      'Isso substitui os dados compartilháveis deste veículo pelos da nuvem. Documentos, anexos privados e outros veículos permanecem. Exporte antes se precisar preservar alterações locais.',
      'Receber versão');
    if (!mounted || !ok) return;
    await widget.garage.restoreSnapshot(merged, local.encode());
    await automation.remember(row['id'] as String, row['revision'] as int, remote);
    if (mounted) setState(() => message = 'Versão recebida neste aparelho.');
  });
  Future<void> push(Map<String,dynamic> row) => run(() async {
    if (widget.garage.snapshot == null || widget.garage.busy || widget.garage.loadFailed) throw const CloudFailure('Garagem indisponível.');
    final current=await cloud.garages();
    final match=current.where((r)=>r['id']==row['id']);
    if (match.isEmpty) throw const CloudFailure('Compartilhamento indisponível.');
    row=match.first;
    if (!mounted) return;
    final local = widget.garage.snapshot!;
    final id = row['vehicle_id'] as String;
    if (!local.vehicles.any((v)=>v.id==id)) throw const CloudFailure('Receba a garagem antes de publicar.');
    final remote = validateShared(row['payload'], id);
    if ((await automation.readVersion(row['id'] as String))?.revision != row['revision']) {
      throw const CloudFailure('Receba a versão compartilhada atual antes de publicar alterações. Exporte um backup se precisar preservar seus dados locais.');
    }
    if (!mounted) return;
    final ok = await confirm('Publicar versão deste aparelho?',
      'A versão compartilhada ${row['revision']} de ${remote.active!.name} será substituída. Revise as alterações da outra pessoa antes. Se a versão mudar durante o envio, a operação será recusada.',
      'Publicar alterações');
    if (!mounted || !ok) return;
    if (widget.garage.snapshot?.encode()!=local.encode()) throw const CloudFailure('Garagem mudou. Revise antes de publicar.');
    await cloud.publish(row['id'] as String, row['revision'] as int, sharedSubset(local,id));
    await automation.remember(row['id'] as String, (row['revision'] as int) + 1, sharedSubset(local,id));
    await refresh();
    if (mounted) setState(() => message = 'Alterações publicadas.');
  });
  @override Widget build(BuildContext context) => PopScope(canPop: !busy, child: Scaffold(
    appBar: AppBar(title: const Text('Conta Miau')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      if (!CarroCloud.enabled) ...[
        Text('Nuvem ainda indisponível', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('O backup local criptografado já está disponível. A integração de conta e garagem compartilhada exige validação do servidor antes de ser ativada.'),
      ] else ...[
        if (cloud.userId == null) ...[
          const Text('Use ou crie sua Conta Miau. Entrar não envia a garagem automaticamente.'),
          const SizedBox(height: 12),
          TextField(controller: email, enabled: !busy && challengeEmail==null, keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'E-mail', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          if (challengeEmail==null || recovery) TextField(controller: password, enabled: !busy, obscureText: true, autocorrect: false, enableSuggestions: false,
            decoration: InputDecoration(labelText: recovery?'Nova senha':'Senha', border: const OutlineInputBorder())),
          const SizedBox(height: 12),
          if (challengeEmail==null) ...[
            FilledButton(onPressed: busy ? null : login, child: const Text('Entrar')),
            OutlinedButton(onPressed:busy?null:register,child:const Text('Criar Conta Miau')),
            TextButton(onPressed:busy?null:beginRecovery,child:const Text('Esqueci minha senha')),
            if (CarroCloud.oauthReady) FilledButton.tonal(
              onPressed: busy ? null : () => run(() async {
                await automation.openOAuth();
                if (mounted) {
                  setState(() => message = 'Conclua o acesso no navegador.');
                }
              }),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GoogleMark(size: 20),
                  SizedBox(width: 8),
                  Flexible(child: Text('Continuar com Google')),
                ],
              ),
            ),
          ] else ...[
            TextField(controller:code,enabled:!busy,keyboardType:TextInputType.number,
              decoration:const InputDecoration(labelText:'Código recebido por e-mail',border:OutlineInputBorder())),
            FilledButton(onPressed:busy?null:verifyCode,child:Text(recovery?'Redefinir senha':'Confirmar e-mail')),
            TextButton(onPressed:busy?null:()=>run(() async {
              if (recovery) { await cloud.requestRecovery(challengeEmail!); }
              else { await cloud.resendSignup(challengeEmail!); }
              if (mounted) setState(()=>message='Confira sua caixa de e-mail.');
            }),child:const Text('Reenviar')),
            TextButton(onPressed:busy?null:()=>setState(() {challengeEmail=null;recovery=false;code.clear();password.clear();}),child:const Text('Voltar')),
          ],
          TextButton(onPressed: busy ? null : () => run(() async { await automation.signOut(); if (mounted) setState(() { backups=[]; shared=[]; }); }),
            child: const Text('Limpar sessão deste aparelho')),
        ] else ...[
          Text(cloud.email ?? 'Conta conectada', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          SelectableText('ID da conta: ${cloud.userId}'),
          TextButton.icon(onPressed: busy ? null : () async {
            await Clipboard.setData(ClipboardData(text: cloud.userId!));
            if (mounted) setState(() => message = 'ID copiado.');
          }, icon: const Icon(Icons.copy), label: const Text('Copiar ID para compartilhar')),
          Wrap(spacing: 8,runSpacing: 8,children:[
            OutlinedButton(onPressed: busy ? null : () => run(refresh), child: const Text('Atualizar lista')),
            TextButton(onPressed: busy ? null : () => run(() async {
              await automation.signOut(); if (mounted) setState(() { backups=[]; shared=[]; });
            }), child: const Text('Sair da conta')),
          ]),
          const Divider(),
          Text('Backups na nuvem', style: Theme.of(context).textTheme.titleLarge),
          const Text('Até três cópias de 6 MiB, criptografadas por senha. A restauração é sempre confirmada.'),
          const SizedBox(height: 8),
          BackupCapacity(garage: widget.garage, limit: BackupSize.cloudLimit, actions: (fits) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(title: const Text('Backup automático'), value: automation.automaticBackup,
                onChanged: busy || (!fits && !automation.automaticBackup) ? null : toggleBackup),
              const Text('Envio em uso, ao reabrir ou voltar à conexão. Não funciona com o app encerrado.'),
              const SizedBox(height: 8),
              FilledButton(onPressed: busy || !fits ? null : upload, child: const Text('Enviar backup')),
            ])),
          for (final b in backups) Card(child: ListTile(
            title: Text(DateTime.tryParse(b['created_at'] as String)?.toLocal().toString().split('.').first ?? 'Backup'),
            onTap: busy ? null : () => download(b['id'] as String),
            trailing: PopupMenuButton<String>(enabled: !busy, itemBuilder: (_) => const [
              PopupMenuItem(value:'restore',child:Text('Restaurar')),PopupMenuItem(value:'delete',child:Text('Excluir backup')),
            ],onSelected:(v) {
              if (v=='restore') { download(b['id'] as String); }
              else { run(() async { final yes=await confirm('Excluir backup?','Esta cópia será removida da nuvem.','Excluir backup'); if (!mounted || !yes) return; await cloud.deleteBackup(b['id'] as String); await refresh(); }); }
            }))),
          const Divider(),
          Text('Garagem compartilhada', style: Theme.of(context).textTheme.titleLarge),
          const Text('Compartilhe somente com alguém de confiança. Receba a primeira versão e ative a sincronização por veículo.'),
          const SizedBox(height: 8),
          TextField(controller: member, enabled: !busy, decoration: const InputDecoration(labelText:'ID da outra Conta Miau',border:OutlineInputBorder())),
          const SizedBox(height: 8),
          FilledButton.tonal(onPressed:busy?null:share,child:const Text('Compartilhar veículo ativo')),
          for (final row in shared) Card(child: Padding(padding: const EdgeInsets.all(12),child: Column(
            crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(validateShared(row['payload'],row['vehicle_id'] as String).active!.name,style:Theme.of(context).textTheme.titleMedium),
              Text('Versão ${row['revision']}'),
              if (automation.shareStatus[row['id']] != null) Text(automation.shareStatus[row['id']]!),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Sincronização automática'), value: automation.automaticShares.contains(row['id']), onChanged: busy?null:(v)=>toggleSharing(row['id'] as String,v)),
              Wrap(spacing:8,runSpacing:8,children:[
                OutlinedButton(onPressed:busy?null:()=>pull(row),child:const Text('Receber')),
                FilledButton.tonal(onPressed:busy?null:()=>push(row),child:const Text('Publicar')),
                OutlinedButton(onPressed:busy?null:()=>resolve(row['id'] as String),child:const Text('Resolver conflito')),
                if (row['owner_id']==cloud.userId) TextButton(onPressed:busy?null:()=>run(()async{
                  final yes=await confirm('Revogar compartilhamento?','A outra conta perde o acesso à nuvem. Cópias já recebidas não são apagadas.','Revogar');
                  if (!mounted || !yes) return;
                  await cloud.revoke(row['id'] as String); await automation.setSharing(row['id'] as String,false); await refresh();
                }),child:const Text('Revogar')),
              ]),
            ]))),
        ],
        if (automation.status!=null) Padding(padding:const EdgeInsets.only(top:12),child:Text(automation.status!)),
        if (busy) const Padding(padding:EdgeInsets.only(top:16),child:LinearProgressIndicator()),
        if (message!=null) Padding(padding:const EdgeInsets.only(top:12),child:Text(message!)),
      ],
    ])),
  ));
}
