import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class ReminderBridge {
  static const channel = MethodChannel('br.com.miau.carro/reminders');
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static Future<void> refresh() async {
    if (!supported) return;
    try { await channel.invokeMethod<void>('refresh'); } on PlatformException { /* native alarm will retry */ } on MissingPluginException { /* test or unsupported */ }
  }
  static Future<bool?> enabled() async {
    if (!supported) return null;
    try { return await channel.invokeMethod<bool>('enabled'); } catch (_) { return null; }
  }
  static Future<void> request() async {
    if (!supported) return;
    await channel.invokeMethod<void>('request');
  }
  static Future<Map<String, dynamic>?> takeDestination() async {
    if (!supported) return null;
    try { return await channel.invokeMapMethod<String, dynamic>('takeDestination'); } catch (_) { return null; }
  }
}
class ReminderSettings extends StatefulWidget {
  const ReminderSettings({super.key});
  @override State<ReminderSettings> createState() => _ReminderSettingsState();
}
class _ReminderSettingsState extends State<ReminderSettings> with WidgetsBindingObserver {
  bool? enabled;
  bool busy = false;
  String? error;
  @override void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); read(); }
  @override void dispose() { WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override void didChangeAppLifecycleState(AppLifecycleState state) { if (state == AppLifecycleState.resumed) read(); }
  Future<void> read() async {
    final value = await ReminderBridge.enabled();
    if (mounted) setState(() => enabled = value);
  }
  Future<void> request() async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try { await ReminderBridge.request(); await read(); }
    catch (_) { if (mounted) setState(() => error = 'Não foi possível abrir as permissões.'); }
    finally { if (mounted) setState(() => busy = false); }
  }
  @override Widget build(BuildContext context) => ListTile(
    title: const Text('Notificações de cuidados'),
    subtitle: Text(error ?? (enabled == true ? 'Permitidas pelo Android. Configure as categorias nos ajustes do aparelho.' : 'Ative para receber avisos mesmo com o app fechado.')),
    onTap: busy || !ReminderBridge.supported ? null : request,
    trailing: const Icon(Icons.notifications_outlined),
  );
}
