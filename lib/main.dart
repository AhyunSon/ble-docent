import 'package:flutter/material.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'dart:typed_data';
import 'dart:async';
import 'services/elevenlabs_realtime_service.dart';
import 'utils/app_log.dart';

void main() {
  runApp(const MyApp());
}

class _LogConsole extends StatefulWidget {
  const _LogConsole({super.key});
  @override
  State<_LogConsole> createState() => _LogConsoleState();
}

class _LogConsoleState extends State<_LogConsole> {
  final _sc = ScrollController();
  bool _autoscroll = true;

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.all(12),
      child: SizedBox(
        height: 220,
        child: Column(
          children: [
            // 헤더
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  const Text('Logs', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(width: 8),
                  Checkbox(
                    value: _autoscroll,
                    onChanged: (v) => setState(() => _autoscroll = v ?? true),
                  ),
                  const Text('auto-scroll'),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => AppLog.I.clear(),
                  ),
                  IconButton(
                    tooltip: 'Export to file',
                    icon: const Icon(Icons.save_alt),
                    onPressed: () async {
                      final path = await AppLog.I.exportToFile();
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Saved: $path')),
                      );
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            // 리스트
            Expanded(
              child: ValueListenableBuilder<List<String>>(
                valueListenable: AppLog.I.lines,
                builder: (context, list, _) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (_autoscroll && _sc.hasClients) {
                      _sc.jumpTo(_sc.position.maxScrollExtent);
                    }
                  });
                  return ListView.builder(
                    controller: _sc,
                    itemCount: list.length,
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      child: Text(list[i], style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Demo',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const MyHomePage(title: 'ElevenLabs Agent Chat'),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  final AudioRecorder _recorder = AudioRecorder();
  bool _isRecording = false;
  late final ElevenLabsRealtimeService _svc;
  StreamSubscription<Uint8List>? _micStreamSub;

  @override
  void initState() {
    super.initState();
    _svc = ElevenLabsRealtimeService(
      signedUrlEndpoint: Uri.parse('https://wg184x.buildship.run/eleven-labs-get-signed-url-56f001254dab'),
      agentId: 'agent_1101k3zapyd8esas6hhkhp84jyff',
      voiceId: 'uyVNoMrnUku1dZyVEXwD',
      apiKey: 'sk_5902341508f9e3daf1031e6c085d6ce144a8b472734971b6',
    );
    _ensureMicPermission().then((_) => _svc.connect());
  }

  Future<void> _ensureMicPermission() async {
    final bool has = await _recorder.hasPermission();
    if (!has) {
      await _recorder.hasPermission();
    }
  }

  Future<void> _reconnect() async {
    try {
      // ignore: avoid_print
      print('Reconnecting...');
      await _svc.disconnect();
      await Future.delayed(const Duration(milliseconds: 500)); // 잠시 대기
      await _svc.connect();
      // ignore: avoid_print
      print('Reconnection attempt completed');
    } catch (e) {
      // ignore: avoid_print
      print('Reconnection failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('재연결 실패: $e')),
        );
      }
    }
  }

  Future<void> _disconnect() async {
    try {
      // ignore: avoid_print
      print('Disconnecting...');
      await _svc.disconnect();
      // ignore: avoid_print
      print('Disconnected');
    } catch (e) {
      // ignore: avoid_print
      print('Disconnect error: $e');
    }
  }

  Future<void> _toggleRecord() async {
    // ignore: avoid_print
    print('_toggleRecord called, current _isRecording: $_isRecording');
    
    if (!_isRecording) {
      // ignore: avoid_print
      print('Starting recording...');
      if (!await _recorder.hasPermission()) {
        // ignore: avoid_print
        print('No mic permission');
        return;
      }
      _svc.clearInputBuffer();
      _svc.setMicActive(true);   // 말하기 시작 → 로컬 재생 즉시 중단
      try {
        final stream = await _recorder.startStream(const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ));
        _micStreamSub?.cancel();
        _micStreamSub = stream.listen((Uint8List data) {
          if (data.isNotEmpty) {
            _svc.appendPcmChunk(data);
          }
        });
        setState(() {
          _isRecording = true;
        });
        // ignore: avoid_print
        print('Recording started, _isRecording set to: $_isRecording');
      } catch (e) {
        // ignore: avoid_print
        print('Error starting stream: $e');
      }
    } else {
      // ignore: avoid_print
      print('Stopping recording...');
      try {
        await _recorder.stop();
        await _micStreamSub?.cancel();
        _micStreamSub = null;
        _svc.setMicActive(false);  // 말하기 끝
        setState(() {
          _isRecording = false;
        });
        // ignore: avoid_print
        print('Recording stopped, _isRecording set to: $_isRecording');
        _svc.commitAndRequestResponse();
      } catch (e) {
        // ignore: avoid_print
        print('Error stopping recording: $e');
      }
    }
  }

  @override
  void dispose() {
    _micStreamSub?.cancel();
    _recorder.dispose();
    _svc.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(widget.title),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: <Widget>[
            // Connection Status
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: _svc.connectionReady,
                      builder: (context, ready, _) => Row(
                        children: [
                          Icon(
                            ready ? Icons.check_circle : Icons.pending,
                            color: ready ? Colors.green : Colors.orange,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            ready ? 'Realtime Connected' : 'Connecting...',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    ValueListenableBuilder<String?>(
                      valueListenable: _svc.conversationStatus,
                      builder: (context, status, _) => status == null 
                        ? const SizedBox.shrink() 
                        : Text(status, style: const TextStyle(fontSize: 14)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // Error Display
            ValueListenableBuilder<String?>(
              valueListenable: _svc.connectionError,
              builder: (context, err, _) => err == null 
                ? const SizedBox.shrink() 
                : Card(
                    color: Colors.red.shade50,
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Text(
                        err,
                        style: TextStyle(color: Colors.red.shade700),
                      ),
                    ),
                  ),
            ),
            
            if (_svc.connectionError.value != null) const SizedBox(height: 16),
            
            // Recording State
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  children: [
                    Text('Recording state: $_isRecording'),
                    const SizedBox(height: 8),
                    Text(_isRecording ? 'Recording... tap Stop to send' : 'Tap Start to speak'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // Debug Controls
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton(
                  onPressed: () {
                    // ignore: avoid_print
                    print('Debug button pressed, calling _toggleRecord');
                    _toggleRecord();
                  },
                  child: const Text('Debug: Toggle Record'),
                ),
                ElevatedButton(
                  onPressed: () {
                    _svc.lastEvent.value = 'Manual test event';
                  },
                  child: const Text('Test UI Update'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            
            // Connection Controls
            ValueListenableBuilder<bool>(
              valueListenable: _svc.connectionReady,
              builder: (context, ready, _) => Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  ElevatedButton(
                    onPressed: ready ? null : _reconnect,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ready ? Colors.grey : Colors.blue,
                    ),
                    child: Text(ready ? 'Connected' : 'Reconnect'),
                  ),
                  ElevatedButton(
                    onPressed: ready ? _disconnect : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ready ? Colors.red : Colors.grey,
                    ),
                    child: const Text('Disconnect'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            
            // Last Event Log
            Expanded(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Last Event Log:',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ValueListenableBuilder<String?>(
                          valueListenable: _svc.lastEvent,
                          builder: (context, evt, _) => evt == null 
                            ? const Text('No events yet...')
                            : SingleChildScrollView(
                                child: Text(
                                  evt,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            
            const SizedBox(height: 12),
            const _LogConsole(),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _toggleRecord, // 연결 상태와 관계없이 항상 활성화
        icon: Icon(_isRecording ? Icons.stop : Icons.mic),
        label: Text(_isRecording ? 'Stop & Send' : 'Start'),
      ),
    );
  }
}
