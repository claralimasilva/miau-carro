import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'care.dart';
import 'care_ui.dart';
import 'expenses.dart';
import 'expenses_ui.dart' show money;
import 'garage.dart';
import 'records.dart';
import 'records_ui.dart';
import 'vehicle_research.dart';
import 'manual_catalog.dart';

const manualTopics = <String>['Revisão', 'Óleo', 'Arrefecimento', 'Pneus', 'Freios',
  'Transmissão', 'Luzes do painel', 'Bateria', 'Especificações'];

class ManualPdf {
  static const channel = MethodChannel('br.com.miau.carro/manual');
  static Future<bool> supported() async => RecordFilesBridge.supported &&
    (await channel.invokeMethod<bool>('supported') ?? false);
  static Future<Map<String,dynamic>> search(String id, String query, int start) async {
    final data = await channel.invokeMapMethod<String,dynamic>('search', {'id':id,'query':query,'start':start});
    if (data == null) throw StateError('Leitor indisponível');
    return data;
  }
  static Future<void> cancel() async {
    try { await channel.invokeMethod<void>('cancel'); } catch (_) { /* reader closed */ }
  }
}

VehicleRecord manualRecord(String vehicleId, String title, RecordAttachment pdf, {String notes = ''}) =>
  VehicleRecord(id: const Uuid().v4(), kind: 'document', documentKind: 'manual',
    vehicleId: vehicleId, title: title.trim(), day: civilDay(DateTime.now()),
    renewed: true, notes: notes.trim(), attachments: [pdf]);

VehicleRecord manualNote(String vehicleId, String title, String notes) =>
  VehicleRecord(id: const Uuid().v4(), kind: 'document', documentKind: 'manual-note',
    vehicleId: vehicleId, title: title.trim(), day: civilDay(DateTime.now()),
    renewed: true, notes: notes.trim());

class ManualPage extends StatefulWidget {
  const ManualPage({super.key, required this.garage, required this.vehicleId});
  final GarageController garage;
  final String vehicleId;
  @override State<ManualPage> createState() => _ManualPageState();
}

class _ManualPageState extends State<ManualPage> {
  bool busy = false;
  bool downloading = false;
  String? error;
  GarageController get garage => widget.garage;
  Future<void> act(Future<void> Function() action) async {
    if (busy || garage.busy) return;
    setState(() { busy = true; error = null; });
    try { await action(); }
    catch (_) {
      if (mounted) setState(() => error = 'Não foi possível concluir. Os registros anteriores foram preservados.');
    } finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> importPdf(Vehicle vehicle) => act(() async {
    final file = await RecordFilesBridge.pick(pdfOnly: true);
    if (file == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
      ManualEntryForm(garage: garage, vehicleId: vehicle.id, pdf: file)));
  });
  Future<void> note(Vehicle vehicle, {VehicleRecord? item}) => act(() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
      ManualEntryForm(garage: garage, vehicleId: vehicle.id, item: item)));
  });
  Future<void> consultPdf(Vehicle vehicle, VehicleRecord item) => act(() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
      ManualSearchPage(garage: garage, vehicleId: vehicle.id, manual: item)));
  });
  Future<void> openPdf(VehicleRecord item) => act(() async {
    await RecordFilesBridge.open(item.attachments.single);
  });
  bool stillCurrent(Vehicle expected) {
    final snapshot=garage.snapshot;
    return snapshot!=null && !garage.loadFailed && snapshot.vehicles.any((v)=>
      v.id==expected.id && v.kind==expected.kind && v.make==expected.make &&
      v.model==expected.model && v.year==expected.year && v.transmission==expected.transmission);
  }
  Future<void> downloadManual(Vehicle v,ManualSource source) => act(() async {
    if(!source.sameModel(v) || !stillCurrent(v)) return;
    if(!source.exactYear(v)){
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        scrollable:true,title:const Text('Abrir outra edição?'),
        content:Text('O PDF é da edição ${source.edition}; o ano do veículo é ${v.year??"não informado"}. Confira se corresponde ao seu veículo antes de consultar especificações.'),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Baixar e abrir PDF')),
        ],
      ));
      if(!mounted || yes!=true || !stillCurrent(v))return;
    }
    final id=source.recordId(v.id);
    final existing=garage.snapshot!.records.where((r)=>r.id==id && r.vehicleId==v.id && r.documentKind=='manual');
    if(existing.isNotEmpty){
      await RecordFilesBridge.open(existing.first.attachments.single);
      return;
    }
    setState(()=>downloading=true);
    try {
      final file=await RecordFilesBridge.downloadPdf(source.url,'${source.title}.pdf');
      if(!mounted || !stillCurrent(v))return;
      final item=source.record(v,file);
      await garage.saveRecord(item);
      if(!mounted || !stillCurrent(v))return;
      try{await RecordFilesBridge.open(file);}
      catch(_){if(mounted)setState(()=>error='O manual foi salvo. Toque nele para tentar abrir em um visualizador PDF.');}
    } catch (_) {
      if(mounted)setState(()=>error='Não foi possível baixar ou salvar o PDF. Confira a conexão ou importe uma cópia de até 10 MiB.');
    } finally {if(mounted)setState(()=>downloading=false);}
  });
  Future<void> remove(VehicleRecord item) => act(() async {
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      scrollable: true, title: Text(item.documentKind == 'manual' ? 'Remover manual?' : 'Excluir anotação?'),
      content: const Text('A referência será removida da garagem. Lembretes já criados permanecem. A cópia original fora do Miau Carro não será alterada.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remover')),
      ]));
    if (!mounted || yes != true) return;
    await garage.removeRecord(item.id, item.revision);
  });
  Future<void> createCare(Vehicle vehicle, [String? title]) => act(() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
      CareForm(garage: garage, vehicle: vehicle, initialTitle: title)));
  });
  Future<void> emergency(Vehicle vehicle) => act(() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
      RecordForm(garage: garage, kind: 'trip', vehicle: vehicle, emergency: true)));
  });
  @override Widget build(BuildContext context) => ListenableBuilder(listenable: garage, builder: (context, _) {
    final snapshot = garage.snapshot;
    final vehicles = snapshot?.vehicles.where((v) => v.id == widget.vehicleId);
    final vehicle = vehicles == null || vehicles.isEmpty ? null : vehicles.first;
    if (vehicle == null || snapshot == null || garage.loadFailed) {
      return Scaffold(appBar: AppBar(title: const Text('Manual e ferramentas')), body: const Center(child: Text('Veículo indisponível.')));
    }
    final items = snapshot.records.where((r) => r.isManual && r.vehicleId == vehicle.id).toList()
      ..sort((a,b) => b.day.compareTo(a.day));
    final manuals = items.where((r) => r.documentKind == 'manual');
    final notes = items.where((r) => r.documentKind == 'manual-note');
    final catalog=manualsFor(vehicle);
    final sources=catalog.where((source)=>!manuals.any((r)=>r.id==source.recordId(vehicle.id))).toList();
    final disabled = busy || garage.busy;
    return PopScope(canPop: !busy, child: Scaffold(
      appBar: AppBar(title: const Text('Manual e ferramentas')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        Text(vehicle.name, style: Theme.of(context).textTheme.headlineSmall),
        Text([vehicle.make, vehicle.model, if (vehicle.year != null) '${vehicle.year}', vehicle.transmission].where((x) => x.isNotEmpty).join(' · ')),
        const SizedBox(height: 16),
        Text('Manuais do veículo', style: Theme.of(context).textTheme.titleLarge),
        const Text('Toque em um manual salvo para abrir o PDF. Os arquivos ficam privados e disponíveis offline.'),
        if(downloading) ...[
          const SizedBox(height:8),
          const LinearProgressIndicator(semanticsLabel:'Baixando manual'),
          const Text('Baixando PDF oficial…'),
        ],
        if(error!=null) Padding(padding:const EdgeInsets.only(top:8),child:Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
        if (manuals.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Nenhum manual salvo.')),
        for (final item in manuals) Card(child: ListTile(
          leading: const Icon(Icons.menu_book_outlined),
          title: Text(item.title), subtitle: Text(item.attachments.single.name),
          onTap: disabled ? null : () => openPdf(item),
          trailing: PopupMenuButton<String>(enabled: !disabled, tooltip: 'Opções do manual',
            itemBuilder: (_) => const [PopupMenuItem(value:'search',child:Text('Pesquisar no PDF')),PopupMenuItem(value:'edit',child:Text('Editar identificação')),PopupMenuItem(value:'delete',child:Text('Remover manual'))],
            onSelected: (v) { if (v == 'search') { consultPdf(vehicle,item); } else if (v == 'edit') { note(vehicle,item:item); } else { remove(item); } }),
        )),
        const SizedBox(height:12),
        if(sources.isNotEmpty) ...[
          Text('PDFs oficiais disponíveis',style:Theme.of(context).textTheme.titleMedium),
          if(!catalog.any((source)=>source.exactYear(vehicle)))
            const Text('Não há edição do ano cadastrado no catálogo. Você pode consultar outra edição do mesmo modelo.'),
          for(final source in sources) Card(child:ListTile(
            leading:const Icon(Icons.picture_as_pdf_outlined),
            title:Text(source.title),
            subtitle:Text(source.exactYear(vehicle)?'Baixar e abrir PDF':'Outra edição · confira antes de usar'),
            trailing:const Icon(Icons.download_outlined),
            onTap:disabled || !RecordFilesBridge.supported?null:()=>downloadManual(vehicle,source),
          )),
        ] else if(manuals.isEmpty)
          const Text('Ainda não temos um PDF oficial para este modelo no catálogo. Importe uma cópia do manual.'),
        const SizedBox(height:8),
        OutlinedButton.icon(onPressed: disabled || !RecordFilesBridge.supported ? null : () => importPdf(vehicle),
          icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('Importar manual PDF')),
        const SizedBox(height:8),
        TextButton.icon(onPressed:disabled?null:()=>act(()async{
          await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>VehicleResearchPage(vehicle:vehicle)));
        }),icon:const Icon(Icons.search),label:const Text('Pesquisar informações do veículo')),
        const SizedBox(height: 20),
        Text('Especificações e anotações', style: Theme.of(context).textTheme.titleLarge),
        const Text('Registre valores e unidades exatamente como no manual, com a página e a versão. Não são recomendações automáticas.'),
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: disabled ? null : () => note(vehicle), icon: const Icon(Icons.add), label: const Text('Anotar especificação')),
        if (notes.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Nenhuma anotação salva.')),
        for (final item in notes) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(item.title, style: Theme.of(context).textTheme.titleMedium)),
            PopupMenuButton<String>(enabled: !disabled, tooltip:'Opções da anotação',
              itemBuilder: (_) => const [PopupMenuItem(value:'edit',child:Text('Editar')), PopupMenuItem(value:'delete',child:Text('Excluir'))],
              onSelected: (v) { if (v == 'edit') { note(vehicle,item:item); } else { remove(item); } }),
          ]),
          Text(item.notes),
          TextButton(onPressed: disabled ? null : () => createCare(vehicle,item.title.length > 100 ? item.title.substring(0,100) : item.title), child: const Text('Criar lembrete')),
        ]))),
        const SizedBox(height: 20),
        Text('Manutenção avançada', style: Theme.of(context).textTheme.titleLarge),
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.build_outlined),
          title: const Text('Planejar revisão'), subtitle: const Text('Intervalo e vencimento por data ou km'),
          onTap: disabled ? null : () => createCare(vehicle)),
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.receipt_long_outlined),
          title: const Text('Custo registrado do veículo'), subtitle: const Text('Total, ano e despesas por categoria'),
          onTap: disabled ? null : () => act(() async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VehicleCostsPage(garage: garage, vehicleId: vehicle.id)));
          })),
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.health_and_safety_outlined),
          title: const Text('Checklist de emergência'), subtitle: const Text('Preparação, assistência e sinalização'),
          onTap: disabled ? null : () => emergency(vehicle)),
        if (busy && !downloading) const LinearProgressIndicator(),
      ])),
    ));
  });
}

class ManualEntryForm extends StatefulWidget {
  const ManualEntryForm({super.key, required this.garage, required this.vehicleId,
    this.pdf, this.item, this.initialTitle, this.initialNotes});
  final GarageController garage;
  final String vehicleId;
  final RecordAttachment? pdf;
  final VehicleRecord? item;
  final String? initialTitle, initialNotes;
  @override State<ManualEntryForm> createState() => _ManualEntryFormState();
}
class _ManualEntryFormState extends State<ManualEntryForm> {
  final form = GlobalKey<FormState>();
  late final TextEditingController title, notes;
  bool saving = false;
  String? error;
  bool get isPdf => widget.pdf != null || widget.item?.documentKind == 'manual';
  @override void initState() {
    super.initState();
    title = TextEditingController(text: widget.item?.title ?? widget.initialTitle ?? widget.pdf?.name.replaceFirst(RegExp(r'\.pdf$',caseSensitive:false),''));
    notes = TextEditingController(text: widget.item?.notes ?? widget.initialNotes);
  }
  @override void dispose() { title.dispose(); notes.dispose(); super.dispose(); }
  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() { saving = true; error = null; });
    try {
      final item = widget.item;
      final record = item != null ? VehicleRecord(id:item.id, kind:'document', documentKind:item.documentKind,
        title:title.text.trim(), notes:notes.text.trim(), day:item.day, vehicleId:widget.vehicleId,
        renewed:true, attachments:item.attachments, revision:item.revision+1)
        : isPdf ? manualRecord(widget.vehicleId,title.text,widget.pdf!,notes:notes.text)
        : manualNote(widget.vehicleId,title.text,notes.text);
      await widget.garage.saveRecord(record,expectedRevision:item?.revision);
      if (mounted) {
        setState(() => saving = false);
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) setState(() { saving = false; error = 'Não foi possível salvar. Seus campos foram preservados.'; });
    }
  }
  @override Widget build(BuildContext context) => PopScope(canPop:!saving, child: Scaffold(
    appBar: AppBar(title:Text(isPdf?'Identificar manual':'Anotar especificação')),
    body: SafeArea(child: Form(key:form, child: ListView(padding:const EdgeInsets.all(16),children:[
      if (isPdf) Text((widget.pdf ?? widget.item!.attachments.single).name),
      const SizedBox(height:12),
      TextFormField(controller:title, enabled:!saving, maxLength:120,
        decoration:InputDecoration(labelText:isPdf?'Nome e versão do manual':'Assunto',border:const OutlineInputBorder()),
        validator:(v)=>(v??'').trim().isEmpty?'Informe um título':null),
      const SizedBox(height:12),
      TextFormField(controller:notes,enabled:!saving,maxLength:2000,minLines:4,maxLines:8,
        decoration:InputDecoration(labelText:isPdf?'Modelo, edição e origem (opcional)':'Valor, unidade, manual e página',border:const OutlineInputBorder()),
        validator:(v)=>!isPdf && (v??'').trim().isEmpty?'Informe a anotação':null),
      const Text('Confira a informação na edição correta do manual. Não use uma especificação de outro veículo.'),
      if (error!=null) Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      const SizedBox(height:12),
      FilledButton(onPressed:saving?null:save,child:Text(saving?'Salvando…':'Salvar')),
    ]))),
  ));
}

class ManualSearchPage extends StatefulWidget {
  const ManualSearchPage({super.key,required this.garage,required this.vehicleId,required this.manual});
  final GarageController garage;
  final String vehicleId;
  final VehicleRecord manual;
  @override State<ManualSearchPage> createState()=>_ManualSearchPageState();
}
class _ManualSearchPageState extends State<ManualSearchPage> {
  final query=TextEditingController();
  bool? supported;
  bool busy=false;
  int generation=0,next=0,total=0,textPages=0;
  String? searched,error;
  List<Map<String,dynamic>> hits=[];
  @override void initState() { super.initState(); check(); }
  Future<void> check() async {
    try { final value=await ManualPdf.supported(); if(mounted) setState(()=>supported=value); }
    catch (_) { if(mounted) setState(()=>supported=false); }
  }
  @override void dispose() { generation++; if(busy) { unawaited(ManualPdf.cancel()); } query.dispose(); super.dispose(); }
  Future<void> openOriginal() async {
    try { await RecordFilesBridge.open(widget.manual.attachments.single); }
    catch (_) { if(mounted) setState(()=>error='Não foi possível abrir o PDF original.'); }
  }
  Future<void> stop() async {
    generation++;
    await ManualPdf.cancel();
    if(mounted) setState(()=>busy=false);
  }
  Future<void> scan({bool restart=true}) async {
    if (busy || supported!=true) return;
    final term=query.text.trim();
    if(term.length<2 || term.length>100) { setState(()=>error='Digite entre 2 e 100 caracteres.'); return; }
    final run=++generation;
    setState(() {
      busy=true; error=null;
      if(restart || searched!=term) { hits=[]; next=0; total=0; textPages=0; searched=term; }
    });
    try {
      // Bounded groups; the user can continue without rescanning previous pages.
      for(var i=0;i<4;i++) {
        final data=await ManualPdf.search(widget.manual.attachments.single.id,term,next);
        if(!mounted || run!=generation) return;
        final end=data['next'] as int, count=data['pageCount'] as int;
        if(end<next || end>count || (end==next && end<count)) throw StateError('Resposta inválida');
        final rows=(data['hits'] as List).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
        setState(() { hits.addAll(rows); next=end; total=count; textPages+=data['textPages'] as int; });
        if(next>=total) break;
      }
    } catch (_) {
      if(mounted && run==generation) setState(()=>error='Não foi possível pesquisar estas páginas. Abra o PDF original ou tente continuar.');
    } finally { if(mounted && run==generation) setState(()=>busy=false); }
  }
  Future<void> saveHit(Map<String,dynamic> hit) async {
    final text='Manual: ${widget.manual.title}\nPágina do PDF: ${hit['page']}\n\n${hit['snippet']}\n\nConfira o contexto e a unidade no PDF original.';
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ManualEntryForm(
      garage:widget.garage,vehicleId:widget.vehicleId,initialTitle:searched,initialNotes:text.length>2000?text.substring(0,2000):text)));
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Consultar manual')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      Text(widget.manual.title,style:Theme.of(context).textTheme.titleLarge),
      if(widget.manual.notes.isNotEmpty) Text(widget.manual.notes),
      const SizedBox(height:8),
      OutlinedButton.icon(onPressed:openOriginal,icon:const Icon(Icons.picture_as_pdf_outlined),label:const Text('Abrir PDF original')),
      const SizedBox(height:12),
      if(supported==null) const LinearProgressIndicator()
      else if(supported==false) const Text('A pesquisa de texto dentro do app requer Android 15 ou posterior. Use a busca do visualizador de PDF neste aparelho.')
      else ...[
        TextField(controller:query,enabled:!busy,maxLength:100,textInputAction:TextInputAction.search,
          onSubmitted:(_)=>scan(),decoration:const InputDecoration(labelText:'Pesquisar no manual',border:OutlineInputBorder())),
        Wrap(spacing:6,runSpacing:4,children:[
          for(final topic in manualTopics) ActionChip(label:Text(topic),onPressed:busy?null:(){query.text=topic;scan();}),
        ]),
        const SizedBox(height:12),
        FilledButton.icon(onPressed:busy?null:()=>scan(),icon:const Icon(Icons.search),label:const Text('Pesquisar')),
        if(busy) ...[
          const SizedBox(height:8),
          LinearProgressIndicator(value:total>0?next/total:null),
          TextButton(onPressed:stop,child:const Text('Parar busca')),
        ],
        if(searched!=null) ...[
          const SizedBox(height:8),
          Text('${hits.length} página(s) com resultado · $next de ${total==0?'?':total} páginas examinadas'),
          if(!busy && total>0 && next<total) OutlinedButton(onPressed:()=>scan(restart:false),child:const Text('Pesquisar próximas páginas')),
          if(!busy && error==null && total>0 && next==total && hits.isEmpty)
            Text(textPages==0?'Não encontramos texto pesquisável. O PDF pode ser digitalizado; abra o original.':'Nenhuma ocorrência no texto examinado. Tente outro termo.'),
          const Text('Trechos de texto do PDF, não respostas geradas. A busca usa o termo informado; confira a página original e a versão do veículo.'),
          for(final hit in hits) Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Página ${hit['page']}',style:Theme.of(context).textTheme.titleMedium),
            const SizedBox(height:4),
            Text(hit['snippet'] as String),
            TextButton(onPressed:busy?null:()=>saveHit(hit),child:const Text('Salvar trecho como anotação')),
          ]))),
        ],
      ],
      if(error!=null) Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ])),
  );
}

class VehicleCostsPage extends StatefulWidget {
  const VehicleCostsPage({super.key,required this.garage,required this.vehicleId});
  final GarageController garage;
  final String vehicleId;
  @override State<VehicleCostsPage> createState()=>_VehicleCostsPageState();
}
class _VehicleCostsPageState extends State<VehicleCostsPage> {
  String period=DateTime.now().year.toString();
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:widget.garage,builder:(context,_){
    final snapshot=widget.garage.snapshot;
    final rows=snapshot?.expenses.where((e)=>e.vehicleId==widget.vehicleId).toList()??<ExpenseEntry>[];
    final years={DateTime.now().year.toString(),...rows.map((e)=>e.day.substring(0,4)),if(period.isNotEmpty)period}.toList()..sort((a,b)=>b.compareTo(a));
    final summary=ExpenseSummary(rows,widget.vehicleId,period);
    final all=ExpenseSummary(rows,widget.vehicleId,'');
    return Scaffold(appBar:AppBar(title:const Text('Custo registrado')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Somente gastos lançados no Miau Carro. Não estima depreciação, parcelas ou custos que não foram cadastrados. Valores do diário mecânico não são somados novamente.'),
      const SizedBox(height:16),
      Text('Total registrado',style:Theme.of(context).textTheme.titleMedium),
      Text(money(all.totalCents),style:Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height:16),
      DropdownButtonFormField<String>(initialValue:period,isExpanded:true,decoration:const InputDecoration(labelText:'Período',border:OutlineInputBorder()),
        items:[const DropdownMenuItem(value:'',child:Text('Todo o histórico')),for(final year in years) DropdownMenuItem(value:year,child:Text(year))],
        onChanged:(v){if(v!=null)setState(()=>period=v);}),
      const SizedBox(height:16),
      Text(money(summary.totalCents),style:Theme.of(context).textTheme.headlineSmall),
      if(summary.totalCents==0) const Text('Nenhum gasto registrado neste período.'),
      for(final category in expenseCategories.entries)
        if((summary.byCategory[category.key]??0)>0) ...[
          const SizedBox(height:12),
          Text('${category.value}: ${money(summary.byCategory[category.key]!)}'),
          LinearProgressIndicator(value:summary.byCategory[category.key]!/summary.totalCents),
        ],
      const SizedBox(height:20),
      Text('Combustível por km',style:Theme.of(context).textTheme.titleLarge),
      const Text('Considera apenas ciclos completos de abastecimento válidos; não representa o custo total por km.'),
      if(summary.consumption.isEmpty) const Text('Sem ciclos suficientes para calcular.'),
      for(final e in summary.consumption.entries) ListTile(contentPadding:EdgeInsets.zero,
        title:Text(fuelTypes[e.key]??e.key),
        subtitle:Text('${e.value.km} km em ${e.value.cycles} ciclo(s)'),
        trailing:Text(e.value.km>0?'${money((e.value.cents/e.value.km).round())}/km':'—')),
    ])));
  });
}
