import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'care.dart';
import 'expenses.dart';
import 'garage.dart';

String money(int cents) {
  final value = decimalUnits(cents, 2);
  final parts = value.split(',');
  final whole = parts.first.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return 'R\$ $whole,${parts.last}';
}
String number(double n, [int digits = 2]) => n.toStringAsFixed(digits).replaceAll('.', ',');
String displayDay(String day) => day.split('-').reversed.join('/');
const months = ['Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho',
  'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'];

class ExpensePanel extends StatefulWidget {
  const ExpensePanel({super.key, required this.garage, required this.vehicle});
  final GarageController garage;
  final Vehicle vehicle;
  @override State<ExpensePanel> createState() => _ExpensePanelState();
}
class _ExpensePanelState extends State<ExpensePanel> {
  late DateTime month;
  bool annual = false, opening = false;
  String filter = 'all';
  String? error;
  GarageController get g => widget.garage;
  @override void initState() {
    super.initState();
    final now = DateTime.now();
    month = DateTime(now.year, now.month);
  }
  String get period => annual ? month.year.toString() : civilDay(month).substring(0, 7);
  void changePeriod(int delta) {
    setState(() {
      final next = DateTime(month.year + (annual ? delta : 0), month.month + (annual ? 0 : delta));
      final now = DateTime.now();
      final limit = DateTime(now.year, now.month);
      month = next.isAfter(limit) ? limit : next;
    });
  }
  bool get canNext {
    final now = DateTime.now();
    return annual ? month.year < now.year : month.isBefore(DateTime(now.year, now.month));
  }

  Future<void> open({bool fuel = false, ExpenseEntry? entry}) async {
    if (opening || g.busy) return;
    opening = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
        ExpenseForm(garage: g, vehicle: widget.vehicle, fuel: entry?.isFuel ?? fuel, entry: entry)));
    } finally { opening = false; }
  }
  Future<void> remove(ExpenseEntry entry) async {
    if (opening || g.busy) return;
    opening = true;
    try {
      final confirm = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Excluir registro?'), scrollable: true,
        content: Text('${money(entry.cents)} · ${displayDay(entry.day)} será removido. Se for abastecimento, o consumo será recalculado; o km atual do veículo não será alterado. Se este abastecimento realmente aconteceu, marque o próximo como ciclo anterior incompleto.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Excluir registro')),
        ],
      ));
      if (!mounted || confirm != true) return;
      setState(() => error = null);
      await g.removeExpense(entry.id, entry.revision);
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível excluir. O registro foi preservado.');
    } finally { opening = false; }
  }

  @override Widget build(BuildContext context) {
    final all = g.snapshot!.expenses;
    final vehicle = widget.vehicle;
    final summary = ExpenseSummary(all, vehicle.id, period);
    final visible = all.where((e) => e.vehicleId == vehicle.id && e.day.startsWith(period) &&
      (filter == 'all' || e.category == filter)).toList()
      ..sort((a, b) {
        final d = b.day.compareTo(a.day);
        if (d != 0) return d;
        final at = b.createdAt.compareTo(a.createdAt);
        return at != 0 ? at : b.id.compareTo(a.id);
      });
    final theme = Theme.of(context);
    final now = DateTime.now();
    final elapsedMonths = month.year == now.year ? now.month : 12;
    final monthlyCents = List<int>.filled(elapsedMonths, 0);
    if (annual) {
      for (final e in all.where((e) => e.vehicleId == vehicle.id && e.day.startsWith(period))) {
        final index = int.parse(e.day.substring(5, 7)) - 1;
        if (index >= 0 && index < elapsedMonths) monthlyCents[index] += e.cents;
      }
    }
    final maximumMonth = monthlyCents.fold<int>(0, (a, b) => a > b ? a : b);
    return CustomScrollView(
      key: PageStorageKey('expenses-${vehicle.id}'),
      slivers: [
        SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(vehicle.name, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(onPressed: g.busy ? null : () => open(fuel: true),
                icon: const Icon(Icons.local_gas_station_outlined), label: const Text('Abastecer')),
              OutlinedButton.icon(onPressed: g.busy ? null : () => open(),
                icon: const Icon(Icons.add), label: const Text('Registrar gasto')),
            ]),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ChoiceChip(label: const Text('Mensal'), selected: !annual,
                onSelected: (_) => setState(() => annual = false)),
              ChoiceChip(label: const Text('Anual'), selected: annual,
                onSelected: (_) => setState(() {
                  annual = true;
                  final now = DateTime.now();
                  if (month.year == now.year && month.month > now.month) month = DateTime(now.year, now.month);
                })),
            ]),
            Row(children: [
              IconButton(tooltip: 'Período anterior', onPressed: month.year > 1900 ? () => changePeriod(-1) : null, icon: const Icon(Icons.chevron_left)),
              Expanded(child: Text(annual ? '${month.year}' : '${months[month.month - 1]} ${month.year}',
                textAlign: TextAlign.center, style: theme.textTheme.titleMedium)),
              IconButton(tooltip: 'Próximo período', onPressed: canNext ? () => changePeriod(1) : null, icon: const Icon(Icons.chevron_right)),
            ]),
            Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Total registrado no período'),
                Text(money(summary.totalCents), style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text('Combustível: ${money(summary.fuelCents)}'),
                Text('Outras despesas: ${money(summary.totalCents - summary.fuelCents)}'),
                if (summary.fillCount > 0) Text('${summary.fillCount} abastecimentos · ${decimalUnits(summary.milliliters, 3)} L'),
              ],
            ))),
            if (annual) ...[
              const SizedBox(height: 12),
              Text('Média mensal registrada: ${money((summary.totalCents / elapsedMonths).round())}'),
              const Text('Inclui os meses sem registros; no ano atual, inclui o mês em andamento.'),
              if (maximumMonth > 0) ...[
                const SizedBox(height: 12),
                Text('Evolução mensal', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                for (var i = 0; i < monthlyCents.length; i++)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${months[i]} · ${money(monthlyCents[i])}'),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(value: monthlyCents[i] / maximumMonth,
                        semanticsLabel: '${months[i]}: ${money(monthlyCents[i])}'),
                    ],
                  )),
              ],
            ],
            if (summary.byCategory.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Gastos por categoria', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final cat in (summary.byCategory.entries.toList()..sort((a,b) => b.value.compareTo(a.value))))
                Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${expenseCategories[cat.key]} · ${money(cat.value)}'),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(value: cat.value / summary.totalCents,
                      semanticsLabel: '${expenseCategories[cat.key]}: ${number(cat.value * 100 / summary.totalCents, 0)} por cento'),
                  ],
                )),
            ],
            const SizedBox(height: 12),
            Text('Consumo e custo de combustível', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (summary.consumption.isEmpty)
              const Text('Ainda não há um ciclo válido entre dois tanques cheios neste período. Registre os abastecimentos parciais também.')
            else for (final item in summary.consumption.entries)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(fuelTypes[item.key]!, style: theme.textTheme.labelLarge),
                  Text('${number(item.value.kmPerLiter)} km/L · R\$ ${number(item.value.costPerKm)} por km'),
                  Text('${item.value.km} km · ${item.value.cycles} ciclo(s) completo(s)'),
                ])),
            const SizedBox(height: 4),
            const Text('Ciclos atribuídos ao período em que terminaram. Custo por km considera somente combustível.'),
            const SizedBox(height: 16),
            Text('Histórico', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: filter, isExpanded: true,
              decoration: const InputDecoration(labelText: 'Categoria do histórico', border: OutlineInputBorder()),
              items: [const DropdownMenuItem(value: 'all', child: Text('Todas')),
                for (final item in expenseCategories.entries) DropdownMenuItem(value: item.key, child: Text(item.value))],
              onChanged: (v) { if (v != null) setState(() => filter = v); },
            ),
            if (error != null) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(error!, style: TextStyle(color: theme.colorScheme.error))),
            if (visible.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('Nenhum registro para este período e categoria.')),
          ]))),
        SliverPadding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          sliver: SliverList.builder(itemCount: visible.length, itemBuilder: (context, index) {
            final e = visible[index];
            return Card(key: ValueKey(e.id), child: Padding(padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.isFuel ? fuelTypes[e.fuelType]! : expenseCategories[e.category]!,
                      style: theme.textTheme.titleMedium),
                    Text(money(e.cents), style: theme.textTheme.titleLarge),
                  ])),
                  PopupMenuButton<String>(tooltip: 'Opções do registro', enabled: !g.busy,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Editar registro')),
                      PopupMenuItem(value: 'delete', child: Text('Excluir registro')),
                    ],
                    onSelected: (action) { if (action == 'edit') { open(entry: e); } else { remove(e); } }),
                ]),
                Text(displayDay(e.day)),
                if (e.isFuel) ...[
                  Text('${decimalUnits(e.milliliters!, 3)} L · R\$ ${number(e.pricePerLiter!, 3)}/L'),
                  Text('${e.odometer} km · ${e.fullTank ? 'Tanque cheio' : 'Parcial'}'),
                  if (e.missedFill) const Text('Ciclo anterior incompleto'),
                  if (e.station.isNotEmpty) Text(e.station),
                ],
                if (e.note.isNotEmpty) Text(e.note),
              ])));
          })),
      ],
    );
  }
}

class ExpenseForm extends StatefulWidget {
  const ExpenseForm({super.key, required this.garage, required this.vehicle, required this.fuel, this.entry});
  final GarageController garage;
  final Vehicle vehicle;
  final bool fuel;
  final ExpenseEntry? entry;
  @override State<ExpenseForm> createState() => _ExpenseFormState();
}
class _ExpenseFormState extends State<ExpenseForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController amount, liters, km, station, note;
  late String id, day, category, fuelType;
  late bool fullTank, missedFill;
  bool updateKm = true, saving = false;
  String? error;
  @override void initState() {
    super.initState();
    final e = widget.entry;
    id = e?.id ?? const Uuid().v4();
    day = e?.day ?? civilDay(DateTime.now());
    category = e?.category ?? 'maintenance';
    fuelType = e?.fuelType ?? 'gasoline';
    fullTank = e?.fullTank ?? false;
    missedFill = e?.missedFill ?? false;
    amount = TextEditingController(text: e == null ? '' : decimalUnits(e.cents, 2));
    liters = TextEditingController(text: e?.milliliters == null ? '' : decimalUnits(e!.milliliters!, 3));
    km = TextEditingController(text: (e?.odometer ?? widget.vehicle.odometer)?.toString());
    station = TextEditingController(text: e?.station);
    note = TextEditingController(text: e?.note);
    amount.addListener(recalculate); liters.addListener(recalculate); km.addListener(recalculate);
  }
  void recalculate() { if (mounted) setState(() {}); }
  @override void dispose() {
    for (final c in [amount, liters, km, station, note]) { c.dispose(); }
    super.dispose();
  }
  bool get canUpdateKm {
    final value = int.tryParse(km.text);
    final vehicles = widget.garage.snapshot?.vehicles ?? const <Vehicle>[];
    int? current;
    for (final v in vehicles) {
      if (v.id == widget.vehicle.id) { current = v.odometer; break; }
    }
    return widget.fuel && widget.entry == null && day == civilDay(DateTime.now()) &&
      value != null && value <= 9999999 && value >= (current ?? 0);
  }
  Future<void> chooseDate() async {
    final selected = parseCivilDay(day);
    final now = DateTime.now();
    final date = await showDatePicker(context: context,
      initialDate: DateTime(selected.year, selected.month, selected.day),
      firstDate: DateTime(1900), lastDate: DateTime(now.year, now.month, now.day));
    if (!mounted || date == null) return;
    setState(() => day = civilDay(date));
  }
  Widget decimal(TextEditingController controller, String label, int places, int maximum) =>
    TextFormField(controller: controller, enabled: !saving,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      maxLength: 13,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(),
        helperText: 'Use vírgula ou ponto decimal', counterText: ''),
      validator: (s) {
        final n = parsePositiveDecimal(s ?? '', places);
        return n == null || n > maximum ? 'Informe um valor positivo válido' : null;
      });
  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() { saving = true; error = null; });
    try {
      await widget.garage.saveExpense(ExpenseEntry(
        id: id, vehicleId: widget.vehicle.id, day: day,
        category: widget.fuel ? 'fuel' : category,
        cents: parsePositiveDecimal(amount.text, 2)!,
        createdAt: widget.entry?.createdAt ?? DateTime.now().toUtc(),
        revision: (widget.entry?.revision ?? -1) + 1, note: note.text.trim(),
        station: widget.fuel ? station.text.trim() : '',
        fuelType: widget.fuel ? fuelType : null,
        milliliters: widget.fuel ? parsePositiveDecimal(liters.text, 3) : null,
        odometer: widget.fuel ? int.parse(km.text) : null,
        fullTank: widget.fuel && fullTank, missedFill: widget.fuel && missedFill,
      ), expectedRevision: widget.entry?.revision, updateKm: canUpdateKm && updateKm);
      if (!mounted) return;
      setState(() => saving = false);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() { saving = false; error = 'Não foi possível salvar. Os campos foram mantidos; confira os valores e tente novamente.'; });
    }
  }
  @override Widget build(BuildContext context) {
    final cents = parsePositiveDecimal(amount.text, 2);
    final ml = parsePositiveDecimal(liters.text, 3);
    return PopScope(canPop: !saving, child: Scaffold(
      appBar: AppBar(title: Text(widget.entry != null ? 'Editar registro' : widget.fuel ? 'Abastecimento' : 'Novo gasto')),
      body: SafeArea(child: Form(key: form, child: ListView(padding: const EdgeInsets.all(16), children: [
        Text(widget.vehicle.name, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: saving ? null : chooseDate, icon: const Icon(Icons.calendar_today_outlined),
          label: Text('Data: ${displayDay(day)}')),
        const SizedBox(height: 12),
        if (widget.fuel)
          DropdownButtonFormField<String>(initialValue: fuelType, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Combustível', border: OutlineInputBorder()),
            items: [for (final e in fuelTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: saving ? null : (v) { if (v != null) setState(() => fuelType = v); })
        else
          DropdownButtonFormField<String>(initialValue: category, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Categoria', border: OutlineInputBorder()),
            items: [for (final e in expenseCategories.entries.where((e) => e.key != 'fuel'))
              DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: saving ? null : (v) { if (v != null) setState(() => category = v); }),
        const SizedBox(height: 12),
        decimal(amount, 'Valor total (R\$)', 2, 999999999),
        if (widget.fuel) ...[
          const SizedBox(height: 12),
          decimal(liters, 'Litros abastecidos', 3, 1000000),
          if (cents != null && ml != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text('Preço calculado: R\$ ${number(cents * 10 / ml, 3)}/L')),
          const SizedBox(height: 12),
          TextFormField(controller: km, enabled: !saving, maxLength: 7,
            keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Odômetro (km)', border: OutlineInputBorder()),
            validator: (s) { final n = int.tryParse(s ?? ''); return n == null || n < 0 || n > 9999999 ? 'Informe o km registrado' : null; }),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: fullTank, onChanged: saving ? null : (v) => setState(() => fullTank = v ?? false),
            title: const Text('Completei o tanque'), subtitle: const Text('Necessário para fechar um ciclo de consumo.')),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: missedFill, onChanged: saving ? null : (v) => setState(() => missedFill = v ?? false),
            title: const Text('Houve abastecimento não registrado desde o anterior')),
          if (canUpdateKm) CheckboxListTile(contentPadding: EdgeInsets.zero, value: updateKm,
            onChanged: saving ? null : (v) => setState(() => updateKm = v ?? false), title: const Text('Atualizar também o km da garagem'))
          else const Text('O registro não altera o km atual da garagem.'),
          const SizedBox(height: 12),
          TextFormField(controller: station, enabled: !saving, maxLength: 100,
            decoration: const InputDecoration(labelText: 'Posto (opcional)', border: OutlineInputBorder())),
        ],
        const SizedBox(height: 12),
        TextFormField(controller: note, enabled: !saving, maxLength: 500, maxLines: 3,
          decoration: const InputDecoration(labelText: 'Observação (opcional)', border: OutlineInputBorder())),
        if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 8),
        FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Salvando…' : 'Salvar registro')),
      ]))),
    ));
  }
}
