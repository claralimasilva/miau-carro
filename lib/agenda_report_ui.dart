import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'agenda_report.dart';
import 'care.dart';
import 'care_ui.dart';
import 'expenses_ui.dart' show months, displayDay, money;
import 'garage.dart';
import 'records_ui.dart';

class AgendaPage extends StatefulWidget {
  const AgendaPage({super.key,required this.garage,this.vehicleId});
  final GarageController garage;
  final String? vehicleId;
  @override State<AgendaPage> createState()=>_AgendaPageState();
}
class _AgendaPageState extends State<AgendaPage> {
  late DateTime month;
  String? selected;
  bool opening=false;
  @override void initState(){super.initState();final now=DateTime.now();month=DateTime(now.year,now.month);}
  void change(int delta){
    final next=DateTime(month.year,month.month+delta);
    if(next.year<1900 || next.year>2200) return;
    setState((){month=next;selected=null;});
  }
  Future<void> open(AgendaEntry entry) async {
    final g=widget.garage,s=g.snapshot;
    if(opening || g.busy || s==null) return;
    Vehicle? v;
    for(final item in s.vehicles){if(item.id==entry.vehicleId){v=item;break;}}
    Widget? page;
    if(entry.kind=='care' && v!=null){
      for(final task in s.careTasks){
        if(task.id==entry.id && !task.archived && task.vehicleId==v.id){page=CareCompletion(garage:g,vehicle:v,task:task);break;}
      }
    }else if(entry.kind=='document'){
      for(final record in s.records){
        if(record.id==entry.id && !record.renewed && !record.isManual && record.vehicleId==entry.vehicleId){
          page=RecordForm(garage:g,kind:'document',item:record,vehicle:v,personal:record.vehicleId==null);break;
        }
      }
    }
    if(page==null) return;
    final destination=page;
    opening=true;
    try{await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>destination));}
    finally{opening=false;}
  }
  Widget line(AgendaEntry entry,DateTime now,int? odometer){
    final overdue=(entry.day!=null && entry.day!.compareTo(civilDay(now))<=0) ||
      (entry.km!=null && odometer!=null && entry.km!<=odometer);
    return ListTile(contentPadding:EdgeInsets.zero,
      leading:Icon(entry.kind=='document'?Icons.description_outlined:Icons.build_outlined,
        color:overdue?Theme.of(context).colorScheme.error:null),
      title:Text(entry.title),subtitle:Text([
        if(entry.kind=='document') entry.vehicleId==null?'Documento pessoal':'Documento',
        if(entry.day!=null)displayDay(entry.day!),
        if(entry.km!=null)'${entry.km} km',
        if(entry.km!=null && odometer==null)'Km atual não informado',
        if(entry.snoozedUntil!=null && entry.snoozedUntil!.compareTo(civilDay(now))>0)'Aviso adiado até ${displayDay(entry.snoozedUntil!)}',
        if(overdue)'Em atenção',
      ].join(' · ')),
      onTap:widget.garage.busy?null:()=>open(entry),trailing:const Icon(Icons.chevron_right));
  }
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:widget.garage,builder:(context,_){
    final s=widget.garage.snapshot;
    if(s==null || widget.garage.loadFailed) return Scaffold(appBar:AppBar(title:const Text('Calendário')),body:const Center(child:Text('Garagem indisponível.')));
    final now=DateTime.now(),today=civilDay(now),prefix=civilDay(month).substring(0,7);
    Vehicle? v;
    for(final item in s.vehicles){if(item.id==widget.vehicleId){v=item;break;}}
    final rows=agendaEntries(s,v?.id);
    final dated=rows.where((e)=>e.day?.startsWith(prefix)==true).toList();
    final earlier=rows.where((e)=>e.day!=null && e.day!.compareTo(prefix+'-01')<0 && e.day!.compareTo(today)<0).toList();
    final mileage=rows.where((e)=>e.day==null && e.km!=null).toList();
    final counts=<String,int>{};
    for(final row in dated){counts.update(row.day!, (n)=>n+1,ifAbsent:()=>1);}
    final offset=month.weekday%7,days=DateTime(month.year,month.month+1,0).day;
    final visible=selected==null?dated:dated.where((e)=>e.day==selected).toList();
    final theme=Theme.of(context),colors=theme.colorScheme;
    final compact=MediaQuery.sizeOf(context).width<368 || MediaQuery.textScalerOf(context).scale(14)>21;
    return Scaffold(appBar:AppBar(title:const Text('Calendário')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      Text(v?.name??'Documentos pessoais',style:theme.textTheme.titleMedium),
      Row(children:[
        IconButton(tooltip:'Mês anterior',onPressed:month.year==1900&&month.month==1?null:()=>change(-1),icon:const Icon(Icons.chevron_left)),
        Expanded(child:Text('${months[month.month-1]} ${month.year}',textAlign:TextAlign.center,style:theme.textTheme.titleMedium)),
        IconButton(tooltip:'Próximo mês',onPressed:month.year==2200&&month.month==12?null:()=>change(1),icon:const Icon(Icons.chevron_right)),
      ]),
      TextButton(onPressed:(){setState((){month=DateTime(now.year,now.month);selected=null;});},child:const Text('Mês atual')),
      if (compact) const Text('Lista mensal em formato acessível.') else ...[
      Row(children:[for(final d in ['D','S','T','Q','Q','S','S'])Expanded(child:Text(d,textAlign:TextAlign.center))]),
      const SizedBox(height:4),
      for(var week=0;week<(offset+days+6)~/7;week++)
        Row(children:[
          for(var weekday=0;weekday<7;weekday++)
            Expanded(child:Builder(builder:(context){
              final day=week*7+weekday-offset+1;
              if(day<1 || day>days)return const SizedBox(height:48);
              final date=civilDay(DateTime(month.year,month.month,day)),count=counts[date]??0;
              final isSelected=selected==date;
              return Semantics(button:true,selected:isSelected,label:'${displayDay(date)}, $count compromisso(s)',
                child:InkWell(borderRadius:BorderRadius.circular(8),onTap:()=>setState(()=>selected=isSelected?null:date),
                  child:Container(constraints:const BoxConstraints(minHeight:48),padding:const EdgeInsets.symmetric(vertical:4),
                    decoration:BoxDecoration(color:isSelected?colors.primaryContainer:null,borderRadius:BorderRadius.circular(8),
                      border:date==today?Border.all(color:colors.primary):null),
                    child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                      Text('$day',style:TextStyle(fontWeight:count>0?FontWeight.bold:FontWeight.normal,color:isSelected?colors.onPrimaryContainer:null)),
                      if(count>0)Icon(Icons.circle,size:6,color:isSelected?colors.onPrimaryContainer:colors.primary),
                    ]))));
            })),
        ]),
      ],
      const Divider(),
      Text(selected==null?'Vencimentos do mês':'Dia ${displayDay(selected!)}',style:theme.textTheme.titleLarge),
      if(selected!=null) TextButton(onPressed:()=>setState(()=>selected=null),child:const Text('Mostrar mês inteiro')),
      if(visible.isEmpty)const Text('Nenhum vencimento por data neste período.'),
      for(final e in visible)line(e,now,v?.odometer),
      if(earlier.isNotEmpty)...[
        const Divider(),ExpansionTile(tilePadding:EdgeInsets.zero,title:Text('Vencimentos anteriores (${earlier.length})'),
          children:[for(final e in earlier)line(e,now,v?.odometer)]),
      ],
      if(mileage.isNotEmpty)...[
        const Divider(),Text('Somente por quilometragem',style:theme.textTheme.titleMedium),
        const Text('Sem uma data prevista. O aviso usa o último km registrado.'),
        for(final e in mileage)line(e,now,v?.odometer),
      ],
    ])));
  });
}

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key,required this.garage,required this.vehicleId});
  final GarageController garage;
  final String vehicleId;
  @override State<ReportsPage> createState()=>_ReportsPageState();
}
class _ReportsPageState extends State<ReportsPage> {
  String period=DateTime.now().year.toString();
  bool busy=false;
  String? message;
  static const channel=MethodChannel('br.com.miau.carro/reports');
  Future<void> export(VehicleReport report,bool pdf)async{
    if(busy)return;
    if(report.rows.length>2000){setState(()=>message='Há mais de 2.000 registros. Selecione um ano menor para exportar.');return;}
    setState((){busy=true;message=null;});
    try{
      final bytes=pdf?await channel.invokeMethod<Uint8List>('pdf',{
        'title':'Miau Carro — ${report.vehicle.name}',
        'subtitle':'${report.period.isEmpty?'Todo o histórico':report.period} · ${report.rows.length} registro(s) · Total de gastos: ${money(report.totalCents)}',
        'rows':[for(final row in report.rows)'${displayDay(row.day)}  ·  ${row.kind}  ·  ${row.title}\n${row.detail}${row.cents==null?'':'  ·  ${money(row.cents!)}'}'],
      }):Uint8List.fromList(report.csvBytes());
      if(bytes==null || bytes.isEmpty || bytes.length>16*1024*1024)throw StateError('Arquivo indisponível');
      if(!mounted)return;
      final path=await FilePicker.platform.saveFile(dialogTitle:'Salvar relatório ${pdf?'PDF':'CSV'}',
        fileName:'miau-carro-relatorio-${report.period.isEmpty?'historico':report.period}.${pdf?'pdf':'csv'}',bytes:bytes);
      if(mounted)setState(()=>message=path==null?'Exportação cancelada.':'Relatório salvo.');
    }catch(_){if(mounted)setState(()=>message='Não foi possível exportar. Os dados da garagem foram preservados.');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:widget.garage,builder:(context,_){
    final s=widget.garage.snapshot;
    if(s==null || widget.garage.loadFailed || !s.vehicles.any((v)=>v.id==widget.vehicleId))return Scaffold(appBar:AppBar(title:const Text('Relatórios')),body:const Center(child:Text('Veículo indisponível.')));
    final report=VehicleReport(s,widget.vehicleId,period);
    final years={DateTime.now().year.toString(),if(period.isNotEmpty)period,
      ...s.expenses.where((e)=>e.vehicleId==widget.vehicleId).map((e)=>e.day.substring(0,4)),
      ...s.careHistory.where((e)=>e.vehicleId==widget.vehicleId).map((e)=>e.day.substring(0,4)),
      ...s.records.where((e)=>e.vehicleId==widget.vehicleId && !e.isManual && e.kind!='document').map((e)=>e.day.substring(0,4)),
    }.toList()..sort((a,b)=>b.compareTo(a));
    return PopScope(canPop:!busy,child:Scaffold(appBar:AppBar(title:const Text('Relatórios')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      Text(report.vehicle.name,style:Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(initialValue:period,isExpanded:true,decoration:const InputDecoration(labelText:'Período',border:OutlineInputBorder()),
        items:[const DropdownMenuItem(value:'',child:Text('Todo o histórico')),for(final year in years)DropdownMenuItem(value:year,child:Text(year))],
        onChanged:busy?null:(v){if(v!=null)setState(()=>period=v);}),
      const SizedBox(height:16),
      Text('Total de gastos registrados',style:Theme.of(context).textTheme.titleMedium),
      Text(money(report.totalCents),style:Theme.of(context).textTheme.headlineMedium),
      Text('${report.rows.length} registro(s) de gastos e histórico'),
      const SizedBox(height:8),
      const Text('Inclui cuidados realizados, reparos, problemas, viagens e despesas. Valores do diário não são somados novamente. Não exporta documentos, manuais, anexos ou notas privadas. PDF e CSV não são criptografados.'),
      const SizedBox(height:12),
      FilledButton.icon(onPressed:busy||widget.garage.busy?null:()=>export(report,true),icon:const Icon(Icons.picture_as_pdf_outlined),label:const Text('Exportar PDF')),
      OutlinedButton.icon(onPressed:busy||widget.garage.busy?null:()=>export(report,false),icon:const Icon(Icons.table_chart_outlined),label:const Text('Exportar CSV')),
      if(busy)const LinearProgressIndicator(),
      if(message!=null)Text(message!),
      const Divider(),
      Text('Prévia',style:Theme.of(context).textTheme.titleLarge),
      if(report.rows.isEmpty)const Text('Nenhum registro neste período.'),
      for(final row in report.rows.take(10))ListTile(contentPadding:EdgeInsets.zero,title:Text(row.title),subtitle:Text([displayDay(row.day),row.kind,if(row.cents!=null)money(row.cents!)].join(' · '))),
      if(report.rows.length>10)Text('Mostrando 10 de ${report.rows.length}; a exportação inclui todos os registros do período.'),
    ])))));
  });
}

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Ajuda e novidades')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
    Text('Como usar',style:Theme.of(context).textTheme.titleLarge),
    for(final entry in const [
      ['Garagem e quilometragem','Cadastre o veículo e mantenha o km atualizado. A atualização é manual ou feita ao registrar um abastecimento de hoje.'],
      ['Cuidados e calendário','Informe intervalos conforme o manual. O calendário mostra vencimentos por data e separa os cuidados que dependem apenas do km. Adiar não registra realização.'],
      ['Gastos','Registre o abastecimento e se completou o tanque. O consumo usa ciclos completos válidos; marque a lacuna quando houver abastecimentos não registrados.'],
      ['Manuais','Importe o PDF correto da versão do veículo; busca interna requer Android 15+. PDFs digitalizados podem precisar de um leitor externo.'],
      ['Backup e conta','Guarde a senha exclusiva do backup. Limites: 24 MiB local, 6 MiB nuvem. Conta opcional; documentos e manuais não entram na garagem compartilhada.'],
      ['Sincronização','Receba a primeira versão e habilite por veículo. Alterações locais ficam preservadas; conflitos exigem escolha. Operações iniciadas podem terminar ao ir para segundo plano enquanto o Android mantém o processo ativo. Não há garantia com o app encerrado.'],
      ['Notificações','Permita os canais nos ajustes Android. Economia de bateria e encerramento forçado podem atrasar ou impedir avisos.'],
    ])ExpansionTile(tilePadding:EdgeInsets.zero,title:Text(entry[0]),children:[Padding(padding:const EdgeInsets.only(bottom:12),child:Text(entry[1]))]),
    const Divider(),
    Text('Novidades — Batch 7',style:Theme.of(context).textTheme.titleLarge),
    const Text('Calendário, relatórios PDF/CSV, melhorias de confiabilidade e revisão dos fluxos de backup, notificações e sincronização.'),
    const SizedBox(height:12),
    const Text('Desenvolvido por: Clara Cavalcante'),
  ])));
}
