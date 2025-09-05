// lib/utils/app_log.dart
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class AppLog {
  AppLog._();
  static final AppLog I = AppLog._();

  /// 최근 로그 링버퍼(최대 500줄)
  final ValueNotifier<List<String>> lines = ValueNotifier<List<String>>(<String>[]);
  final int _cap = 500;

  void _add(String line) {
    final ts = DateTime.now().toIso8601String().substring(11, 23); // HH:mm:ss.SSS
    final l = '[$ts] $line';
    final curr = List<String>.from(lines.value);
    curr.add(l);
    if (curr.length > _cap) {
      curr.removeRange(0, curr.length - _cap);
    }
    lines.value = curr;
    // 콘솔에도 남겨 두기
    // ignore: avoid_print
    print(l);
  }

  // 편의 API
  void i(String m)   => _add(m);
  void e(String m)   => _add('ERROR: $m');
  void wsIn(String t, [String? info])  => _add('WS← $t${info != null ? " $info" : ""}');
  void wsOut(String t, [String? info]) => _add('WS→ $t${info != null ? " $info" : ""}');

  void clear() => lines.value = <String>[];

  Future<String> exportToFile() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/convai_log_${DateTime.now().millisecondsSinceEpoch}.txt');
    await file.writeAsString(lines.value.join('\n'));
    return file.path;
  }
}
