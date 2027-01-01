import 'dart:convert';
import 'expenses.dart';
import 'garage.dart';

class AgendaEntry {
  const AgendaEntry(this.id,this.title,this.kind,this.day,{this.vehicleId,this.km,this.snoozedUntil});
  final String id,title,kind;
  final String? day,vehicleId,snoozedUntil;
  final int? km;
}

List<AgendaEntry> agendaEntries(GarageSnapshot s,String? vehicleId) {
  final rows=<AgendaEntry>[
    for(final t in s.careTasks)
      if(!t.archived && t.vehicleId==vehicleId)
        AgendaEntry(t.id,t.title,'care',t.dueDay,vehicleId:t.vehicleId,km:t.dueKm,snoozedUntil:t.snoozedUntilDay),
    for(final d in s.records)
      if(d.kind=='document' && !d.renewed && !d.isManual && (d.vehicleId==null || d.vehicleId==vehicleId))
        AgendaEntry(d.id,d.title,'document',d.day,vehicleId:d.vehicleId),
  ];
  rows.sort((a,b){
    final byDay=(a.day??'9999').compareTo(b.day??'9999');
    return byDay!=0?byDay:a.title.compareTo(b.title);
  });
  return rows;
}

class ReportRow {
  const ReportRow(this.day,this.kind,this.title,this.detail,{this.cents});
  final String day,kind,title,detail;
  final int? cents;
}

class VehicleReport {
  VehicleReport(GarageSnapshot s,String vehicleId,String period)
    : vehicle=s.vehicles.firstWhere((v)=>v.id==vehicleId),period=period,
      rows=List.unmodifiable(_rows(s,vehicleId,period));
  final Vehicle vehicle;
  final String period;
  final List<ReportRow> rows;
  int get totalCents=>rows.fold<int>(0,(sum,row)=>sum+(row.cents??0));
  static List<ReportRow> _rows(GarageSnapshot s,String id,String period) {
    bool include(String day)=>day.startsWith(period);
    final rows=<ReportRow>[
      for(final e in s.expenses)
        if(e.vehicleId==id && include(e.day))
          ReportRow(e.day,'Gasto',expenseCategories[e.category]??e.category,
            e.isFuel?'${fuelTypes[e.fuelType]} · ${decimalUnits(e.milliliters!,3)} L · ${e.odometer} km':'Despesa registrada',cents:e.cents),
      for(final h in s.careHistory)
        if(h.vehicleId==id && include(h.day))
          ReportRow(h.day,'Cuidado realizado',h.title,h.odometer==null?'Sem km informado':'${h.odometer} km'),
      for(final item in s.records)
        if(item.vehicleId==id && !item.isManual && item.kind!='document' && include(item.day))
          ReportRow(item.day, switch(item.kind){'repair'=>'Reparo','issue'=>'Problema',_=>'Viagem'},item.title,
            item.kind=='repair'?'Valor do diário não somado aos gastos':item.kind=='issue'?'Situação registrada: ${item.status}':'Checklist registrado'),
    ];
    rows.sort((a,b){final d=b.day.compareTo(a.day);return d!=0?d:a.title.compareTo(b.title);});
    return rows;
  }
  // Prevent spreadsheet formula execution for untrusted strings. Currency
  // is generated from non-negative integer cents, not user-entered formulas.
  static String csvCell(String value) {
    final trimmed=value.trimLeft();
    final safe=RegExp(r'^[=+\-@\t\r\n]').hasMatch(trimmed) || RegExp(r'^[\t\r\n]').hasMatch(value) ? "'$value":value;
    return '"${safe.replaceAll('"','""')}"';
  }
  String csv() {
    final out=StringBuffer('\uFEFFData;Tipo;Título;Detalhe;Gasto (R\$)\r\n');
    for(final row in rows) {
      out.write([row.day,row.kind,row.title,row.detail,row.cents==null?'':decimalUnits(row.cents!,2)].map(csvCell).join(';'));
      out.write('\r\n');
    }
    return out.toString();
  }
  List<int> csvBytes()=>utf8.encode(csv());
}
