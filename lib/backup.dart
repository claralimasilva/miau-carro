import 'dart:io';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'garage.dart';

/// MCB1: 4-byte magic + 16-byte salt + 12-byte nonce + 16-byte GCM tag.
/// Plaintext: 4-byte JSON length, UTF-8 JSON, 4-byte file count; each
/// file has a 2-byte UTF length, ASCII ID, 4-byte length and its bytes.
/// RecordAttachment validates IDs as ASCII, so Java writeUTF uses one byte
/// per character. This estimate is exact for intact referenced files.
class BackupSize {
  static const mib = 1024 * 1024;
  static const localLimit = 24 * mib;
  static const cloudLimit = 6 * mib;
  static const jsonLimit = 4 * mib;
  static const envelopeBytes = 48;
  final int jsonBytes, attachmentBytes, attachmentCount, totalBytes;
  const BackupSize._(this.jsonBytes, this.attachmentBytes, this.attachmentCount, this.totalBytes);

  factory BackupSize.fromSnapshot(GarageSnapshot snapshot) {
    final jsonBytes = utf8.encode(snapshot.encode()).length;
    var attachments = 0, count = 0, headers = 0;
    for (final record in snapshot.records) {
      for (final a in record.attachments) {
        attachments += a.bytes;
        headers += 2 + a.id.length + 4;
        count++;
      }
    }
    return BackupSize._(jsonBytes, attachments, count,
      envelopeBytes + 8 + jsonBytes + headers + attachments);
  }

  bool fits(int limit) => jsonBytes <= jsonLimit && totalBytes <= limit;
  String? blockingReason(int limit) {
    if (jsonBytes > jsonLimit) {
      return 'Os dados dos registros excedem o limite interno de 4 MiB. Nenhum arquivo será removido ou omitido.';
    }
    if (totalBytes > limit) {
      return 'Backup acima do limite de ${formatBytes(limit)}. Libere ${formatBytes(totalBytes-limit)} reduzindo o tamanho dos anexos (ou arquivando-os separadamente antes de removê-los). Nenhum dado será excluído automaticamente.';
    }
    return null;
  }
  void requireFits(int limit) {
    final reason = blockingReason(limit);
    if (reason != null) throw BackupCapacityFailure(reason);
  }
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final divisor = bytes < mib ? 1024 : mib;
    final unit = bytes < mib ? 'KiB' : 'MiB';
    // Round upward so the displayed estimate never understates the size.
    final rounded = (bytes * 100 + divisor - 1) ~/ divisor;
    return '${(rounded / 100).toStringAsFixed(2).replaceAll('.', ',')} $unit';
  }
}

class BackupCapacityFailure implements Exception {
  const BackupCapacityFailure(this.message);
  final String message;
}

class BackupCodec {
  static const channel = MethodChannel('br.com.miau.carro/backup');
  // Accept legacy MCB1 files up to the previous encrypted-file ceiling.
  static const maxBytes = BackupSize.localLimit + 64;
  Future<Uint8List> encode(GarageSnapshot snapshot, String password, {int limit = BackupSize.localLimit}) async {
    BackupSize.fromSnapshot(snapshot).requireFits(limit);
    final bytes = await channel.invokeMethod<Uint8List>('encrypt', {'snapshot': snapshot.encode(), 'password': password});
    if (bytes == null || bytes.length > limit || bytes.length != BackupSize.fromSnapshot(snapshot).totalBytes) {
      throw StateError('Cópia inválida');
    }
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
    final output = BytesBuilder(copy: false);
    await for (final part in File(path).openRead()) {
      if (output.length + part.length > maxBytes) throw StateError('Cópia muito grande');
      output.add(part);
    }
    return output.takeBytes();
  }
}
