import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'garage.dart';

class BackupCodec {
  static const channel = MethodChannel('br.com.miau.carro/backup');
  static const maxBytes = 24 * 1024 * 1024 + 64;
  Future<Uint8List> encode(GarageSnapshot snapshot, String password) async {
    final bytes = await channel.invokeMethod<Uint8List>('encrypt', {'snapshot': snapshot.encode(), 'password': password});
    if (bytes == null || bytes.length > maxBytes) throw StateError('Cópia inválida');
    return bytes;
  }
  Future<GarageSnapshot> preview(Uint8List bytes, String password) async {
    if (bytes.length > maxBytes) throw StateError('Cópia muito grande');
    final data = await channel.invokeMethod<String>('preview', {'bytes': bytes, 'password': password});
    if (data == null) throw StateError('Cópia inválida');
    return GarageSnapshot.decode(data);
  }
  Future<void> restoreFiles(Uint8List bytes, String password, GarageSnapshot expected) async {
    final data = await channel.invokeMethod<String>('restoreFiles', {'bytes': bytes, 'password': password});
    if (data == null || GarageSnapshot.decode(data).encode() != expected.encode()) throw StateError('Cópia mudou');
  }
  Future<bool> saveFile(Uint8List bytes) async {
    final path = await FilePicker.platform.saveFile(dialogTitle: 'Salvar backup criptografado',
      fileName: 'miau-carro-${DateTime.now().millisecondsSinceEpoch}.mcb', bytes: bytes);
    return path != null;
  }
  Future<Uint8List?> chooseFile() async {
    final selected = await FilePicker.platform.pickFiles(type: FileType.any, allowMultiple: false, withData: false);
    if (selected == null) return null;
    final f = selected.files.single;
    final path = f.path;
    if (path == null || f.size > maxBytes || await File(path).length() > maxBytes) throw StateError('Cópia muito grande');
    return File(path).readAsBytes();
  }
}
