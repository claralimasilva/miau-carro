/// A day in the user's local calendar, independent of time zone and DST.
String civilDay(DateTime local) =>
    DateTime.utc(local.year, local.month, local.day).toIso8601String().substring(0, 10);

DateTime parseCivilDay(String value) {
  final parsed = DateTime.tryParse(value);
  if (parsed == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
      civilDay(parsed) != value || parsed.year < 1900 || parsed.year > 2200) {
    throw const FormatException('Data inválida');
  }
  return DateTime.utc(parsed.year, parsed.month, parsed.day);
}

enum CareStatus { due, upcoming, mileageUnknown, scheduled, archived }

class CareTask {
  CareTask({
    required this.id,
    required this.vehicleId,
    required this.title,
    this.intervalDays,
    this.intervalKm,
    this.dueDay,
    this.dueKm,
    this.revision = 0,
    this.archived = false,
    this.category = 'check',
    this.leadDays = 3,
    this.reminderMinute = 480,
    this.snoozedUntilDay,
  }) {
    if (id.isEmpty || vehicleId.isEmpty || title.trim().isEmpty ||
        title.length > 100 || revision < 0 ||
        !['check', 'review'].contains(category) || leadDays < 0 || leadDays > 30 ||
        reminderMinute < 0 || reminderMinute > 1439 ||
        (intervalDays == null && intervalKm == null) ||
        ((intervalDays == null) != (dueDay == null)) ||
        ((intervalKm == null) != (dueKm == null)) ||
        (intervalDays != null && (intervalDays! < 1 || intervalDays! > 36500)) ||
        (intervalKm != null && (intervalKm! < 1 || intervalKm! > 9999999)) ||
        (dueKm != null && (dueKm! < 0 || dueKm! > 19999998))) {
      throw const FormatException('Lembrete inválido');
    }
    if (dueDay != null) parseCivilDay(dueDay!);
    if (snoozedUntilDay != null) parseCivilDay(snoozedUntilDay!);
  }

  final String id, vehicleId, title;
  final int? intervalDays, intervalKm, dueKm;
  final String? dueDay;
  final int revision;
  final bool archived;
  final String category;
  final int leadDays, reminderMinute;
  final String? snoozedUntilDay;

  bool isSnoozed(DateTime today) => snoozedUntilDay != null &&
      civilDay(today).compareTo(snoozedUntilDay!) < 0;

  CareTask snooze(DateTime localToday, int days) {
    if (archived || days < 1 || days > 30) throw StateError('Adiamento inválido');
    return CareTask(id: id, vehicleId: vehicleId, title: title,
      intervalDays: intervalDays, intervalKm: intervalKm, dueDay: dueDay, dueKm: dueKm,
      revision: revision + 1, category: category, leadDays: leadDays,
      reminderMinute: reminderMinute, snoozedUntilDay: civilDay(
        parseCivilDay(civilDay(localToday)).add(Duration(days: days))));
  }

  CareStatus status(DateTime localToday, int? odometer) {
    if (archived) return CareStatus.archived;
    final today = parseCivilDay(civilDay(localToday));
    final days = dueDay == null ? null : parseCivilDay(dueDay!).difference(today).inDays;
    final km = dueKm == null || odometer == null ? null : dueKm! - odometer;
    if ((days != null && days <= 0) || (km != null && km <= 0)) return CareStatus.due;
    if ((days != null && days <= leadDays) || (km != null && km <= 300)) return CareStatus.upcoming;
    if (dueKm != null && odometer == null) return CareStatus.mileageUnknown;
    return CareStatus.scheduled;
  }

  CareTask afterCompletion(DateTime localToday, int? odometer) {
    if (archived || (intervalKm != null && odometer == null)) {
      throw StateError('Atualize a quilometragem para registrar este cuidado');
    }
    return CareTask(
      id: id, vehicleId: vehicleId, title: title, revision: revision + 1,
      intervalDays: intervalDays, intervalKm: intervalKm,
      category: category, leadDays: leadDays, reminderMinute: reminderMinute,
      dueDay: intervalDays == null ? null : civilDay(
        parseCivilDay(civilDay(localToday)).add(Duration(days: intervalDays!))),
      dueKm: intervalKm == null ? null : odometer! + intervalKm!,
    );
  }

  CareTask archive() => CareTask(
    id: id, vehicleId: vehicleId, title: title, intervalDays: intervalDays,
    intervalKm: intervalKm, dueDay: dueDay, dueKm: dueKm,
    revision: revision + 1, archived: true, category: category,
    leadDays: leadDays, reminderMinute: reminderMinute,
  );

  Map<String, Object?> toJson() => {
    'id': id, 'vehicleId': vehicleId, 'title': title,
    'intervalDays': intervalDays, 'intervalKm': intervalKm,
    'dueDay': dueDay, 'dueKm': dueKm, 'revision': revision, 'archived': archived,
    'category': category, 'leadDays': leadDays, 'reminderMinute': reminderMinute,
    'snoozedUntilDay': snoozedUntilDay,
  };

  factory CareTask.fromJson(Map<String, dynamic> j) => CareTask(
    id: j['id'] as String, vehicleId: j['vehicleId'] as String,
    title: j['title'] as String, intervalDays: j['intervalDays'] as int?,
    intervalKm: j['intervalKm'] as int?, dueDay: j['dueDay'] as String?,
    dueKm: j['dueKm'] as int?, revision: j['revision'] as int,
    archived: j['archived'] as bool,
    category: j['category'] as String? ?? 'check', leadDays: j['leadDays'] as int? ?? 3,
    reminderMinute: j['reminderMinute'] as int? ?? 480,
    snoozedUntilDay: j['snoozedUntilDay'] as String?,
  );
}

/// Completion is immutable; editing a schedule never rewrites its history.
class CareRecord {
  CareRecord({
    required this.id, required this.taskId, required this.vehicleId,
    required this.title, required this.day, required this.completedAt,
    this.odometer, this.note = '',
  }) {
    parseCivilDay(day);
    if (id.isEmpty || taskId.isEmpty || vehicleId.isEmpty ||
        title.trim().isEmpty || note.length > 500 ||
        (odometer != null && (odometer! < 0 || odometer! > 9999999))) {
      throw const FormatException('Registro inválido');
    }
  }
  final String id, taskId, vehicleId, title, day, note;
  final DateTime completedAt;
  final int? odometer;
  Map<String, Object?> toJson() => {
    'id': id, 'taskId': taskId, 'vehicleId': vehicleId, 'title': title,
    'day': day, 'completedAt': completedAt.toUtc().toIso8601String(),
    'odometer': odometer, 'note': note,
  };
  factory CareRecord.fromJson(Map<String, dynamic> j) => CareRecord(
    id: j['id'] as String, taskId: j['taskId'] as String,
    vehicleId: j['vehicleId'] as String, title: j['title'] as String,
    day: j['day'] as String, completedAt: DateTime.parse(j['completedAt'] as String),
    odometer: j['odometer'] as int?, note: j['note'] as String,
  );
}

/// A routine prompt, not a manufacturer service interval. Equipment-dependent
/// checks explicitly say "if equipped"; no fluid quantity/type is inferred.
class StarterCare {
  const StarterCare(this.key,this.title,this.detail,{this.days=7,this.carOnly=false,this.motoOnly=false,this.aliases=const []});
  final String key,title,detail;
  final int days;
  final bool carOnly,motoOnly;
  final List<String> aliases;
  String id(String vehicleId)=>'basic-v1:$vehicleId:$key';
  bool applies(String kind)=>!(carOnly && kind!='car') && !(motoOnly && kind!='motorcycle');
}

const starterCare = [
  StarterCare('tires','Verificar calibragem dos pneus','Confira pressão a frio, desgaste, cortes e estepe, se equipado. Use a pressão do manual/etiqueta, não a lateral do pneu.',aliases:['Verificar pneus','Calibragem dos pneus']),
  StarterCare('oil','Verificar nível de óleo','Se houver motor a combustão, confira pelo procedimento do manual. Não complete com óleo de especificação desconhecida.',aliases:['Verificar óleo','Verificar nível de óleo do motor']),
  StarterCare('coolant','Verificar líquido de arrefecimento','Se equipado, observe o nível com o motor completamente frio. Nunca abra reservatório pressurizado quente; vazamento ou superaquecimento exige avaliação.',aliases:['Verificar água','Verificar água do radiador','Verificar água do carro','Verificar nível de líquido de arrefecimento']),
  StarterCare('lights','Verificar luzes e sinalização','Confira faróis, lanternas, setas e luzes de freio com o veículo parado.'),
  StarterCare('brakes','Observar sinais de problema nos freios','Observe alertas, ruídos ou alteração de funcionamento; procure oficina se houver anormalidade. Não desmonte o sistema.'),
  StarterCare('panel','Conferir avisos e luzes do painel','Consulte o manual quando houver aviso. Não ignore alertas de segurança.'),
  StarterCare('washer','Verificar líquido do limpador','Se equipado, confira o reservatório e o estado das palhetas.',carOnly:true,days:14,aliases:['Verificar limpador','Verificar líquido do limpador de para-brisa']),
  StarterCare('chain','Conferir estado da transmissão da moto','Se houver corrente, consulte o procedimento de inspeção e manutenção do modelo. Não ajuste com motor em funcionamento.',motoOnly:true),
];

String _careKey(String value) {
  var s=value.toLowerCase().trim();
  for(final e in const {'á':'a','à':'a','ã':'a','â':'a','é':'e','ê':'e','í':'i','ó':'o','ô':'o','õ':'o','ú':'u','ç':'c'}.entries) {
    s=s.replaceAll(e.key,e.value);
  }
  return s.replaceAll(RegExp(r'[^a-z0-9]+'),' ').trim();
}

List<StarterCare> missingStarterCare(String vehicleId,String kind,Iterable<CareTask> tasks) {
  final existing=tasks.where((t)=>t.vehicleId==vehicleId).toList();
  return starterCare.where((s)=>s.applies(kind) && !existing.any((t)=>
    t.id==s.id(vehicleId) || [s.title,...s.aliases].any((a)=>_careKey(a)==_careKey(t.title)))).toList();
}

List<CareTask> starterCareTasks(String vehicleId,String kind,Iterable<CareTask> existing,DateTime now,{Set<String>? selected}) {
  final first= parseCivilDay(civilDay(now));
  return [
    for(final s in missingStarterCare(vehicleId,kind,existing))
      if(selected==null || selected.contains(s.key))
        CareTask(id:s.id(vehicleId),vehicleId:vehicleId,title:s.title,category:'check',
          intervalDays:s.days,dueDay:civilDay(first.add(Duration(days:s.days))),leadDays:0),
  ];
}

StarterCare? starterForTask(CareTask task) {
  for(final item in starterCare) {
    if(task.id==item.id(task.vehicleId) && [item.title,...item.aliases].any((a)=>_careKey(a)==_careKey(task.title))) return item;
  }
  return null;
}
