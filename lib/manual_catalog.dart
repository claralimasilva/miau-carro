import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'garage.dart';
import 'records.dart';
import 'care.dart';

/// Public manufacturer PDFs, independently identified by edition.
/// No guessed URLs, year ranges, fuzzy model matches or automatic specification values.
class ManualSource {
  const ManualSource(this.make,this.models,this.edition,this.url,this.title,{this.kind='car'});
  final String make,url,title,kind;
  final List<String> models;
  final int edition;
  bool sameModel(Vehicle v)=>v.kind==kind && (v.make.trim().toLowerCase()==make || (make=='volkswagen' && v.make.trim().toLowerCase()=='vw')) &&
    models.contains(v.model.trim().toLowerCase().replaceAll(RegExp(r'\s+'),' '));
  bool exactYear(Vehicle v)=>sameModel(v) && v.year==edition;
  String recordId(String vehicleId)=>'catalog-${sha256.convert(utf8.encode(jsonEncode([vehicleId,url])))}';
  VehicleRecord record(Vehicle v,RecordAttachment pdf)=>VehicleRecord(
    id:recordId(v.id),kind:'document',documentKind:'manual',vehicleId:v.id,
    title:title,day:civilDay(DateTime.now()),renewed:true,attachments:[pdf],
    notes:'Fonte oficial: $url\nEdição: $edition. Confira modelo, motor, versão e câmbio antes de usar especificações.');
}

const officialManuals=<ManualSource>[
  ManualSource('fiat',['grand siena','gran siena'],2014,
    'https://servicos.fiat.com.br/content/dam/fiat/products/handbooks/197/2014/handbook-2014-grand-siena.pdf',
    'Fiat Grand Siena · 2014'),
  ManualSource('fiat',['grand siena','gran siena'],2015,
    'https://servicos.fiat.com.br/content/dam/fiat/products/handbooks/197/2015/handbook-2015-grand-siena.pdf',
    'Fiat Grand Siena · 2015'),
  ManualSource('fiat',['grand siena','gran siena'],2016,
    'https://servicos.fiat.com.br/content/dam/fiat/products/handbooks/197/2016/handbook-2016-grand-siena.pdf',
    'Fiat Grand Siena · 2016'),
  ManualSource('volkswagen',['gol'],2020,
    'https://www.vw.com.br/idhub/content/dam/onehub_pkw/importers/br/literatura-de-bordo/manual-gol/MY%202020_20A.5B1.GOL.66.pdf',
    'Volkswagen Gol · 2020'),
  ManualSource('honda',['cg 160 fan','cg 160 titan'],2019,
    'https://www.honda.com.br/pos-venda/motos/sites/customer_service_motos/files/manuais/MP%20CG%20160%20FAN-CG%20160%20TITAN%20%282019%29%20D2203-MAN-1185_WEB.pdf',
    'Honda CG 160 Fan/Titan · 2019',kind:'motorcycle'),
];

List<ManualSource> manualsFor(Vehicle v){
  final sources=officialManuals.where((s)=>s.sameModel(v)).toList();
  final year=v.year;
  sources.sort((a,b)=>year==null?b.edition.compareTo(a.edition):
    (a.edition-year).abs().compareTo((b.edition-year).abs()));
  return sources;
}
