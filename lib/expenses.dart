import 'care.dart';

const expenseCategories = <String, String>{
  'fuel': 'Combustível',
  'maintenance': 'Manutenção',
  'parking': 'Estacionamento',
  'toll': 'Pedágio',
  'insurance': 'Seguro',
  'tax': 'Impostos e taxas',
  'wash': 'Lavagem',
  'other': 'Outros',
};
const fuelTypes = <String, String>{
  'gasoline': 'Gasolina',
  'ethanol': 'Etanol',
  'diesel': 'Diesel',
};

/// Decimal input without thousands separators, stored exactly as integer units.
int? parsePositiveDecimal(String input, int places) {
  final match = RegExp(r'^([0-9]{1,9})(?:[,.]([0-9]{1,3}))?$').firstMatch(input.trim());
  if (match == null || places < 1 || places > 3) return null;
  final fraction = match.group(2) ?? '';
  if (fraction.length > places) return null;
  final scale = [1, 10, 100, 1000][places];
  final value = int.parse(match.group(1)!) * scale +
      int.parse(fraction.padRight(places, '0'));
  return value > 0 ? value : null;
}

String decimalUnits(int value, int places) {
  final scale = [1, 10, 100, 1000][places];
  return '${value ~/ scale},${(value % scale).toString().padLeft(places, '0')}';
}

class ExpenseEntry {
  ExpenseEntry({
    required this.id, required this.vehicleId, required this.day,
    required this.category, required this.cents, required this.createdAt,
    this.revision = 0, this.note = '', this.station = '',
    this.fuelType, this.milliliters, this.odometer,
    this.fullTank = false, this.missedFill = false,
  }) {
    parseCivilDay(day);
    if (id.isEmpty || vehicleId.isEmpty || !expenseCategories.containsKey(category) ||
        cents <= 0 || cents > 999999999 || revision < 0 || note.length > 500 ||
        station.length > 100) {
      throw const FormatException('Gasto inválido');
    }
    if (isFuel) {
      if (!fuelTypes.containsKey(fuelType) || milliliters == null ||
          milliliters! <= 0 || milliliters! > 1000000 || odometer == null ||
          odometer! < 0 || odometer! > 9999999) {
        throw const FormatException('Abastecimento inválido');
      }
    } else if (fuelType != null || milliliters != null || odometer != null ||
        fullTank || missedFill || station.isNotEmpty) {
      throw const FormatException('Campos de combustível indevidos');
    }
  }
  final String id, vehicleId, day, category, note, station;
  final DateTime createdAt;
  final int cents, revision;
  final String? fuelType;
  final int? milliliters, odometer;
  final bool fullTank, missedFill;
  bool get isFuel => category == 'fuel';
  double? get pricePerLiter => isFuel ? cents * 10 / milliliters! : null;

  Map<String, Object?> toJson() => {
    'id': id, 'vehicleId': vehicleId, 'day': day, 'category': category,
    'cents': cents, 'createdAt': createdAt.toUtc().toIso8601String(),
    'revision': revision, 'note': note, 'station': station,
    'fuelType': fuelType, 'milliliters': milliliters, 'odometer': odometer,
    'fullTank': fullTank, 'missedFill': missedFill,
  };
  factory ExpenseEntry.fromJson(Map<String, dynamic> j) => ExpenseEntry(
    id: j['id'] as String, vehicleId: j['vehicleId'] as String,
    day: j['day'] as String, category: j['category'] as String,
    cents: j['cents'] as int, createdAt: DateTime.parse(j['createdAt'] as String),
    revision: j['revision'] as int, note: j['note'] as String, station: j['station'] as String,
    fuelType: j['fuelType'] as String?, milliliters: j['milliliters'] as int?,
    odometer: j['odometer'] as int?, fullTank: j['fullTank'] as bool,
    missedFill: j['missedFill'] as bool,
  );
}

class FuelCycle {
  const FuelCycle(this.fuelType, this.endDay, this.km, this.milliliters, this.cents);
  final String fuelType, endDay;
  final int km, milliliters, cents;
}

/// Full-to-full cycles. Intermediate partial fills count; a missing fill,
/// fuel change, or decreasing odometer breaks the cycle. Same-day entries
/// are ordered by odometer, then creation and ID. No estimated distance.
List<FuelCycle> fuelCycles(Iterable<ExpenseEntry> entries, String vehicleId) {
  final sorted = entries.where((e) => e.vehicleId == vehicleId && e.isFuel).toList()
    ..sort((a, b) {
      final day = a.day.compareTo(b.day);
      if (day != 0) return day;
      final km = a.odometer!.compareTo(b.odometer!);
      if (km != 0) return km;
      final at = a.createdAt.compareTo(b.createdAt);
      return at != 0 ? at : a.id.compareTo(b.id);
    });
  final result = <FuelCycle>[];
  ExpenseEntry? baseline, previous;
  int ml = 0, cents = 0;
  for (final entry in sorted) {
    final broken = entry.missedFill ||
        (previous != null && entry.odometer! < previous.odometer!) ||
        (baseline != null && entry.fuelType != baseline.fuelType);
    if (broken) { baseline = null; ml = 0; cents = 0; }
    if (baseline != null) {
      ml += entry.milliliters!;
      cents += entry.cents;
      if (entry.fullTank) {
        final distance = entry.odometer! - baseline.odometer!;
        if (distance > 0) {
          result.add(FuelCycle(entry.fuelType!, entry.day, distance, ml, cents));
          baseline = entry; ml = 0; cents = 0;
        }
        // Zero distance: keep the fuel/cost in the open cycle.
      }
    } else if (entry.fullTank) {
      baseline = entry; ml = 0; cents = 0;
    }
    previous = entry;
  }
  return result;
}

class FuelSummary {
  const FuelSummary(this.km, this.milliliters, this.cents, this.cycles);
  final int km, milliliters, cents, cycles;
  double get kmPerLiter => km * 1000 / milliliters;
  double get costPerKm => cents / 100 / km;
}

class ExpenseSummary {
  ExpenseSummary(Iterable<ExpenseEntry> all, String vehicleId, String period) {
    final entries = all.where((e) => e.vehicleId == vehicleId && e.day.startsWith(period));
    for (final e in entries) {
      totalCents += e.cents;
      byCategory.update(e.category, (v) => v + e.cents, ifAbsent: () => e.cents);
      if (e.isFuel) {
        fuelCents += e.cents;
        milliliters += e.milliliters!;
        fillCount++;
      }
    }
    for (final c in fuelCycles(all, vehicleId).where((c) => c.endDay.startsWith(period))) {
      final old = consumption[c.fuelType];
      consumption[c.fuelType] = FuelSummary((old?.km ?? 0) + c.km,
        (old?.milliliters ?? 0) + c.milliliters, (old?.cents ?? 0) + c.cents,
        (old?.cycles ?? 0) + 1);
    }
  }
  int totalCents = 0, fuelCents = 0, milliliters = 0, fillCount = 0;
  final byCategory = <String, int>{};
  final consumption = <String, FuelSummary>{};
}
