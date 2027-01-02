import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'expenses.dart';
import 'expenses_ui.dart' show number;
import 'garage.dart';

const pbeVehicleUrl = 'https://www.gov.br/inmetro/pt-br/assuntos/regulamentacao/avaliacao-da-conformidade/programa-brasileiro-de-etiquetagem/tabelas-de-eficiencia-energetica/veiculos-automotivos-pbe-veicular/';

Uri consumptionSearch(Vehicle vehicle, String version, String fuel) => Uri.https(
  'www.google.com', '/search', {
    'q': [vehicle.make, vehicle.model, if (vehicle.year != null) '${vehicle.year}',
      vehicle.transmission, version.trim(), fuelTypes[fuel] ?? fuel,
      'consumo km/l cidade estrada Inmetro PBE'].where((s) => s.trim().isNotEmpty).join(' '),
  },
);

double? positiveInput(String value, {double maximum = 1000000}) {
  final text = value.trim().replaceAll(',', '.');
  if (!RegExp(r'^\d{1,7}(\.\d{1,3})?$').hasMatch(text)) return null;
  final n = double.tryParse(text);
  return n != null && n.isFinite && n > 0 && n <= maximum ? n : null;
}

class TripFuelEstimate {
  TripFuelEstimate({required this.cityKm, required this.roadKm,
    required this.cityEfficiency, required this.roadEfficiency, required this.price}) {
    if (!cityKm.isFinite || !roadKm.isFinite || cityKm < 0 || roadKm < 0 ||
        distance <= 0 || distance > 1000000 || !price.isFinite || price <= 0 ||
        (cityKm > 0 && (cityEfficiency == null || !cityEfficiency!.isFinite || cityEfficiency! <= 0)) ||
        (roadKm > 0 && (roadEfficiency == null || !roadEfficiency!.isFinite || roadEfficiency! <= 0))) {
      throw const FormatException('Dados de percurso inválidos');
    }
  }
  final double cityKm, roadKm, price;
  final double? cityEfficiency, roadEfficiency;
  double get distance => cityKm + roadKm;
  String get routeType => cityKm == 0 ? 'Estrada' : roadKm == 0 ? 'Cidade' : 'Misto';
  double get liters => (cityKm == 0 ? 0 : cityKm / cityEfficiency!) +
      (roadKm == 0 ? 0 : roadKm / roadEfficiency!);
  double get cost => liters * price;
  double get costPerKm => cost / distance;
  double get average => distance / liters;
}

class TripFuelPage extends StatefulWidget {
  const TripFuelPage({super.key, required this.garage, required this.vehicle});
  final GarageController garage;
  final Vehicle vehicle;
  @override State<TripFuelPage> createState() => _TripFuelPageState();
}

class _TripFuelPageState extends State<TripFuelPage> {
  final version = TextEditingController();
  final source = TextEditingController();
  final city = TextEditingController();
  final road = TextEditingController();
  final cityEfficiency = TextEditingController();
  final roadEfficiency = TextEditingController();
  final price = TextEditingController();
  final route = TextEditingController();
  String fuel = 'gasoline', type = 'road';
  bool roundTrip = false, opening = false;
  String? error;
  static const channel = MethodChannel('br.com.miau.carro/research');

  @override
  void dispose() {
    for (final c in [version, source, city, road, cityEfficiency, roadEfficiency, price, route]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> open(Uri uri) async {
    if (opening) return;
    setState(() { opening = true; error = null; });
    try {
      await channel.invokeMethod<void>('open', uri.toString());
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível abrir a pesquisa. Você pode calcular com valores informados manualmente.');
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  double? get lastPrice {
    final entries = (widget.garage.snapshot?.expenses ?? const <ExpenseEntry>[])
      .where((e) => e.vehicleId == widget.vehicle.id && e.fuelType == fuel && e.isFuel).toList()
      ..sort((a, b) {
        final day = b.day.compareTo(a.day);
        return day == 0 ? b.createdAt.compareTo(a.createdAt) : day;
      });
    return entries.isEmpty ? null : entries.first.pricePerLiter;
  }

  TripFuelEstimate? get estimate {
    final urban = type == 'road' ? 0.0 : positiveInput(city.text);
    final highway = type == 'city' ? 0.0 : positiveInput(road.text);
    final p = positiveInput(price.text, maximum: 1000);
    final ce = positiveInput(cityEfficiency.text, maximum: 200);
    final re = positiveInput(roadEfficiency.text, maximum: 200);
    if (urban == null || highway == null || p == null ||
        (urban > 0 && ce == null) || (highway > 0 && re == null)) return null;
    final multiplier = roundTrip ? 2 : 1;
    if ((urban + highway) * multiplier > 1000000) return null;
    return TripFuelEstimate(cityKm: urban * multiplier, roadKm: highway * multiplier,
      cityEfficiency: ce, roadEfficiency: re, price: p);
  }

  Widget field(TextEditingController controller, String label, {bool numeric = false, int max = 120}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(
      controller: controller, maxLength: numeric ? 12 : max,
      keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), counterText: ''),
      onChanged: (_) => setState(() {}),
    ));

  @override
  Widget build(BuildContext context) {
    final v = widget.vehicle;
    final result = estimate;
    final previousPrice = lastPrice;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Estimar combustível')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        Text([v.make, v.model, if (v.year != null) '${v.year}', v.transmission].where((s) => s.isNotEmpty).join(' · '),
          style: theme.textTheme.titleLarge),
        if (v.year == null) const Text('Confirme o ano-modelo na fonte antes de usar um consumo.'),
        const SizedBox(height: 12),
        Text('Consumo de referência', style: theme.textTheme.titleMedium),
        const Text('Confira a versão, motor, câmbio e combustível. Os valores da tabela são referências, não garantias de consumo real.'),
        const SizedBox(height: 12),
        field(version, 'Motor e versão (opcional)'),
        DropdownButtonFormField<String>(
          initialValue: fuel, isExpanded: true, itemHeight: null,
          decoration: const InputDecoration(labelText: 'Combustível', border: OutlineInputBorder()),
          items: [for (final e in fuelTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (value) {
            if (value == null || value == fuel) return;
            setState(() { fuel = value; cityEfficiency.clear(); roadEfficiency.clear(); price.clear(); source.clear(); });
          },
        ),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: opening ? null : () => open(consumptionSearch(v, version.text, fuel)),
          child: const Text('Pesquisar consumo deste veículo')),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: opening ? null : () => open(Uri.parse(pbeVehicleUrl)),
          child: const Text('Consultar tabela oficial do Inmetro')),
        if (error != null) Text(error!, style: TextStyle(color: theme.colorScheme.error)),
        const SizedBox(height: 8),
        const Text('A pesquisa abre o navegador. Transcreva os valores da versão exata ou use medições próprias. Não preenchemos números sem confirmação.'),
        const SizedBox(height: 12),
        field(cityEfficiency, 'Cidade (km/L)', numeric: true),
        field(roadEfficiency, 'Estrada (km/L)', numeric: true),
        field(source, 'Fonte ou medição (opcional)', max: 240),
        const Divider(),
        Text('Percurso', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        field(route, 'Nome do percurso (opcional)'),
        DropdownButtonFormField<String>(
          initialValue: type, isExpanded: true, itemHeight: null,
          decoration: const InputDecoration(labelText: 'Tipo de percurso', border: OutlineInputBorder()),
          items: const [
            DropdownMenuItem(value: 'city', child: Text('Cidade')),
            DropdownMenuItem(value: 'road', child: Text('Estrada')),
            DropdownMenuItem(value: 'mixed', child: Text('Misto')),
          ],
          onChanged: (value) { if (value != null) setState(() => type = value); },
        ),
        const SizedBox(height: 12),
        if (type != 'road') field(city, 'Distância na cidade (km)', numeric: true),
        if (type != 'city') field(road, 'Distância na estrada (km)', numeric: true),
        CheckboxListTile(contentPadding: EdgeInsets.zero, value: roundTrip,
          title: const Text('Ida e volta (mesmo percurso)'),
          onChanged: (value) => setState(() => roundTrip = value ?? false)),
        field(price, 'Preço por litro (R\$)', numeric: true),
        if (previousPrice != null) ...[
          OutlinedButton(onPressed: () => setState(() => price.text = number(previousPrice, 3)),
            child: Text('Usar último preço registrado: R\$ ${number(previousPrice, 3)}/L')),
          const SizedBox(height: 8),
        ],
        if (result == null)
          const Text('Informe distâncias, consumo correspondente e preço positivo para calcular.')
        else
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(route.text.trim().isEmpty ? result.routeType : '${route.text.trim()} · ${result.routeType}', style: theme.textTheme.titleMedium),
              Text('R\$ ${number(result.cost)}', style: theme.textTheme.headlineSmall),
              Text('${number(result.distance)} km · ${number(result.liters)} L'),
              Text('${number(result.average)} km/L · R\$ ${number(result.costPerKm)} por km'),
              if (source.text.trim().isNotEmpty) Text('Referência informada: ${source.text.trim()}'),
              const SizedBox(height: 8),
              const Text('Estimativa de combustível, sem pedágio ou outros gastos. Não cria despesa.'),
            ],
          ))),
      ])),
    );
  }
}
