import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'care.dart';
import 'garage.dart';
import 'reminders.dart';

String _date(String value) {
  final d = parseCivilDay(value);
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _status(CareStatus s) => switch (s) {
  CareStatus.due => 'Precisa de atenção',
  CareStatus.upcoming => 'Próximo do vencimento',
  CareStatus.mileageUnknown => 'Quilometragem não informada',
  CareStatus.scheduled => 'Programado',
  CareStatus.archived => 'Arquivado',
};

List<CareTask> activeCare(GarageSnapshot snapshot, Vehicle vehicle, DateTime now) {
  final tasks = snapshot.careTasks.where((t) => !t.archived && t.vehicleId == vehicle.id).toList();
  tasks.sort((a, b) {
    final rank = a.status(now, vehicle.odometer).index.compareTo(b.status(now, vehicle.odometer).index);
    if (rank != 0) return rank;
    final date = (a.dueDay ?? '9999').compareTo(b.dueDay ?? '9999');
    if (date != 0) return date;
    return a.title.compareTo(b.title);
  });
  return tasks;
}

class CareSummary extends StatelessWidget {
  const CareSummary({super.key, required this.snapshot, required this.vehicle, required this.onOpen});
  final GarageSnapshot snapshot;
  final Vehicle vehicle;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final tasks = activeCare(snapshot, vehicle, now);
    final due = tasks.where((t) => t.status(now, vehicle.odometer) == CareStatus.due).length;
    final soon = tasks.where((t) => t.status(now, vehicle.odometer) == CareStatus.upcoming).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Cuidados do veículo', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      if (tasks.isEmpty)
        const Text('Cadastre verificações e revisões para acompanhar os vencimentos.')
      else ...[
        Text('$due em atenção · $soon próximos do vencimento'),
        for(final task in tasks.take(3)) ListTile(contentPadding:EdgeInsets.zero,dense:true,
          leading:Icon(task.category=='review'?Icons.build_outlined:Icons.check_circle_outline),
          title:Text(task.title),subtitle:Text([_status(task.status(now,vehicle.odometer)),if(task.dueDay!=null)_date(task.dueDay!),if(task.dueKm!=null)'${task.dueKm} km'].join(' · '))),
        if (tasks.any((t) => t.dueKm != null && vehicle.odometer == null))
          const Text('Informe a quilometragem para calcular os lembretes por km.'),
      ],
      const SizedBox(height: 8),
      FilledButton.tonal(onPressed: onOpen, child: Text(tasks.isEmpty ? 'Adicionar cuidados' : 'Ver cuidados')),
    ]);
  }
}

class CarePanel extends StatefulWidget {
  const CarePanel({super.key, required this.garage, required this.vehicle});
  final GarageController garage;
  final Vehicle vehicle;
  @override
  State<CarePanel> createState() => _CarePanelState();
}

class _CarePanelState extends State<CarePanel> {
  bool opening = false;
  String? error;
  GarageController get g => widget.garage;
  Vehicle get vehicle => widget.vehicle;

  Future<void> open(Widget page) async {
    if (opening || g.busy) return;
    opening = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    } finally {
      opening = false;
    }
  }

  Future<void> archive(CareTask task) async {
    if (opening || g.busy) return;
    opening = true;
    setState(() => error = null);
    try {
      final answer = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Arquivar lembrete?'),
        content: Text('${task.title} deixará de aparecer nos cuidados ativos. O histórico será mantido.'),
        scrollable: true,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Arquivar')),
        ],
      ));
      if (!mounted || answer != true) return;
      await g.archiveCare(task.id, task.revision);
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível arquivar. Os dados foram preservados.');
    } finally {
      opening = false;
    }
  }

  Future<void> snooze(CareTask task) async {
    if (opening || g.busy) return;
    opening = true;
    try {
      final days = await showDialog<int>(context: context, builder: (ctx) => SimpleDialog(
        title: const Text('Adiar aviso (sem registrar realização)'),
        children: [for (final n in [1, 3, 7]) SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, n), child: Text(n == 1 ? 'Até amanhã' : 'Por $n dias')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        ],
      ));
      if (!mounted || days == null) return;
      await g.snoozeCare(task.id, task.revision, days);
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível adiar. Os dados foram preservados.');
    } finally { opening = false; }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final snapshot = g.snapshot!;
    final tasks = activeCare(snapshot, vehicle, now);
    return ListView.builder(
      key: PageStorageKey('cuidados-${vehicle.id}'),
      padding: const EdgeInsets.all(16),
      itemCount: tasks.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(vehicle.name, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(onPressed: g.busy ? null : () => open(CareForm(garage: g, vehicle: vehicle)),
                icon: const Icon(Icons.add), label: const Text('Novo cuidado')),
              OutlinedButton.icon(onPressed: g.busy ? null : () => open(BasicCarePage(garage: g, vehicleId: vehicle.id)),
                icon: const Icon(Icons.playlist_add_check), label: const Text('Cuidados sugeridos')),
              OutlinedButton.icon(onPressed: g.busy ? null : () => open(CareHistory(garage: g, vehicle: vehicle)),
                icon: const Icon(Icons.history), label: const Text('Histórico')),
            ]),
            if (tasks.isNotEmpty && ReminderBridge.supported) const ReminderSettings(),
            const SizedBox(height: 12),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (tasks.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('Nenhum cuidado ativo. Adicione, por exemplo, a verificação do líquido de arrefecimento.')),
            const SizedBox(height: 8),
          ]);
        }
        final task = tasks[index - 1];
        final status = task.status(now, vehicle.odometer);
        return Card(key: ValueKey(task.id), child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(task.title, style: Theme.of(context).textTheme.titleMedium)),
              PopupMenuButton<String>(
                tooltip: 'Opções de ${task.title}',
                enabled: !g.busy,
                onSelected: (action) {
                  if (action == 'edit') {
                    open(CareForm(garage: g, vehicle: vehicle, task: task));
                  } else if (action == 'snooze') {
                    snooze(task);
                  } else {
                    archive(task);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Editar lembrete')),
                  PopupMenuItem(value: 'snooze', child: Text('Adiar aviso')),
                  PopupMenuItem(value: 'archive', child: Text('Arquivar lembrete')),
                ],
              ),
            ]),
            Text(_status(status), style: TextStyle(
              color: status == CareStatus.due ? Theme.of(context).colorScheme.error : null,
              fontWeight: status == CareStatus.due ? FontWeight.bold : FontWeight.normal,
            )),
            if (starterForTask(task)!=null) TextButton.icon(onPressed:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:Text(task.title),content:Text(starterForTask(task)!.detail),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Fechar'))])),icon:const Icon(Icons.help_outline),label:const Text('Como verificar')),
            if (task.isSnoozed(now)) Text('Aviso adiado até ${_date(task.snoozedUntilDay!)}'),
            if (task.dueDay != null) Text('Vencimento: ${_date(task.dueDay!)}'),
            if (task.dueKm != null) Text('Vencimento: ${task.dueKm} km'),
            if (task.dueKm != null && vehicle.odometer == null)
              const Text('Atualize o km no Início para avaliar esse limite.'),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: g.busy ? null : () => open(CareCompletion(garage: g, vehicle: vehicle, task: task)),
              child: const Text('Registrar realizado'),
            ),
          ]),
        ));
      },
    );
  }
}

class CareForm extends StatefulWidget {
  const CareForm({super.key, required this.garage, required this.vehicle, this.task, this.initialTitle});
  final String? initialTitle;
  final GarageController garage;
  final Vehicle vehicle;
  final CareTask? task;
  @override
  State<CareForm> createState() => _CareFormState();
}

class _CareFormState extends State<CareForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController title, days, km, firstKm;
  late final String id;
  late String firstDay, category;
  late int leadDays, reminderMinute;
  bool saving = false;
  String? error;

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    id = t?.id ?? const Uuid().v4();
    title = TextEditingController(text: t?.title ?? widget.initialTitle);
    days = TextEditingController(text: t?.intervalDays?.toString());
    km = TextEditingController(text: t?.intervalKm?.toString());
    firstKm = TextEditingController(text: t?.dueKm?.toString());
    firstDay = t?.dueDay ?? civilDay(DateTime.now());
    category = t?.category ?? (widget.initialTitle == null ? 'check' : 'review');
    leadDays = t?.leadDays ?? 3;
    reminderMinute = t?.reminderMinute ?? 480;
  }

  @override
  void dispose() {
    for (final c in [title, days, km, firstKm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> pickDate() async {
    final d = parseCivilDay(firstDay);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(d.year, d.month, d.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
    );
    if (!mounted || picked == null) return;
    setState(() => firstDay = civilDay(picked));
  }

  void preset(String label, int? interval) {
    setState(() {
      title.text = label;
      category = interval == null ? 'review' : 'check';
      km.clear(); firstKm.clear();
      days.text = interval?.toString() ?? '';
      firstDay = civilDay(DateTime.now());
    });
  }

  Widget numeric(TextEditingController controller, String label, int maximum, {bool allowZero = false}) =>
      Padding(padding: const EdgeInsets.only(bottom: 12), child: TextFormField(
        controller: controller,
        enabled: !saving,
        maxLength: 8,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), counterText: ''),
        validator: (value) {
          if (value == null || value.isEmpty) return null;
          final n = int.tryParse(value);
          if (n == null || n < (allowZero ? 0 : 1) || n > maximum) return 'Valor inválido';
          return null;
        },
      ));

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    final d = int.tryParse(days.text);
    final k = int.tryParse(km.text);
    final due = int.tryParse(firstKm.text);
    if ((d == null && k == null) || ((k == null) != (due == null))) {
      setState(() => error = 'Informe pelo menos um intervalo. Para lembretes por km, preencha também o km de vencimento.');
      return;
    }
    setState(() { saving = true; error = null; });
    try {
      await widget.garage.saveCare(CareTask(
        id: id, vehicleId: widget.vehicle.id, title: title.text.trim(),
        intervalDays: d, dueDay: d == null ? null : firstDay,
        intervalKm: k, dueKm: due, revision: (widget.task?.revision ?? -1) + 1,
        category: category, leadDays: leadDays, reminderMinute: reminderMinute,
      ), expectedRevision: widget.task?.revision);
      if (!mounted) return;
      setState(() => saving = false);
      Navigator.of(context).pop();

    } catch (_) {
      if (mounted) setState(() { saving = false; error = 'Não foi possível salvar. Seus campos foram mantidos.'; });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !saving, child: Scaffold(
    appBar: AppBar(title: Text(widget.task == null ? 'Novo cuidado' : 'Editar lembrete')),
    body: SafeArea(child: Form(key: form, child: ListView(padding: const EdgeInsets.all(16), children: [
      Text(widget.vehicle.name, style: Theme.of(context).textTheme.titleMedium),
      if (widget.initialTitle != null && widget.task == null) const Padding(padding: EdgeInsets.only(top: 12), child: Text('Confirme o intervalo e o vencimento no manual da versão exata do veículo. Nenhum intervalo foi definido automaticamente.')),
      if (widget.task == null) ...[
        const SizedBox(height: 12),
        const Text('Sugestões de verificações. Ajuste os intervalos ao manual e às condições de uso.'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ActionChip(label: const Text('Arrefecimento'), onPressed: saving ? null : () => preset('Verificar líquido de arrefecimento', 7)),
          ActionChip(label: const Text('Óleo'), onPressed: saving ? null : () => preset('Verificar nível de óleo', 7)),
          ActionChip(label: const Text('Pneus'), onPressed: saving ? null : () => preset('Verificar calibragem dos pneus', 14)),
          ActionChip(label: const Text('Limpador'), onPressed: saving ? null : () => preset('Verificar líquido do limpador', 14)),
          ActionChip(label: const Text('Revisão'), onPressed: saving ? null : () => preset('Revisão geral', null)),
        ]),
      ],
      const SizedBox(height: 16),
      TextFormField(controller: title, enabled: !saving, maxLength: 100,
        decoration: const InputDecoration(labelText: 'Nome do cuidado', border: OutlineInputBorder()),
        validator: (s) => (s ?? '').trim().isEmpty ? 'Informe um nome' : null),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(initialValue: category, isExpanded: true,
        decoration: const InputDecoration(labelText: 'Categoria', border: OutlineInputBorder()),
        items: const [DropdownMenuItem(value: 'check', child: Text('Verificação')), DropdownMenuItem(value: 'review', child: Text('Revisão'))],
        onChanged: saving ? null : (v) { if (v != null) setState(() => category = v); }),
      const SizedBox(height: 16),
      Text('Por tempo', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      numeric(days, 'Repetir a cada quantos dias (opcional)', 36500),
      OutlinedButton(onPressed: saving ? null : pickDate,
        child: Text('Vencimento por data: ${_date(firstDay)}')),
      const Text('A data será usada apenas se o intervalo em dias for preenchido.'),
      const SizedBox(height: 16),
      Text('Por quilometragem', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (widget.vehicle.odometer != null) Text('Último km registrado: ${widget.vehicle.odometer}'),
      numeric(km, 'Repetir a cada quantos km (opcional)', 9999999),
      numeric(firstKm, 'Km do próximo vencimento (opcional)', 19999998, allowZero: true),
      const Text('Quando ambos estiverem ativos, o primeiro limite atingido gera a pendência. O aplicativo não mede a quilometragem automaticamente.'),
      const SizedBox(height: 12),
      const SizedBox(height: 16),
      Text('Avisos', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      DropdownButtonFormField<int>(initialValue: leadDays, isExpanded: true,
        decoration: const InputDecoration(labelText: 'Antecedência em dias', border: OutlineInputBorder()),
        items: [for (final d in ({0, 1, 3, 7, 14, 30, leadDays}.toList()..sort())) DropdownMenuItem(value: d, child: Text(d == 0 ? 'No vencimento' : '$d dias'))],
        onChanged: saving ? null : (v) { if (v != null) setState(() => leadDays = v); }),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: saving ? null : () async {
        final chosen = await showTimePicker(context: context,
          initialTime: TimeOfDay(hour: reminderMinute ~/ 60, minute: reminderMinute % 60));
        if (mounted && chosen != null) setState(() => reminderMinute = chosen.hour * 60 + chosen.minute);
      }, child: Text('Horário: ${(reminderMinute ~/ 60).toString().padLeft(2, '0')}:${(reminderMinute % 60).toString().padLeft(2, '0')}')),
      const Text('Avisos por km usam a última leitura registrada. O Android pode atrasar a entrega.'),
      if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      const SizedBox(height: 8),
      FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Salvando…' : 'Salvar lembrete')),
    ]))),
  ));
}

class CareCompletion extends StatefulWidget {
  const CareCompletion({super.key, required this.garage, required this.vehicle, required this.task});
  final GarageController garage;
  final Vehicle vehicle;
  final CareTask task;
  @override
  State<CareCompletion> createState() => _CareCompletionState();
}

class _CareCompletionState extends State<CareCompletion> {
  final note = TextEditingController();
  bool saving = false;
  String? error;

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    if (widget.task.intervalKm != null && widget.vehicle.odometer == null) {
      setState(() => error = 'Volte ao Início e atualize a quilometragem antes de registrar.');
      return;
    }
    setState(() { saving = true; error = null; });
    try {
      await widget.garage.completeCare(widget.task.id, widget.task.revision, note: note.text);
      if (!mounted) return;
      setState(() => saving = false);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() { saving = false; error = 'Não foi possível registrar. Sua anotação foi mantida.'; });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !saving, child: Scaffold(
    appBar: AppBar(title: const Text('Registrar cuidado')),
    body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      Text(widget.task.title, style: Theme.of(context).textTheme.headlineSmall),
      Text(widget.vehicle.name),
      const SizedBox(height: 16),
      const Text('Registre somente depois de realizar a verificação ou serviço. Isso não atesta que o veículo está seguro.'),
      if(starterForTask(widget.task)!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(starterForTask(widget.task)!.detail)),
      if (widget.task.title.toLowerCase().contains('arrefecimento'))
        const Padding(padding: EdgeInsets.only(top: 8),
          child: Text('Verifique com o motor frio. Nunca abra o reservatório quente.')),
      const SizedBox(height: 12),
      if (widget.vehicle.odometer != null) Text('Último km informado: ${widget.vehicle.odometer}'),
      if (widget.task.intervalKm != null && widget.vehicle.odometer == null)
        const Text('Atualize o km no Início antes de registrar este cuidado.'),
      if (widget.task.intervalKm != null && widget.vehicle.odometer != null)
        const Text('Se o km estiver desatualizado, volte ao Início para corrigi-lo antes de registrar.'),
      const SizedBox(height: 12),
      TextField(controller: note, enabled: !saving, maxLength: 500, maxLines: 4,
        decoration: const InputDecoration(labelText: 'Observação (opcional)', border: OutlineInputBorder())),
      const Text('O próximo vencimento será calculado a partir do registro de hoje e, se aplicável, do último km informado.'),
      const SizedBox(height: 12),
      if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      const SizedBox(height: 8),
      FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Registrando…' : 'Confirmar registro')),
    ])),
  ));
}

class CareHistory extends StatelessWidget {
  const CareHistory({super.key, required this.garage, required this.vehicle});
  final GarageController garage;
  final Vehicle vehicle;

  @override
  Widget build(BuildContext context) {
    final records = garage.snapshot!.careHistory.where((r) => r.vehicleId == vehicle.id).toList()
      ..sort((a, b) => b.completedAt.compareTo(a.completedAt));
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico de cuidados')),
      body: SafeArea(child: records.isEmpty
        ? const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('Nenhum cuidado registrado.')))
        : ListView.builder(padding: const EdgeInsets.all(16), itemCount: records.length, itemBuilder: (context, index) {
          final r = records[index];
          return ListTile(key: ValueKey(r.id), title: Text(r.title), subtitle: Text([
            _date(r.day), if (r.odometer != null) '${r.odometer} km', if (r.note.isNotEmpty) r.note,
          ].join('\n')));
        })),
    );
  }
}

class BasicCarePage extends StatefulWidget {
  const BasicCarePage({super.key,required this.garage,required this.vehicleId});
  final GarageController garage;
  final String vehicleId;
  @override State<BasicCarePage> createState()=>_BasicCarePageState();
}
class _BasicCarePageState extends State<BasicCarePage> {
  final excluded=<String>{};
  bool saving=false;
  String? message;
  Future<void> add(List<StarterCare> choices) async {
    if(saving || widget.garage.busy)return;
    final selected=choices.where((s)=>!excluded.contains(s.key)).map((s)=>s.key).toSet();
    if(selected.isEmpty)return;
    setState((){saving=true;message=null;});
    try {
      await widget.garage.addBasicCare(widget.vehicleId,selected);
      if(mounted)setState(()=>message='Cuidados adicionados. Confira os intervalos e os itens aplicáveis ao seu veículo.');
    }catch(_){if(mounted)setState(()=>message='Não foi possível adicionar. Os cuidados anteriores foram preservados.');}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:widget.garage,builder:(context,_){
    final s=widget.garage.snapshot;
    final vehicles=s?.vehicles.where((v)=>v.id==widget.vehicleId);
    if(s==null || vehicles==null || vehicles.isEmpty || widget.garage.loadFailed)return Scaffold(appBar:AppBar(title:const Text('Cuidados sugeridos')),body:const Center(child:Text('Veículo indisponível.')));
    final v=vehicles.first,choices=missingStarterCare(v.id,v.kind,s.careTasks);
    final disabled=saving||widget.garage.busy;
    return PopScope(canPop:!saving,child:Scaffold(appBar:AppBar(title:const Text('Cuidados sugeridos')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      Text(v.name,style:Theme.of(context).textTheme.titleLarge),
      const SizedBox(height:8),
      const Text('Rotinas gerais de inspeção, com primeira data em 7 ou 14 dias. Desmarque o que não se aplica; ajuste os prazos depois. Nenhum item é marcado como realizado.'),
      if(choices.isEmpty)const Padding(padding:EdgeInsets.symmetric(vertical:16),child:Text('Os cuidados básicos já estão cadastrados ou foram arquivados.')),
      for(final item in choices)CheckboxListTile(contentPadding:EdgeInsets.zero,value:!excluded.contains(item.key),
        onChanged:disabled?null:(checked)=>setState((){if(checked==true){excluded.remove(item.key);}else{excluded.add(item.key);}}),
        title:Text(item.title),subtitle:Text('A cada ${item.days} dias · ${item.detail}'),controlAffinity:ListTileControlAffinity.leading),
      if(choices.isNotEmpty)FilledButton(onPressed:disabled||choices.every((s)=>excluded.contains(s.key))?null:()=>add(choices),child:const Text('Adicionar cuidados selecionados')),
      if(message!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(message!)),
      const Divider(),
      Text('Serviços que precisam do manual',style:Theme.of(context).textTheme.titleLarge),
      const Text('Selecione um assunto para criar o lembrete depois de confirmar o intervalo no manual ou na oficina. Não há prazo de troca universal.'),
      for(final title in ['Troca de óleo e filtro (se equipado)','Revisão de freios','Filtros de ar e combustível (se equipados)','Correia dentada ou corrente (se equipada)','Velas (se equipadas)','Fluido de freio','Líquido de arrefecimento (se equipado)','Óleo ou fluido da transmissão (se equipado)','Bateria e sistema elétrico','Revisão geral'])
        ListTile(contentPadding:EdgeInsets.zero,title:Text(title),trailing:const Icon(Icons.chevron_right),onTap:disabled?null:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>CareForm(garage:widget.garage,vehicle:v,initialTitle:title)))),
    ]))));
  });
}
