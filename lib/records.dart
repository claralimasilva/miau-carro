import 'care.dart';

const recordKinds = <String, String>{
  'document': 'Documentos', 'issue': 'Problemas', 'repair': 'Reparos', 'trip': 'Viagens',
};
const documentKinds = <String, String>{
  'ipva': 'IPVA', 'license': 'Licenciamento', 'insurance': 'Seguro',
  'cnh': 'CNH', 'other': 'Outro documento',
};
const issueStates = <String, String>{
  'open': 'Pendente', 'checking': 'Em avaliação', 'resolved': 'Resolvido',
};
const checklistStates = <String, String>{
  'pending': 'Pendente', 'ok': 'Conferido', 'problem': 'Problema', 'na': 'Não se aplica',
};

class RecordAttachment {
  RecordAttachment({required this.id, required this.name, required this.mime, required this.bytes}) {
    if (!RegExp(r'^[a-f0-9]{32}\.(pdf|jpg|png|webp)$').hasMatch(id) ||
        !const ['application/pdf', 'image/jpeg', 'image/png', 'image/webp'].contains(mime) ||
        name.trim().isEmpty || name.length > 120 || bytes < 1 || bytes > 10 * 1024 * 1024 ||
        !id.endsWith(switch (mime) {
          'application/pdf' => '.pdf', 'image/jpeg' => '.jpg', 'image/png' => '.png', _ => '.webp',
        })) {
      throw const FormatException('Anexo inválido');
    }
  }
  final String id, name, mime;
  final int bytes;
  Map<String, Object?> toJson() => {'id': id, 'name': name, 'mime': mime, 'bytes': bytes};
  factory RecordAttachment.fromJson(Map<String, dynamic> j) => RecordAttachment(
    id: j['id'] as String, name: j['name'] as String, mime: j['mime'] as String, bytes: j['bytes'] as int);
}

class TripCheck {
  TripCheck({required this.id, required this.label, this.state = 'pending'}) {
    if (id.isEmpty || label.trim().isEmpty || label.length > 120 ||
        !checklistStates.containsKey(state)) {
      throw const FormatException('Item inválido');
    }
  }
  final String id, label, state;
  TripCheck withState(String value) => TripCheck(id: id, label: label, state: value);
  Map<String, Object?> toJson() => {'id': id, 'label': label, 'state': state};
  factory TripCheck.fromJson(Map<String, dynamic> j) => TripCheck(
    id: j['id'] as String, label: j['label'] as String, state: j['state'] as String);
}

List<TripCheck> defaultTripChecks({required bool motorcycle}) => [
  TripCheck(id: 'tires', label: 'Pneus e calibragem'),
  TripCheck(id: 'oil', label: 'Nível de óleo conforme o manual'),
  TripCheck(id: 'coolant', label: 'Líquido de arrefecimento, se aplicável (motor frio)'),
  TripCheck(id: 'lights', label: 'Faróis, setas e luzes'),
  TripCheck(id: 'brakes', label: 'Freios: condições e funcionamento'),
  if (!motorcycle) ...[
    TripCheck(id: 'wipers', label: 'Limpadores e líquido do para-brisa'),
    TripCheck(id: 'spare', label: 'Estepe ou kit de reparo, se aplicável'),
  ] else TripCheck(id: 'chain', label: 'Corrente ou transmissão final, conforme o manual'),
  TripCheck(id: 'documents', label: 'Documentos do condutor e veículo'),
  TripCheck(id: 'fuel', label: 'Combustível e planejamento de paradas'),
  TripCheck(id: 'assistance', label: 'Contatos de assistência e itens de emergência'),
];

const manualDocumentKinds = {'manual', 'manual-note'};

List<TripCheck> emergencyTripChecks({required bool motorcycle}) => [
  TripCheck(id: 'safe', label: 'Planejar como parar em segurança e chamar assistência'),
  TripCheck(id: 'contact', label: 'Contatos da seguradora, guincho e assistência'),
  TripCheck(id: 'documents', label: 'Documentos e contato de emergência acessíveis'),
  TripCheck(id: 'phone', label: 'Celular carregado e cabo ou carregador'),
  TripCheck(id: 'visibility', label: 'Itens de sinalização e visibilidade exigidos ou adequados'),
  TripCheck(id: 'repair', label: motorcycle ? 'Kit de reparo adequado à motocicleta' : 'Estepe ou kit de reparo conforme o manual'),
  TripCheck(id: 'route', label: 'Compartilhar rota e pontos de parada com pessoa de confiança'),
];

class VehicleRecord {
  VehicleRecord({
    required this.id, required this.kind, required this.title, required this.day,
    this.vehicleId, this.revision = 0, this.notes = '', this.documentKind,
    this.renewed = false, this.leadDays = 15, this.reminderMinute = 480,
    this.status = 'open', this.workshop = '', this.parts = '', this.odometer,
    this.costCents, List<RecordAttachment> attachments = const [],
    List<TripCheck> checks = const [],
  }) : attachments = List.unmodifiable(attachments), checks = List.unmodifiable(checks) {
    parseCivilDay(day);
    if (id.isEmpty || !recordKinds.containsKey(kind) || title.trim().isEmpty ||
        title.length > 120 || notes.length > 2000 || revision < 0 ||
        workshop.length > 120 || parts.length > 1000 ||
        (odometer != null && (odometer! < 0 || odometer! > 9999999)) ||
        (costCents != null && (costCents! < 1 || costCents! > 999999999)) ||
        attachments.length > 5 || attachments.map((a) => a.id).toSet().length != attachments.length ||
        checks.length > 40 || checks.map((c) => c.id).toSet().length != checks.length ||
        (vehicleId != null && vehicleId!.isEmpty)) {
      throw const FormatException('Registro inválido');
    }
    if (kind == 'document') {
      if ((!documentKinds.containsKey(documentKind) && !manualDocumentKinds.contains(documentKind)) || (documentKind == 'cnh') != (vehicleId == null) ||
          leadDays < 0 || leadDays > 90 || reminderMinute < 0 || reminderMinute > 1439) {
        throw const FormatException('Documento inválido');
      }
      if (manualDocumentKinds.contains(documentKind) &&
          (!renewed || vehicleId == null ||
            (documentKind == 'manual' ? attachments.length != 1 || attachments.single.mime != 'application/pdf' : attachments.isNotEmpty || notes.trim().isEmpty))) {
        throw const FormatException('Manual ou anotação inválida');
      }
    } else if (vehicleId == null || documentKind != null || renewed) {
      throw const FormatException('Vínculo inválido');
    }
    if (!issueStates.containsKey(status) || (kind != 'issue' && status != 'open') ||
        (kind != 'repair' && (workshop.isNotEmpty || parts.isNotEmpty || costCents != null)) ||
        (!['repair', 'issue'].contains(kind) && odometer != null) ||
        (kind == 'trip' ? checks.isEmpty || attachments.isNotEmpty : checks.isNotEmpty)) {
      throw const FormatException('Campos incompatíveis');
    }
  }
  final String id, kind, title, day, notes, status, workshop, parts;
  final String? vehicleId, documentKind;
  final int revision, leadDays, reminderMinute;
  final int? odometer, costCents;
  final bool renewed;
  final List<RecordAttachment> attachments;
  final List<TripCheck> checks;

  bool get isManual => kind == 'document' && manualDocumentKinds.contains(documentKind);
  int daysUntil(DateTime now) => parseCivilDay(day).difference(parseCivilDay(civilDay(now))).inDays;
  bool needsAttention(DateTime now) => kind == 'document' && !isManual && !renewed && daysUntil(now) <= leadDays;
  VehicleRecord withChecks(List<TripCheck> items) => VehicleRecord(
    id: id, kind: kind, title: title, day: day, vehicleId: vehicleId,
    revision: revision + 1, notes: notes, checks: items);
  Map<String, Object?> toJson() => {
    'id': id, 'kind': kind, 'title': title, 'day': day, 'vehicleId': vehicleId,
    'revision': revision, 'notes': notes, 'documentKind': documentKind, 'renewed': renewed,
    'leadDays': leadDays, 'reminderMinute': reminderMinute, 'status': status,
    'workshop': workshop, 'parts': parts, 'odometer': odometer, 'costCents': costCents,
    'attachments': attachments.map((a) => a.toJson()).toList(),
    'checks': checks.map((c) => c.toJson()).toList(),
  };
  factory VehicleRecord.fromJson(Map<String, dynamic> j) => VehicleRecord(
    id: j['id'] as String, kind: j['kind'] as String, title: j['title'] as String,
    day: j['day'] as String, vehicleId: j['vehicleId'] as String?,
    revision: j['revision'] as int, notes: j['notes'] as String,
    documentKind: j['documentKind'] as String?, renewed: j['renewed'] as bool,
    leadDays: j['leadDays'] as int, reminderMinute: j['reminderMinute'] as int,
    status: j['status'] as String, workshop: j['workshop'] as String,
    parts: j['parts'] as String, odometer: j['odometer'] as int?, costCents: j['costCents'] as int?,
    attachments: (j['attachments'] as List).map((a) => RecordAttachment.fromJson(a as Map<String, dynamic>)).toList(),
    checks: (j['checks'] as List).map((c) => TripCheck.fromJson(c as Map<String, dynamic>)).toList());
}
