import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miau_sdk/miau_sdk.dart';
import 'package:uuid/uuid.dart';
import 'garage.dart';
import 'theme_settings.dart';
import 'backup_ui.dart';
import 'cloud_automation.dart';
import 'care_ui.dart';
import 'expenses_ui.dart';
import 'expenses.dart';
import 'records_ui.dart';
import 'manual_ui.dart';
import 'agenda_report_ui.dart';
import 'care.dart';
import 'reminders.dart';
import 'app_update.dart';
import 'dart:async';

final _routeObserver = RouteObserver<ModalRoute<dynamic>>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MiauCarro(storage: SqliteGarageStorage()));
}

class MiauCarro extends StatefulWidget {
  const MiauCarro({super.key, required this.storage, this.themeStore});
  final ThemeStore? themeStore;
  final GarageStorage storage;
  @override
  State<MiauCarro> createState() => _MiauCarroState();
}
class _MiauCarroState extends State<MiauCarro> {
  late final GarageController garage;
  late final CarroTheme appearance;
  late final CloudAutomation automation;
  @override
  void initState() { super.initState(); garage = GarageController(widget.storage); garage.load();
    appearance = CarroTheme(widget.themeStore ?? NativeThemeStore()); appearance.load();
    automation = CloudAutomation(garage);
    if (widget.storage is SqliteGarageStorage) automation.start();
  }
  @override
  void dispose() { automation.dispose(); appearance.dispose(); garage.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: appearance, builder: (context, _) => MaterialApp(
    title: 'Miau Carro', debugShowCheckedModeBanner: false,
    locale: const Locale('pt', 'BR'), supportedLocales: const [Locale('pt', 'BR')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: miauTheme(Brightness.light), darkTheme: miauTheme(Brightness.dark), themeMode: appearance.mode,
    navigatorObservers: [_routeObserver],
    home: UpdateNotice(child: GarageScreen(garage: garage, appearance: appearance, automation: automation)),
  ));
}

class GarageScreen extends StatefulWidget {
  const GarageScreen({super.key, required this.garage, required this.appearance, required this.automation});
  final CloudAutomation automation;
  final CarroTheme appearance;
  final GarageController garage;
  @override
  State<GarageScreen> createState() => _GarageScreenState();
}
class _GarageScreenState extends State<GarageScreen> with WidgetsBindingObserver, RouteAware {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    g.addListener(onGarageChanged);
    unawaited(restoreTab());
    if (ReminderBridge.supported) {
      ReminderBridge.channel.setMethodCallHandler((call) async {
        if (call.method == 'destinationReady' && mounted) {
          _reminderSignal=true;
          await handleReminder();
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(handleReminder()); });
  }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) _routeObserver.subscribe(this, route);
  }
  @override
  void didPopNext() { WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(handleReminder()); }); }
  GarageSnapshot? _lastSnapshot;
  void onGarageChanged() {
    if (!g.busy && (_pendingReminder != null || _reminderSignal)) unawaited(handleReminder());
    if (!g.busy && !g.loadFailed && g.snapshot != null && !identical(_lastSnapshot, g.snapshot)) {
      _lastSnapshot = g.snapshot;
      refreshReminders(force:true);
      unawaited(handleReminder());
    }
  }
  bool _routingReminder = false;
  Map<String,dynamic>? _pendingReminder;
  bool _reminderSignal=false;
  Future<void> handleReminder() async {
    if (_routingReminder || opening || g.busy || g.snapshot == null || !mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _routingReminder = true;
    _reminderSignal=false;
    try {
      final incoming = await ReminderBridge.takeDestination();
      if (!mounted) return;
      if (incoming != null) _pendingReminder = incoming;
      final dest = _pendingReminder;
      if (dest == null || opening || g.busy || g.snapshot == null || ModalRoute.of(context)?.isCurrent != true) return;
      _pendingReminder = null;
      final vehicleId = dest['vehicleId'];
      final taskId = dest['taskId'];
      if (taskId is String && taskId.startsWith('doc:')) {
        final docs = g.snapshot!.records.where((r) => r.id == taskId.substring(4) && r.kind == 'document' && !r.isManual && !r.renewed && r.revision == dest['revision'] && (r.vehicleId ?? '') == vehicleId);
        if (docs.isEmpty) return;
        final doc = docs.first;
        Vehicle? owner;
        for (final v in g.snapshot!.vehicles) {
          if (v.id == doc.vehicleId) { owner = v; break; }
        }
        if (doc.vehicleId != null && owner == null) return;
        opening = true;
        try {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
            RecordForm(garage: g, kind: 'document', item: doc,
              vehicle: owner, personal: doc.vehicleId == null)));
        } finally { opening = false; }
        return;
      }
      if (!g.snapshot!.vehicles.any((v) => v.id == vehicleId)) return;
      if (dest['taskId'] != 'odometer' && !g.snapshot!.careTasks.any((t) => t.vehicleId == vehicleId && t.id == dest['taskId'] && t.revision == dest['revision'] && !t.archived && !t.isSnoozed(DateTime.now()))) return;
      if (g.snapshot!.activeId != vehicleId) await g.select(vehicleId as String);
      if (!mounted) return;
      if (opening || g.busy || ModalRoute.of(context)?.isCurrent != true) {
        _pendingReminder ??= dest;
        return;
      }
      final v = g.snapshot?.active;
      if (v == null || v.id != vehicleId) return;
      if (dest['taskId'] == 'odometer') {
        selectTab(0);
        await mileage(v);
        return;
      }
      selectTab(2);
      final match = g.snapshot!.careTasks.where((t) => t.vehicleId == v.id &&
        t.id == dest['taskId'] && t.revision == dest['revision'] && !t.archived && !t.isSnoozed(DateTime.now()));
      if (match.isNotEmpty && ModalRoute.of(context)?.isCurrent == true) {
        opening = true;
        try { await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => CareCompletion(garage: g, vehicle: v, task: match.first))); }
        finally { opening = false; }
      }
    } catch (_) { /* stale notification is not an action on the garage */ }
    finally {
      _routingReminder = false;
      if ((_pendingReminder != null || _reminderSignal) && mounted && !g.busy && !opening && ModalRoute.of(context)?.isCurrent == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(handleReminder()); });
      }
    }
  }
  @override
  void dispose() { _routeObserver.unsubscribe(this); if (ReminderBridge.supported) ReminderBridge.channel.setMethodCallHandler(null); g.removeListener(onGarageChanged); WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final today=civilDay(DateTime.now());
      if(today!=_visibleDay){setState(()=>_visibleDay=today);refreshReminders(force:true);}else{refreshReminders();}
      unawaited(handleReminder());
    }
  }
  int tab = 0;
  bool _tabChosen=false;
  String _visibleDay=civilDay(DateTime.now());
  DateTime? _lastReminderRefresh;
  static const _preferences=MethodChannel('br.com.miau.carro/preferences');
  Future<void> restoreTab() async {
    if (g.storage is! SqliteGarageStorage) return;
    try {
      final saved=await _preferences.invokeMethod<int>('readTab');
      if(mounted && !_tabChosen && saved!=null && saved>=0 && saved<=4 && tab!=saved) setState(()=>tab=saved);
    }catch(_){/* local navigation preference is optional */}
  }
  void selectTab(int value) {
    if(value<0 || value>4)return;
    _tabChosen=true;
    if(tab!=value)setState(()=>tab=value);
    if(g.storage is SqliteGarageStorage)unawaited(_preferences.invokeMethod<void>('writeTab',value).catchError((Object _){}));
  }
  void refreshReminders({bool force=false}) {
    final now=DateTime.now(),last=_lastReminderRefresh;
    if(!force && last!=null && !now.difference(last).isNegative && now.difference(last)<const Duration(minutes:2))return;
    _lastReminderRefresh=now;
    unawaited(ReminderBridge.refresh());
  }
  bool opening = false;
  String? error;
  GarageController get g => widget.garage;
  Future<void> perform(Future<void> Function() action) async {
    if (g.busy) return;
    setState(() => error = null);
    try { await action(); } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível salvar. Os dados anteriores foram preservados. Tente novamente.');
    }
  }
  Future<void> openTool(Widget page) async {
    if (opening || g.busy || !mounted) return;
    opening=true;
    try { await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)); }
    finally { opening=false; }
  }
  Future<void> openManual(Vehicle vehicle) async {
    if (opening || g.busy || !mounted) return;
    opening = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ManualPage(garage: g, vehicleId: vehicle.id)));
    } finally { opening = false; }
  }
  Future<void> openRecords(String? vehicleId) async {
    if (opening || g.busy || !mounted) return;
    opening = true;
    try { await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecordsPage(garage: g, vehicleId: vehicleId))); }
    finally { opening = false; }
  }
  Future<void> edit([Vehicle? vehicle]) async {
    if (opening || g.busy) return;
    opening = true;
    try { await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => VehicleForm(garage: g, vehicle: vehicle))); }
    finally { opening = false; }
  }
  Future<void> remove(Vehicle v) async {
    if (opening || g.busy) return;
    opening = true;
    try {
      final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Excluir veículo?'), scrollable: true,
        content: Text('${v.name} será removido da garagem deste aparelho, incluindo lembretes, histórico de cuidados, abastecimentos, despesas e documentos vinculados. A CNH pessoal será mantida.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Excluir veículo'))]));
      if (!mounted || yes != true) return;
      await perform(() => g.remove(v.id));
    } finally { opening = false; }
  }
  Future<void> mileage(Vehicle v) async {
    if (opening || g.busy) return;
    opening = true;
    try { await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MileageForm(garage: g, vehicle: v))); }
    finally { opening = false; }
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: g, builder: (context, _) {
    final s = g.snapshot;
    if (g.loadFailed) {
      return Scaffold(appBar: AppBar(title: const Text('Miau Carro')), body: Center(child: Padding(
        padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Não foi possível ler sua garagem. Os dados originais não foram apagados.', textAlign: TextAlign.center),
        const SizedBox(height: 16), FilledButton(onPressed: g.busy ? null : g.load, child: const Text('Tentar novamente'))]))));
    }
    if (s == null) return const Scaffold(body: Center(child: CircularProgressIndicator(semanticsLabel: 'Carregando garagem')));
    if (!s.welcomed) {
      return Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(24), children: [
        const SizedBox(height: 32), Icon(Icons.directions_car_outlined, size: 80, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 24), Text('Miau Carro', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 12), const Text('Cuide dos seus veículos em um só lugar. Nesta primeira versão, sua garagem funciona sem conta e sem internet.'),
        const SizedBox(height: 24), FilledButton(onPressed: g.busy ? null : () => edit(), child: const Text('Cadastrar veículo')),
        const SizedBox(height: 8), TextButton(onPressed: g.busy ? null : () => perform(g.welcome), child: const Text('Explorar sem cadastrar')),
        if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ])));
    }
    final active = s.active;
    return Scaffold(appBar: AppBar(title: Text(tab == 0 ? 'Miau Carro' : tab == 1 ? 'Garagem' : tab == 2 ? 'Cuidados' : tab == 3 ? 'Gastos' : 'Ajustes')),
      body: SafeArea(top: false, child: Column(children: [
        if (g.busy) const LinearProgressIndicator(semanticsLabel: 'Salvando garagem'),
        if (error != null) Padding(padding: const EdgeInsets.all(12), child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        Expanded(child: tab == 0 ? ListView(key: const PageStorageKey('inicio'), padding: const EdgeInsets.all(16), children: [
          if (active == null) ...[const Icon(Icons.directions_car_outlined, size: 64), const SizedBox(height: 16),
            Text('Sua garagem está vazia', style: Theme.of(context).textTheme.headlineSmall),
            const Text('Cadastre um veículo para começar.'), const SizedBox(height: 16),
            FilledButton(onPressed: g.busy ? null : () => edit(), child: const Text('Cadastrar veículo')), const SizedBox(height: 8), OutlinedButton(onPressed: () => openRecords(null), child: const Text('Documentos pessoais')),
            OutlinedButton.icon(onPressed: () => openTool(AgendaPage(garage:g)), icon:const Icon(Icons.calendar_month_outlined), label:const Text('Calendário'))]
          else ...[Text('Veículo ativo', style: Theme.of(context).textTheme.labelLarge), const SizedBox(height: 8),
            Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(active.kind == 'car' ? Icons.directions_car_outlined : Icons.two_wheeler_outlined, size: 44),
              const SizedBox(height: 8), Text(active.name, style: Theme.of(context).textTheme.headlineSmall),
              Text([active.make, active.model, if (active.year != null) '${active.year}', if (active.transmission.isNotEmpty) active.transmission].join(' · ')),
              const SizedBox(height: 16), Text(active.odometer == null ? 'Quilometragem não informada' : '${formatKm(active.odometer!)} km', style: Theme.of(context).textTheme.titleLarge),
              if (active.odometerAt != null) Text('Atualizada em ${formatDate(active.odometerAt!.toLocal())}'),
              const SizedBox(height: 12), FilledButton.tonal(onPressed: g.busy ? null : () => mileage(active), child: const Text('Atualizar km')),
            ]))), const SizedBox(height: 12), OutlinedButton(onPressed: () => selectTab(1), child: const Text('Ver garagem')), const SizedBox(height: 20),
            CareSummary(snapshot: s, vehicle: active, onOpen: () => selectTab(2)),
            OutlinedButton.icon(onPressed: () => openTool(AgendaPage(garage:g,vehicleId:active.id)), icon:const Icon(Icons.calendar_month_outlined), label:const Text('Calendário de vencimentos')),
            const SizedBox(height: 16),
            Text('Gastos deste mês', style: Theme.of(context).textTheme.titleLarge),
            Text(money(ExpenseSummary(s.expenses, active.id, civilDay(DateTime.now()).substring(0, 7)).totalCents)),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: () => selectTab(3), child: const Text('Ver gastos')),
            OutlinedButton.icon(onPressed: () => openTool(ReportsPage(garage:g,vehicleId:active.id)), icon:const Icon(Icons.receipt_long_outlined), label:const Text('Relatórios PDF e CSV')),
            const SizedBox(height: 16),
            Text('Documentos e diário', style: Theme.of(context).textTheme.titleLarge),
            Text('${s.records.where((r) => (r.vehicleId == active.id || r.vehicleId == null) && r.needsAttention(DateTime.now())).length} documento(s) exigem atenção'),
            OutlinedButton(onPressed: () => openRecords(active.id), child: const Text('Documentos e registros')),
            const SizedBox(height: 16),
            Text('Manual e manutenção avançada', style: Theme.of(context).textTheme.titleLarge),
            const Text('Consulte o PDF, anote especificações, organize revisões e veja os custos.'),
            OutlinedButton.icon(onPressed: g.busy ? null : () => openManual(active), icon: const Icon(Icons.menu_book_outlined), label: const Text('Manual e ferramentas'))],
        ]) : tab == 1 ? ListView.builder(key: const PageStorageKey('garagem'), padding: const EdgeInsets.all(16), itemCount: s.vehicles.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) return Padding(padding: const EdgeInsets.only(bottom: 16), child: FilledButton.icon(onPressed: g.busy ? null : () => edit(), icon: const Icon(Icons.add), label: const Text('Adicionar veículo')));
            final v = s.vehicles[index - 1];
            return Card(key: ValueKey(v.id), child: ListTile(
              leading: Icon(v.kind == 'car' ? Icons.directions_car_outlined : Icons.two_wheeler_outlined),
              title: Text(v.name), subtitle: Text([if (s.activeId == v.id) 'Ativo', if (v.year != null) '${v.year}', v.odometer == null ? 'Sem km informado' : '${formatKm(v.odometer!)} km'].join(' · ')),
              onTap: g.busy ? null : () => edit(v), trailing: PopupMenuButton<String>(tooltip: 'Opções de ${v.name}', enabled: !g.busy,
                onSelected: (action) { if (action == 'select') { perform(() => g.select(v.id)); } else if (action == 'edit') { edit(v); } else { remove(v); } },
                itemBuilder: (_) => [if (s.activeId != v.id) const PopupMenuItem(value: 'select', child: Text('Tornar ativo')), const PopupMenuItem(value: 'edit', child: Text('Editar veículo')), const PopupMenuItem(value: 'delete', child: Text('Excluir veículo'))]),
            ));
          }) : tab == 2 ? (active == null ? ListView(padding: const EdgeInsets.all(16), children: [
            const Text('Cadastre um veículo para criar cuidados.'), const SizedBox(height: 12),
            FilledButton(onPressed: g.busy ? null : () => edit(), child: const Text('Cadastrar veículo')),
          ]) : CarePanel(key: ValueKey(active.id), garage: g, vehicle: active)) : tab == 3 ? (active == null ? ListView(padding: const EdgeInsets.all(16), children: [
            const Text('Cadastre um veículo para registrar gastos.'), const SizedBox(height: 12),
            FilledButton(onPressed: g.busy ? null : () => edit(), child: const Text('Cadastrar veículo')),
          ]) : ExpensePanel(key: ValueKey('expense-${active.id}'), garage: g, vehicle: active)) : ListView(key: const PageStorageKey('ajustes'), padding: const EdgeInsets.all(16), children: [
            ThemeSettings(controller: widget.appearance),
            const ReminderSettings(), const UpdateSettings(),
            BackupSettings(garage: g, automation: widget.automation),
            const ListTile(title: Text('Armazenamento local'), subtitle: Text('A garagem funciona sem conta. Backups e sincronização exigem autorização explícita nos ajustes.')),
            ListTile(leading:const Icon(Icons.help_outline),title:const Text('Ajuda e novidades'),onTap:()=>openTool(const HelpPage())),
            const ListTile(title: Text('Sobre'), subtitle: Text('Miau Carro · Cuidados preventivos\nDesenvolvido por: Clara Cavalcante')),
          ])),
      ])), bottomNavigationBar: NavigationBar(labelBehavior: MediaQuery.sizeOf(context).width < 400 || MediaQuery.textScalerOf(context).scale(14) > 18 ? NavigationDestinationLabelBehavior.onlyShowSelected : NavigationDestinationLabelBehavior.alwaysShow, selectedIndex: tab, onDestinationSelected: (i) => selectTab(i), destinations: const [
        NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Início'), NavigationDestination(icon: Icon(Icons.directions_car_outlined), label: 'Garagem'), NavigationDestination(icon: Icon(Icons.build_outlined), label: 'Cuidados'), NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'Gastos'), NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Ajustes')]),
    );
  });
}

String formatKm(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
String formatDate(DateTime d) => '${d.day.toString().padLeft(2,'0')}/${d.month.toString().padLeft(2,'0')}/${d.year}';

class VehicleForm extends StatefulWidget {
  const VehicleForm({super.key, required this.garage, this.vehicle});
  final GarageController garage;
  final Vehicle? vehicle;
  @override State<VehicleForm> createState() => _VehicleFormState();
}
class _VehicleFormState extends State<VehicleForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController make, model, nickname, year, transmission, km;
  late final String id;
  late String kind;
  bool addBasics = true;
  bool saving = false;
  String? error;
  @override void initState() { super.initState(); final v = widget.vehicle;
    id = v?.id ?? const Uuid().v4(); kind = v?.kind ?? 'car';
    make = TextEditingController(text: v?.make); model = TextEditingController(text: v?.model);
    nickname = TextEditingController(text: v?.nickname); year = TextEditingController(text: v?.year?.toString());
    transmission = TextEditingController(text: v?.transmission); km = TextEditingController(text: v?.odometer?.toString()); }
  @override void dispose() { for (final c in [make, model, nickname, year, transmission, km]) { c.dispose(); } super.dispose(); }
  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() { saving = true; error = null; });
    try {
      final v = widget.vehicle;
      final odometer = v != null ? v.odometer : int.tryParse(km.text);
      await widget.garage.save(Vehicle(id: id, kind: kind, make: make.text.trim(), model: model.text.trim(),
        nickname: nickname.text.trim(), year: int.tryParse(year.text), transmission: transmission.text.trim(),
        odometer: odometer, odometerAt: v?.odometerAt ?? (odometer == null ? null : DateTime.now().toUtc())), editing: v != null, expected: v, addBasicCare: v == null && addBasics);
      if (!mounted) return;
      setState(() => saving = false);
      Navigator.of(context).pop();
    } catch (_) { if (mounted) setState(() { saving = false; error = 'Não foi possível salvar. Seus campos foram mantidos. Tente novamente.'; }); }
  }
  Widget field(TextEditingController c, String label, {bool required = false, bool numeric = false, int limit = 80, String? Function(String?)? validator}) => Padding(
    padding: const EdgeInsets.only(bottom: 12), child: TextFormField(controller: c, enabled: !saving, maxLength: limit,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), counterText: ''),
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      inputFormatters: numeric ? [FilteringTextInputFormatter.digitsOnly] : null,
      validator: validator ?? (s) => required && (s ?? '').trim().isEmpty ? 'Preencha este campo' : null));
  @override Widget build(BuildContext context) => PopScope(canPop: !saving, child: Scaffold(
    appBar: AppBar(title: Text(widget.vehicle == null ? 'Cadastrar veículo' : 'Editar veículo')),
    body: SafeArea(child: Form(key: form, child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(initialValue: kind, isExpanded: true, decoration: const InputDecoration(labelText: 'Tipo de veículo', border: OutlineInputBorder()), items: const [DropdownMenuItem(value: 'car', child: Text('Carro')), DropdownMenuItem(value: 'motorcycle', child: Text('Moto'))], onChanged: saving ? null : (v) { if (v != null) setState(() => kind = v); }),
      const SizedBox(height: 12), field(make, 'Marca', required: true), field(model, 'Modelo', required: true),
      field(year, 'Ano (opcional)', numeric: true, limit: 4, validator: (s) { if (s == null || s.isEmpty) return null; final y = int.tryParse(s); return y == null || y < 1886 || y > DateTime.now().year + 1 ? 'Ano inválido' : null; }),
      field(nickname, 'Apelido (opcional)'), field(transmission, 'Câmbio (opcional)'),
      if (widget.vehicle == null) ...[
        field(km, 'Quilometragem em km (opcional)', numeric: true, limit: 7),
        CheckboxListTile(contentPadding:EdgeInsets.zero,value:addBasics,onChanged:saving?null:(v)=>setState(()=>addBasics=v??false),
          title:const Text('Adicionar cuidados básicos automaticamente'),
          subtitle:const Text('Verificações de pneus, óleo e arrefecimento (se equipado), luzes, freios e painel. Rotina ajustável, não substitui o manual.')),
      ],
      if (error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Salvando…' : 'Salvar veículo')),
    ]))))));
}

class MileageForm extends StatefulWidget {
  const MileageForm({super.key, required this.garage, required this.vehicle});
  final GarageController garage;
  final Vehicle vehicle;
  @override State<MileageForm> createState() => _MileageFormState();
}
class _MileageFormState extends State<MileageForm> {
  final form = GlobalKey<FormState>();
  final km = TextEditingController();
  bool saving = false, correction = false;
  String? error;
  @override void dispose() { km.dispose(); super.dispose(); }
  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() { saving = true; error = null; });
    try {
      await widget.garage.updateOdometer(widget.vehicle.id, int.parse(km.text), correction: correction, expected: widget.vehicle);
      if (!mounted) return;
      setState(() => saving = false); Navigator.of(context).pop();
    } catch (_) { if (mounted) setState(() { saving = false; error = 'Não foi possível salvar. Tente novamente.'; }); }
  }
  @override Widget build(BuildContext context) => PopScope(canPop: !saving, child: Scaffold(appBar: AppBar(title: const Text('Atualizar quilometragem')), body: SafeArea(child: Form(key: form, child: ListView(padding: const EdgeInsets.all(16), children: [
    Text(widget.vehicle.name, style: Theme.of(context).textTheme.titleLarge),
    if (widget.vehicle.odometer != null) Text('Anterior: ${formatKm(widget.vehicle.odometer!)} km'), const SizedBox(height: 16),
    TextFormField(controller: km, enabled: !saving, keyboardType: TextInputType.number, maxLength: 7, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: const InputDecoration(labelText: 'Quilometragem atual (km)', border: OutlineInputBorder()), validator: (s) { final n = int.tryParse(s ?? ''); if (n == null) return 'Informe a quilometragem'; if (!correction && widget.vehicle.odometer != null && n < widget.vehicle.odometer!) return 'Valor menor que o anterior. Marque correção se necessário.'; return null; }),
    CheckboxListTile(value: correction, onChanged: saving ? null : (v) => setState(() => correction = v ?? false), title: const Text('Corrigir leitura anterior')),
    if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)), const SizedBox(height: 12),
    FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Salvando…' : 'Salvar quilometragem')),
  ])))));
}
