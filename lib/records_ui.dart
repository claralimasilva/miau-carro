import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'care.dart';
import 'expenses.dart';
import 'expenses_ui.dart' show money, displayDay;
import 'garage.dart';
import 'records.dart';
import 'miau_travel_handoff.dart';

class RecordFilesBridge {
  static const _channel = MethodChannel('br.com.miau.carro/record_files');
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static Future<RecordAttachment?> pick({bool pdfOnly = false}) async {
    final data = await _channel.invokeMapMethod<String, dynamic>(pdfOnly ? 'pickPdf' : 'pick');
    return data == null ? null : RecordAttachment.fromJson(data);
  }
  static Future<RecordAttachment> downloadPdf(String url,String name) async {
    final data=await _channel.invokeMapMethod<String,dynamic>('downloadPdf',{'url':url,'name':name});
    if(data==null)throw StateError('PDF indisponível');
    return RecordAttachment.fromJson(data);
  }
  static Future<void> open(RecordAttachment file) =>
      _channel.invokeMethod<void>('open', {'id': file.id});
}

class RecordsPage extends StatefulWidget {
  const RecordsPage({super.key, required this.garage, this.vehicleId, this.initialKind = 'document'});
  final GarageController garage;
  final String? vehicleId;
  final String initialKind;
  @override State<RecordsPage> createState() => _RecordsPageState();
}

class _RecordsPageState extends State<RecordsPage> {
  late String kind;
  bool opening = false;
  String? error;
  GarageController get g => widget.garage;
  @override void initState() { super.initState(); kind = widget.initialKind; }

  Future<void> edit(Vehicle? vehicle, {VehicleRecord? item, bool personal = false}) async {
    if (opening || g.busy) return;
    opening = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
        RecordForm(garage: g, vehicle: vehicle, kind: item?.kind ?? kind,
          item: item, personal: personal || (item != null && item.vehicleId == null))));
    } finally { opening = false; }
  }

  Future<void> remove(VehicleRecord item) async {
    if (opening || g.busy) return;
    opening = true;
    try {
      final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Excluir registro?'),
        content: const Text('O registro será removido do histórico. Anexos sem vínculo serão limpos posteriormente. Os gastos registrados separadamente não serão alterados.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Excluir'))],
      ));
      if (!mounted || confirmed != true) return;
      setState(() => error = null);
      await g.removeRecord(item.id, item.revision);
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível excluir. O registro foi preservado.');
    } finally { opening = false; }
  }

  String detail(VehicleRecord item, DateTime now) {
    switch (item.kind) {
      case 'document':
        if (item.renewed) return 'Regularizado · ${displayDay(item.day)}';
        final days = item.daysUntil(now);
        return '${days < 0 ? 'Vencido' : days == 0 ? 'Vence hoje' : 'Vence em $days dia(s)'} · ${displayDay(item.day)}';
      case 'issue': return '${issueStates[item.status]} · ${displayDay(item.day)}';
      case 'repair': return displayDay(item.day);
      default:
        final done = item.checks.where((c) => c.state == 'ok' || c.state == 'na').length;
        final problems = item.checks.where((c) => c.state == 'problem').length;
        return '${displayDay(item.day)} · $done/${item.checks.length} conferidos ou não aplicáveis · $problems problema(s)';
    }
  }

  @override Widget build(BuildContext context) => ListenableBuilder(listenable: g, builder: (context, _) {
    final snapshot = g.snapshot;
    Vehicle? vehicle;
    for (final v in snapshot?.vehicles ?? const <Vehicle>[]) {
      if (v.id == widget.vehicleId) { vehicle = v; break; }
    }
    final selected = vehicle;
    final now = DateTime.now();
    final items = (snapshot?.records ?? const <VehicleRecord>[]).where((r) =>
      !r.isManual && r.kind == kind && (r.vehicleId == selected?.id || (kind == 'document' && r.vehicleId == null))).toList()
      ..sort((a,b) {
        if (kind == 'document') {
          if (a.renewed != b.renewed) return a.renewed ? 1 : -1;
          return a.day.compareTo(b.day);
        }
        return b.day.compareTo(a.day);
      });
    return Scaffold(
      appBar: AppBar(title: const Text('Documentos e registros')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        Text(selected?.name ?? 'Documentos pessoais', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final e in recordKinds.entries)
            ChoiceChip(label: Text(e.value), selected: kind == e.key,
              onSelected: selected == null && e.key != 'document' ? null : (_) => setState(() => kind = e.key)),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (selected != null) FilledButton.icon(onPressed: g.busy ? null : () => edit(selected),
            icon: const Icon(Icons.add), label: Text(switch (kind) {
              'document' => 'Documento do veículo', 'issue' => 'Registrar problema',
              'repair' => 'Registrar reparo', _ => 'Nova viagem',
            })),
          if (kind == 'document') OutlinedButton.icon(onPressed: g.busy ? null : () => edit(null, personal: true),
            icon: const Icon(Icons.badge_outlined), label: const Text('Cadastrar CNH')),
        ]),
        if (kind == 'document') const Padding(padding: EdgeInsets.only(top: 12),
          child: Text('Informe o vencimento que consta no documento, contrato ou calendário oficial. Não calculamos prazos legais.')),
        if (kind == 'repair') const Padding(padding: EdgeInsets.only(top: 12),
          child: Text('O valor aqui é uma referência do serviço. Registre a despesa na aba Gastos apenas uma vez.')),
        if (kind == 'trip') const Padding(padding: EdgeInsets.only(top: 12),
          child: Text('Checklist de apoio: problemas identificados exigem avaliação adequada. A lista não certifica a segurança do veículo.')),
        if (g.busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 16),
        if (items.isEmpty) const Text('Nenhum registro nesta seção.'),
        for (final item in items) Card(key: ValueKey(item.id), child: Padding(
          padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(item.title, style: Theme.of(context).textTheme.titleMedium)),
              PopupMenuButton<String>(enabled: !g.busy, tooltip: 'Opções do registro',
                itemBuilder: (_) => const [PopupMenuItem(value: 'edit', child: Text('Editar registro')),
                  PopupMenuItem(value: 'delete', child: Text('Excluir registro'))],
                onSelected: (action) {
                  if (action == 'edit') { edit(item.vehicleId == null ? null : selected, item: item); }
                  else { remove(item); }
                }),
            ]),
            if (item.kind == 'document') Text(item.vehicleId == null ? 'CNH pessoal' : documentKinds[item.documentKind]!),
            Text(detail(item, now), style: TextStyle(
              color: item.kind == 'document' && !item.renewed && item.daysUntil(now) <= 0
                ? Theme.of(context).colorScheme.error : null)),
            if (item.odometer != null) Text('${item.odometer} km'),
            if (item.workshop.isNotEmpty) Text('Oficina: ${item.workshop}'),
            if (item.parts.isNotEmpty) Text('Peças: ${item.parts}'),
            if (item.costCents != null) Text('Valor informado: ${money(item.costCents!)}'),
            if (item.notes.isNotEmpty) Text(item.notes),
            if (item.attachments.isNotEmpty) Text('${item.attachments.length} anexo(s)'),
            if (item.kind != 'trip') TextButton(onPressed: g.busy ? null : () => edit(item.vehicleId == null ? null : selected, item: item), child: const Text('Ver registro')),
            if (item.kind == 'trip') ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: g.busy ? null : () => edit(selected, item: item), child: const Text('Abrir checklist')),
            ],
          ]))),
      ])),
    );
  });
}

class RecordForm extends StatefulWidget {
  const RecordForm({super.key, required this.garage, required this.kind,
    this.vehicle, this.item, this.personal = false, this.emergency = false});
  final bool emergency;
  final GarageController garage;
  final String kind;
  final Vehicle? vehicle;
  final VehicleRecord? item;
  final bool personal;
  @override State<RecordForm> createState() => _RecordFormState();
}

class _RecordFormState extends State<RecordForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController title, notes, workshop, parts, km, cost;
  final customCheck = TextEditingController();
  late final String id;
  late String day, docKind, issueStatus;
  late bool renewed, dueChosen;
  late int leadDays, minute;
  late List<RecordAttachment> attachments;
  late List<TripCheck> checks;
  bool saving = false, picking = false;
  String? error;
  bool get document => widget.kind == 'document';
  bool get trip => widget.kind == 'trip';
  bool get repair => widget.kind == 'repair';
  bool get issue => widget.kind == 'issue';

  @override void initState() {
    super.initState();
    final item = widget.item;
    id = item?.id ?? const Uuid().v4();
    docKind = item?.documentKind ?? (widget.personal ? 'cnh' : 'ipva');
    title = TextEditingController(text: item?.title ?? (document ? documentKinds[docKind] : widget.emergency && trip ? 'Checklist de emergência' : ''));
    notes = TextEditingController(text: item?.notes);
    workshop = TextEditingController(text: item?.workshop);
    parts = TextEditingController(text: item?.parts);
    km = TextEditingController(text: (item?.odometer ?? ((issue || repair) ? widget.vehicle?.odometer : null))?.toString());
    cost = TextEditingController(text: item?.costCents == null ? '' : decimalUnits(item!.costCents!, 2));
    day = item?.day ?? civilDay(DateTime.now());
    issueStatus = item?.status ?? 'open';
    renewed = item?.renewed ?? false;
    dueChosen = item != null || !document;
    leadDays = item?.leadDays ?? 15;
    minute = item?.reminderMinute ?? 480;
    attachments = [...?item?.attachments];
    checks = item != null ? [...item.checks] : trip ? (widget.emergency ? emergencyTripChecks(motorcycle: widget.vehicle?.kind == 'motorcycle') : defaultTripChecks(motorcycle: widget.vehicle?.kind == 'motorcycle')) : [];
  }
  @override void dispose() {
    for (final c in [title, notes, workshop, parts, km, cost, customCheck]) { c.dispose(); }
    super.dispose();
  }
  Future<void> pickDate() async {
    final d = parseCivilDay(day);
    final now = DateTime.now();
    final last = document || trip ? DateTime(2200,12,31) : DateTime(now.year, now.month, now.day);
    final value = await showDatePicker(context: context, initialDate: DateTime(d.year,d.month,d.day),
      firstDate: DateTime(1900), lastDate: last);
    if (mounted && value != null) setState(() { day = civilDay(value); dueChosen = true; });
  }
  /// Explicit local import only; does not create or alter a record until the
  /// existing editor's Save operation succeeds.
  Future<void> pasteTravelPlan() async {
    if (!trip || widget.item != null || widget.emergency ||
        widget.vehicle == null || saving || picking) {
      return;
    }
    final previousTitle = title.text;
    final previousDay = day;
    setState(() { picking = true; error = null; });
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final handoff = TravelHandoff.decode(
        data?.text ?? '', TravelHandoffAction.carro);
      final importedTitle = handoff.fields['title']!;
      final importedDay = handoff.fields['start']!;
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Conferir viagem do Miau Viagens'),
          content: Text('Nome: $importedTitle\nData: ${displayDay(importedDay)}\n'
            'Veículo: ${widget.vehicle!.name}\n\nPreenche somente nome e data '
            'deste novo checklist. Revise os itens e salve para criar o registro. '
            'O texto copiado não comprova sua origem.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Preencher checklist')),
          ],
        ),
      );
      if (!mounted || approved != true) return;
      if (title.text != previousTitle || day != previousDay) {
        setState(() => error = 'O formulário mudou. Cole novamente se desejar.');
        return;
      }
      setState(() {
        title.text = importedTitle;
        day = importedDay;
        dueChosen = true;
      });
    } catch (_) {
      if (mounted) setState(() => error = 'Não há dados compatíveis do Miau Viagens na área de transferência.');
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }
  Future<void> pickFile() async {
    if (picking || saving || attachments.length >= 5) return;
    setState(() { picking = true; error = null; });
    try {
      final selected = await RecordFilesBridge.pick();
      if (mounted && selected != null) setState(() => attachments.add(selected));
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível importar. Selecione PDF, JPG, PNG ou WebP de até 10 MB.');
    } finally { if (mounted) setState(() => picking = false); }
  }
  Future<void> openFile(RecordAttachment file) async {
    try { await RecordFilesBridge.open(file); }
    catch (_) { if (mounted) setState(() => error = 'Não foi possível abrir o anexo neste aparelho.'); }
  }
  Widget field(TextEditingController c, String label, int max, {int lines = 1, bool required = false}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12), child: TextFormField(
      controller: c, enabled: !saving, maxLength: max, maxLines: lines,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), counterText: ''),
      validator: (s) => required && (s ?? '').trim().isEmpty ? 'Preencha este campo' : null,
    ));
  Future<void> save() async {
    if (saving || picking || !form.currentState!.validate()) return;
    if (document && !dueChosen) { setState(() => error = 'Escolha a data de vencimento.'); return; }
    if (trip && checks.isEmpty) { setState(() => error = 'Inclua pelo menos um item.'); return; }
    setState(() { saving = true; error = null; });
    try {
      await widget.garage.saveRecord(VehicleRecord(
        id: id, vehicleId: widget.personal ? null : widget.vehicle?.id,
        kind: widget.kind, title: title.text.trim(), day: day, notes: notes.text.trim(),
        documentKind: document ? docKind : null, renewed: document && renewed,
        leadDays: leadDays, reminderMinute: minute, status: issue ? issueStatus : 'open',
        workshop: repair ? workshop.text.trim() : '', parts: repair ? parts.text.trim() : '',
        odometer: issue || repair ? int.tryParse(km.text) : null,
        costCents: repair ? parsePositiveDecimal(cost.text,2) : null,
        attachments: attachments, checks: checks,
        revision: (widget.item?.revision ?? -1) + 1,
      ), expectedRevision: widget.item?.revision);
      if (!mounted) return;
      setState(() => saving = false);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() { saving = false; error = 'Não foi possível salvar. Seus dados foram mantidos.'; });
    }
  }
  @override Widget build(BuildContext context) => PopScope(canPop: !saving && !picking, child: Scaffold(
    appBar: AppBar(title: Text(widget.item == null ? 'Novo registro' : 'Editar registro')),
    body: SafeArea(child: Form(key: form, child: ListView(padding: const EdgeInsets.all(16), children: [
      Text(widget.personal ? 'CNH pessoal' : widget.vehicle?.name ?? '', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 12),
      if (document && !widget.personal) ...[
        DropdownButtonFormField<String>(initialValue: docKind, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tipo de documento', border: OutlineInputBorder()),
          items: [for (final e in documentKinds.entries.where((e) => e.key != 'cnh'))
            DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: saving ? null : (value) {
            if (value != null) {
              setState(() {
                if (title.text == documentKinds[docKind]) {
                  title.text = documentKinds[value]!;
                }
                docKind = value;
              });
            }
          }),
        const SizedBox(height: 12),
      ],
      if (trip && widget.item == null && !widget.emergency && widget.vehicle != null) ...[
        OutlinedButton.icon(
          onPressed: saving || picking ? null : pasteTravelPlan,
          icon: const Icon(Icons.content_paste),
          label: const Text('Colar do Miau Viagens'),
        ),
        const SizedBox(height: 12),
      ],
      field(title, document ? 'Nome do documento' : trip ? 'Nome da viagem' : issue ? 'Problema observado' : 'Serviço realizado', 120, required: true),
      OutlinedButton.icon(onPressed: saving ? null : pickDate, icon: const Icon(Icons.calendar_today_outlined),
        label: Text(document && !dueChosen ? 'Escolher vencimento' : '${document ? 'Vencimento' : 'Data'}: ${displayDay(day)}')),
      const SizedBox(height: 12),
      if (document) ...[
        CheckboxListTile(value: renewed, contentPadding: EdgeInsets.zero,
          onChanged: saving ? null : (v) => setState(() => renewed = v ?? false),
          title: const Text('Regularizado ou substituído'), subtitle: const Text('Encerra os avisos deste registro. Para novo vencimento, desmarque e atualize a data.')),
        DropdownButtonFormField<int>(initialValue: leadDays, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Antecedência do aviso', border: OutlineInputBorder()),
          items: [for (final d in ({0, 1, 7, 15, 30, 60, 90, leadDays}.toList()..sort()))
            DropdownMenuItem(value: d, child: Text(d == 0 ? 'No vencimento' : '$d dias'))],
          onChanged: saving ? null : (v) { if (v != null) setState(() => leadDays = v); }),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: saving ? null : () async {
          final t = await showTimePicker(context: context,
            initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60));
          if (mounted && t != null) setState(() => minute = t.hour * 60 + t.minute);
        }, child: Text('Horário do aviso: ${(minute ~/ 60).toString().padLeft(2,'0')}:${(minute % 60).toString().padLeft(2,'0')}')),
        const SizedBox(height: 12),
      ],
      if (issue) ...[
        DropdownButtonFormField<String>(initialValue: issueStatus, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Situação', border: OutlineInputBorder()),
          items: [for (final e in issueStates.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: saving ? null : (v) { if (v != null) setState(() => issueStatus = v); }),
        const SizedBox(height: 12),
      ],
      if (issue || repair) ...[
        TextFormField(controller: km, enabled: !saving, maxLength: 7,
          keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: 'Odômetro na ocasião (opcional)', border: OutlineInputBorder()),
          validator: (s) {
            if (s == null || s.isEmpty) return null;
            final value = int.tryParse(s);
            return value == null || value < 0 || value > 9999999 ? 'Informe o km válido' : null;
          }),
        const SizedBox(height: 12),
      ],
      if (repair) ...[
        field(workshop, 'Oficina (opcional)', 120),
        field(parts, 'Peças e serviços (opcional)', 1000, lines: 3),
        TextFormField(controller: cost, enabled: !saving, maxLength: 12,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Valor de referência (R\$)', border: OutlineInputBorder()),
          validator: (s) {
            if (s == null || s.isEmpty) return null;
            final value = parsePositiveDecimal(s, 2);
            return value == null || value > 999999999 ? 'Informe um valor válido' : null;
          }),
        const Text('Não gera despesa automaticamente, para evitar dupla contagem.'),
        const SizedBox(height: 12),
      ],
      if (trip) ...[
        Text('Checklist da viagem', style: Theme.of(context).textTheme.titleMedium),
        const Text('Marque cada item conforme a conferência. Verifique o arrefecimento apenas com motor frio.'),
        const SizedBox(height: 8),
        for (var i = 0; i < checks.length; i++)
          Padding(key: ValueKey(checks[i].id), padding: const EdgeInsets.only(bottom: 12), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(checks[i].label)),
                IconButton(tooltip: 'Remover item', onPressed: saving ? null : () => setState(() => checks.removeAt(i)),
                  icon: const Icon(Icons.close)),
              ]),
              DropdownButtonFormField<String>(key: ValueKey('check-${checks[i].id}-${checks[i].state}'),
                initialValue: checks[i].state, isExpanded: true,
                decoration: const InputDecoration(labelText: 'Situação', border: OutlineInputBorder()),
                items: [for (final e in checklistStates.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: saving ? null : (v) { if (v != null) setState(() => checks[i] = checks[i].withState(v)); }),
            ])),
        if (checks.length < 40) ...[
          field(customCheck, 'Adicionar item personalizado', 120),
          OutlinedButton(onPressed: saving ? null : () {
            final value = customCheck.text.trim();
            if (value.isEmpty) return;
            setState(() { checks.add(TripCheck(id: const Uuid().v4(), label: value)); customCheck.clear(); });
          }, child: const Text('Adicionar item')),
        ],
        const SizedBox(height: 12),
      ],
      field(notes, issue ? 'Sintomas e observações' : 'Observações (opcional)', 2000, lines: 4),
      if (!trip) ...[
        Text('Fotos e comprovantes', style: Theme.of(context).textTheme.titleMedium),
        const Text('Até 5 arquivos, 10 MB cada. Ficam no aparelho; abrir um arquivo usa o visualizador escolhido.'),
        for (final a in attachments)
          ListTile(key: ValueKey(a.id), contentPadding: EdgeInsets.zero, title: Text(a.name),
            leading: const Icon(Icons.attach_file), onTap: saving || picking ? null : () => openFile(a),
            trailing: IconButton(tooltip: 'Remover anexo', icon: const Icon(Icons.close),
              onPressed: saving || picking ? null : () => setState(() => attachments.remove(a)))),
        if (RecordFilesBridge.supported && attachments.length < 5)
          OutlinedButton.icon(onPressed: saving || picking ? null : pickFile, icon: const Icon(Icons.attach_file),
            label: Text(picking ? 'Importando…' : 'Importar anexo')),
        const SizedBox(height: 12),
      ],
      if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      FilledButton(onPressed: saving || picking ? null : save, child: Text(saving ? 'Salvando…' : 'Salvar registro')),
    ]))),
  ));
}
