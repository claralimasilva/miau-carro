import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class AppUpdates extends ChangeNotifier {
  AppUpdates._() {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') {
        final n = call.arguments as int;
        progress = n < 0 ? null : (n / 100).clamp(0.0, 1.0).toDouble();
        notifyListeners();
      }
    });
  }
  static final instance = AppUpdates._();
  static const channel = MethodChannel('br.com.miau.carro/update');
  static bool get supported => kReleaseMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool checking = false, downloading = false;
  String? message, version, installedVersion;
  int? availableCode;
  double? progress;
  DateTime? checkedAt;
  bool lastFailed = false;
  Future<void> check({bool manual = false}) async {
    if (!supported || checking || downloading) return;
    final last = checkedAt;
    if (!manual && last != null) {
      final elapsed = DateTime.now().difference(last);
      if (!elapsed.isNegative && elapsed < Duration(minutes: lastFailed ? 15 : 360)) return;
    }
    checking = true;
    message = null;
    notifyListeners();
    try {
      final installed = await channel.invokeMapMethod<String, dynamic>('installed');
      installedVersion = installed?['version'] as String?;
      final result = await channel.invokeMapMethod<String, dynamic>('check',{'manual':manual});
      if (result == null) throw StateError('Manifesto indisponível');
      version = result['version'] as String;
      availableCode = result['available'] == true ? result['versionCode'] as int : null;
      lastFailed = false;
      final stamp=result['checkedAt'];
      checkedAt=stamp is int?DateTime.fromMillisecondsSinceEpoch(stamp):DateTime.now();
      message = availableCode == null ? 'Você está na versão mais recente.' : 'Versão $version disponível.';
    } catch (_) {
      lastFailed = true;
      checkedAt=DateTime.now();
      availableCode = null;
      message = 'Não foi possível consultar a versão. O app continua funcionando offline.';
    } finally {
      checking = false; notifyListeners();
    }
  }
  Future<void> install() async {
    final code = availableCode;
    if (code == null || checking || downloading) return;
    downloading = true; progress = null; message = null; notifyListeners();
    try {
      final result = await channel.invokeMethod<String>('install', {'versionCode': code});
      message = result == 'permission'
          ? 'Autorize a instalação neste aparelho e toque em baixar novamente.'
          : 'Confirme a atualização no instalador do Android.';
    } catch (_) {
      message = 'Não foi possível baixar ou verificar o APK. Tente verificar a versão novamente.';
    } finally {
      downloading = false; progress = null; notifyListeners();
    }
  }
}

class UpdateSettings extends StatelessWidget {
  const UpdateSettings({super.key});
  @override Widget build(BuildContext context) {
    if (!AppUpdates.supported) return const SizedBox.shrink();
    final u = AppUpdates.instance;
    return ListenableBuilder(listenable: u, builder: (context, _) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Atualizações', style: Theme.of(context).textTheme.titleMedium),
        if (u.installedVersion != null) Text('Instalada: ${u.installedVersion}'),
        if (u.message != null) Text(u.message!),
        if (u.downloading) ...[const SizedBox(height: 8), LinearProgressIndicator(value: u.progress),
          const Text('Baixando e verificando o APK…')],
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(onPressed: u.checking || u.downloading ? null : () => u.check(manual: true),
            child: Text(u.checking ? 'Verificando…' : 'Verificar atualizações')),
          if (u.availableCode != null) FilledButton(onPressed: u.downloading || u.checking ? null : u.install,
            child: const Text('Baixar APK')),
        ]),
      ]),
    ));
  }
}
class UpdateNotice extends StatefulWidget {
  const UpdateNotice({super.key, required this.child});
  final Widget child;
  @override State<UpdateNotice> createState() => _UpdateNoticeState();
}
class _UpdateNoticeState extends State<UpdateNotice> with WidgetsBindingObserver {
  int? shown;
  bool scheduled = false;
  AppUpdates? u;
  @override void initState() {
    super.initState();
    if (!AppUpdates.supported) return;
    u = AppUpdates.instance; u!.addListener(notify);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(u!.check()); });
  }
  void notify() {
    final code = u?.availableCode;
    if (code == null || code == shown || scheduled || !mounted) return;
    scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduled = false;
      if (!mounted || u?.availableCode != code) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      shown = code;
      messenger.showSnackBar(SnackBar(content: Text('Miau Carro ${u!.version} disponível. Confira em Ajustes.')));
    });
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && u != null) unawaited(u!.check());
  }
  @override void dispose() {
    u?.removeListener(notify);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override Widget build(BuildContext context) => widget.child;
}
