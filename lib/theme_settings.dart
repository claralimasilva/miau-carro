import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

abstract interface class ThemeStore {
  Future<String?> read();
  Future<void> write(String value);
}
class NativeThemeStore implements ThemeStore {
  static const channel = MethodChannel('br.com.miau.carro/preferences');
  @override Future<String?> read() => channel.invokeMethod<String>('readTheme');
  @override Future<void> write(String value) => channel.invokeMethod<void>('writeTheme', value);
}

class CarroTheme extends ChangeNotifier {
  CarroTheme(this.store);
  final ThemeStore store;
  ThemeMode mode = ThemeMode.system;
  bool busy = false;
  bool failed = false;
  bool _disposed = false;
  void _emit() { if (!_disposed) notifyListeners(); }
  Future<void> load() async {
    if (busy || _disposed) return;
    busy = true; _emit();
    try {
      final value = await store.read();
      mode = switch (value) {
        'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system,
      };
      failed = false;
    } catch (_) { failed = true; }
    finally { busy = false; _emit(); }
  }
  Future<void> setMode(ThemeMode next) async {
    if (_disposed || busy || next == mode) return;
    busy = true; _emit();
    try {
      await store.write(next.name);
      mode = next; failed = false;
    } catch (_) { failed = true; }
    finally { busy = false; _emit(); }
  }
  @override void dispose() { _disposed = true; super.dispose(); }
}
class ThemeSettings extends StatelessWidget {
  const ThemeSettings({super.key, required this.controller});
  final CarroTheme controller;
  @override Widget build(BuildContext context) => ListenableBuilder(listenable: controller, builder: (context, _) =>
    Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), child:
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Aparência', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        DropdownButtonFormField<ThemeMode>(
          key: ValueKey('${controller.mode.name}-${controller.failed}-${controller.busy}'),
          initialValue: controller.mode, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tema do aplicativo', border: OutlineInputBorder()),
          items: const [
            DropdownMenuItem(value: ThemeMode.light, child: Text('Diurno')),
            DropdownMenuItem(value: ThemeMode.dark, child: Text('Noturno')),
            DropdownMenuItem(value: ThemeMode.system, child: Text('Automático')),
          ],
          onChanged: controller.busy ? null : (v) { if (v != null) controller.setMode(v); },
        ),
        const SizedBox(height: 8),
        const Text('Automático acompanha o tema do aparelho.'),
        if (controller.failed) const Text('Não foi possível acessar ou salvar a preferência.'),
      ])));
}
