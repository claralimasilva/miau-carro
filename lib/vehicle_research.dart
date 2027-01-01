import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'garage.dart';

/// Fixed manufacturer directories verified on 2027-01-01. Never assumes an
/// exact PDF URL or a service interval from the make/model alone.
Uri? manufacturerManuals(Vehicle v) {
  final make=v.make.trim().toLowerCase();
  final url=switch(make){
    'fiat'=>'https://servicos.fiat.com.br/manuais.html',
    'volkswagen'||'vw'=>'https://www.vw.com.br/pt/servicos-e-acessorios/servicos-e-produtos/manuais-e-garantia/manuais.html',
    'chevrolet'||'gm'=>'https://www.chevrolet.com.br/content/chevrolet/sa/br/pt/index/services/owner-manuals.html',
    'honda'=>v.kind=='motorcycle'?'https://www.honda.com.br/pos-venda/motos/manual-e-guia':'https://www.honda.com.br/pos-venda/automoveis/escolha-veiculo',
    'ford'=>'https://www.ford.com.br/support/owner-manuals/',
    'renault'=>'https://www.renault.com.br/manuais.html',
    'hyundai'=>'https://www.hyundai.com.br/proprietarios.html',
    _=>null,
  };
  return url==null?null:Uri.parse(url);
}
const researchTopics={
  'manual':'Manual do proprietário PDF',
  'specs':'Ficha técnica e versões',
  'service':'Plano de manutenção e revisões',
  'tires':'Pressão dos pneus',
  'oil':'Especificação de óleo do motor',
  'coolant':'Líquido de arrefecimento',
  'transmission':'Manual do câmbio e manutenção',
  'dashboard':'Luzes e avisos do painel',
};
Uri vehicleSearch(Vehicle v,String topic,{String version='',bool officialOnly=false}){
  final subject=researchTopics[topic];
  if(subject==null)throw ArgumentError('Assunto inválido');
  final terms=[v.make,v.model,if(v.year!=null)v.year.toString(),v.transmission,version.trim(),subject,
    if(topic=='manual')'filetype:pdf',if(officialOnly && manufacturerManuals(v)!=null)'site:${manufacturerManuals(v)!.host.replaceFirst('www.','')}'];
  return Uri.https('www.google.com','/search',{'q':terms.where((s)=>s.trim().isNotEmpty).join(' ')});
}
class VehicleResearchPage extends StatefulWidget {
  const VehicleResearchPage({super.key,required this.vehicle});
  final Vehicle vehicle;
  @override State<VehicleResearchPage> createState()=>_VehicleResearchPageState();
}
class _VehicleResearchPageState extends State<VehicleResearchPage> {
  final version=TextEditingController();
  static const channel=MethodChannel('br.com.miau.carro/research');
  bool officialOnly=true,opening=false;
  String? error;
  @override void dispose(){version.dispose();super.dispose();}
  Future<void> open(Uri uri)async{
    if(opening)return;
    setState((){opening=true;error=null;});
    try{await channel.invokeMethod<void>('open',uri.toString());}
    catch(_){if(mounted)setState(()=>error='Não foi possível abrir o navegador. Confira a conexão ou tente copiar os dados do veículo.');}
    finally{if(mounted)setState(()=>opening=false);}
  }
  @override Widget build(BuildContext context){
    final v=widget.vehicle,official=manufacturerManuals(v);
    return Scaffold(appBar:AppBar(title:const Text('Pesquisar veículo')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      Text([v.make,v.model,if(v.year!=null)'${v.year}',v.transmission].where((s)=>s.isNotEmpty).join(' · '),style:Theme.of(context).textTheme.titleLarge),
      const SizedBox(height:8),
      if(v.year==null)const Text('O ano não foi informado. Confira o ano-modelo antes de usar um resultado.'),
      const Text('A busca usa apenas marca, modelo, ano, câmbio e versão informada aqui. Nenhum dado da sua conta, placa ou histórico é enviado.'),
      const SizedBox(height:12),
      TextField(controller:version,maxLength:80,decoration:const InputDecoration(labelText:'Motorização e versão (opcional)',hintText:'Ex.: 1.6 16V',border:OutlineInputBorder())),
      if(official!=null)...[
        FilledButton.icon(onPressed:opening?null:()=>open(official),icon:const Icon(Icons.verified_outlined),label:const Text('Portal oficial da montadora')),
        SwitchListTile(contentPadding:EdgeInsets.zero,value:officialOnly,onChanged:(v)=>setState(()=>officialOnly=v),title:const Text('Priorizar apenas domínio oficial na busca')),
      ],
      const SizedBox(height:8),
      for(final topic in researchTopics.entries)ListTile(contentPadding:EdgeInsets.zero,
        leading:Icon(topic.key=='manual'?Icons.picture_as_pdf_outlined:Icons.search),
        title:Text(topic.value),trailing:const Icon(Icons.open_in_new),onTap:opening?null:()=>open(vehicleSearch(v,topic.key,version:version.text,officialOnly:officialOnly))),
      const Divider(),
      const Text('Os resultados são abertos no navegador, não são verificados automaticamente pelo app. Baixe o PDF certo e volte a Manual e ferramentas > Importar manual PDF. Confira modelo, ano-modelo, motor e edição antes de usar valores técnicos. Se o manual antigo não estiver no portal, tente a busca geral ou solicite à montadora.'),
      if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ])));
  }
}
