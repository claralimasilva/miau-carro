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
