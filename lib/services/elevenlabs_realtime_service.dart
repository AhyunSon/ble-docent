import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';
import '../utils/app_log.dart';
import 'package:flutter/foundation.dart';

class ElevenLabsRealtimeService {
  ElevenLabsRealtimeService({
    required this.signedUrlEndpoint,
    required this.agentId,
    required this.voiceId,
    this.apiKey,
  });

  final Uri signedUrlEndpoint;
  final String agentId;
  final String voiceId;
  final String? apiKey;

  IOWebSocketChannel? _channel;
  StreamSubscription? _wsSub;

  final List<int> _pcmResponseBuffer = <int>[];
  final AudioPlayer _player = AudioPlayer();
  bool _audioSessionReady = false;
  int _negotiatedSr = 16000; // 협상된 샘플레이트 (기본값 16000)
  Timer? _audioDebounce; // 오디오 디바운스 타이머
  
  // 추가 필드
  final List<Uint8List> _playQueue = [];
  bool _isPlaying = false;
  bool _micActive = false;

  final ValueNotifier<bool> connectionReady = ValueNotifier<bool>(false);
  final ValueNotifier<String?> connectionError = ValueNotifier<String?>(null);
  final ValueNotifier<String?> lastEvent = ValueNotifier<String?>(null);
  final ValueNotifier<String?> conversationStatus = ValueNotifier<String?>(null);
  bool get isConnected => connectionReady.value;

  Future<void> _setupAudioSession() async {
    if (_audioSessionReady) return;
    try {
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.setPlayerMode(PlayerMode.mediaPlayer); // ← 안정 모드
      await _player.setVolume(1.0);
      // 재생 끝나면 다음 큐 자동 재생
      _player.onPlayerComplete.listen((_) {
        _isPlaying = false;
        _startNextInQueue();
      });
      _audioSessionReady = true;
      // ignore: avoid_print
      print('Audio session ready');
    } catch (e) {
      // ignore: avoid_print
      print('Audio session error: $e');
    }
  }

  Future<void> connect() async {
    if (_channel != null) {
      return;
    }
    await _setupAudioSession();
    connectionError.value = null;
    lastEvent.value = 'connecting';
    conversationStatus.value = '연결 중...';
    connectionReady.value = false;

    String? wsUrl;
    try {
      wsUrl = await _fetchSignedWsUrl();
    } catch (e) {
      if (apiKey != null && apiKey!.isNotEmpty) {
        try {
          wsUrl = await _fetchSignedWsUrlFromElevenLabs();
        } catch (e2) {
          connectionError.value = 'Signed URL error: $e2';
        }
      } else {
        connectionError.value = 'Signed URL error: $e';
      }
    }

    if (wsUrl == null) {
      return;
    }

    Map<String, dynamic>? headers;
    if (wsUrl.contains('/v1/convai')) {
      final Map<String, dynamic> h = <String, dynamic>{
        'xi-api-key': apiKey,
      };
      h.removeWhere((key, value) => value == null);
      headers = h;
    } else {
      headers = null;
    }

    try {
      _channel = IOWebSocketChannel.connect(Uri.parse(wsUrl), headers: headers);
    } catch (e) {
      connectionError.value = 'WS connect error: $e';
      _cleanupWs();
      return;
    }

    _wsSub = _channel!.stream.listen(
      (dynamic message) {
        if (message is String) {
          _handleWsMessageString(message);
        } else if (message is List<int>) {
          // Some servers may send binary; not expected here.
        }
      },
      onDone: () {
        // ignore: avoid_print
        print('WS done');
        _cleanupWs();
      },
      onError: (Object error, StackTrace st) {
        // ignore: avoid_print
        print('WS error: $error');
        connectionError.value = 'WS error: $error';
        _cleanupWs();
      },
      cancelOnError: true,
    );

    // 🔧 핵심 수정: text_only: false + tts.voice_id 명시
    _safeSend(<String, dynamic>{
      'type': 'conversation_initiation_client_data',
      'conversation_config_override': <String, dynamic>{
        'conversation': <String, dynamic>{
          'text_only': false, // 오디오 ON
        },
        'user_input_audio_format': 'pcm_16000',
        'agent_output_audio_format': 'pcm_16000',
        'tts': <String, dynamic>{
          'voice_id': voiceId, // 반드시 명시
        },
        'agent': <String, dynamic>{
          'language': 'ko',
        },
      },
      'dynamic_variables': <String, dynamic>{},
    });

    // Send initial greeting to trigger agent response
    _safeSend(<String, dynamic>{
      'type': 'user_message',
      'message': '안녕하세요!',
    });

    // Do not mark ready until we receive conversation_initiation_metadata
  }

  Future<void> disconnect() async {
    try {
      await _wsSub?.cancel();
    } finally {
      _cleanupWs();
    }
  }

  Future<void> sendRecordedWavFile(String wavFilePath) async {
    final File file = File(wavFilePath);
    if (!await file.exists()) return;

    final List<int> bytes = await file.readAsBytes();
    if (bytes.length <= 44) return;

    final List<int> pcm = bytes.sublist(44);

    // 0.25초 단위로 청크 분할 (권장)
    const int chunkSize = 8000; // 0.25s @ 16kHz * 16bit * 1ch
    int offset = 0;
    while (offset < pcm.length) {
      final int end = (offset + chunkSize < pcm.length) ? offset + chunkSize : pcm.length;
      final Uint8List chunk = Uint8List.fromList(pcm.sublist(offset, end));
      // 🔧 JSON 래핑으로 되돌림
      final String b64 = base64.encode(chunk);
      _safeSend(<String, dynamic>{'user_audio_chunk': b64});
      offset = end;
    }

    lastEvent.value = 'sent_audio_chunks';
    conversationStatus.value = '음성 전송 완료, 응답 대기 중...';
  }

  // Streaming helpers
  void clearInputBuffer() {
    _safeSend(<String, dynamic>{
      'type': 'input_audio_buffer.clear',
    });
    conversationStatus.value = '마이크 입력 시작...';
  }

  void appendPcmChunk(Uint8List pcmChunk) {
    if (pcmChunk.isEmpty) return;
    // 🔧 JSON 래핑으로 되돌림 (바이너리 전송이 연결 끊김 원인일 수 있음)
    final String b64 = base64.encode(pcmChunk);
    _safeSend(<String, dynamic>{'user_audio_chunk': b64});
  }

  void commitAndRequestResponse() {
    // 🔧 턴 종료 신호만 전송
    _safeSend(<String, dynamic>{'type': 'user_audio_chunk.end'});
    conversationStatus.value = '음성 입력 완료, 에이전트 응답 대기 중...';
    lastEvent.value = 'stream_ended';
  }

  // 텍스트 전송 (UI에서 사용)
  void sendText(String text) {
    if (text.isEmpty) return;
    _safeSend({'type': 'user_message', 'message': text});
  }

  // UI에서 호출해 줄 메서드
  void setMicActive(bool on) {
    _micActive = on;
    if (on) _clearPlayback(); // 말하기 시작하면 즉시 재생 중단 & 큐 비움
  }

  // 로컬 재생/대기 버퍼 비우기
  void _clearPlayback() {
    _audioDebounce?.cancel();
    _audioDebounce = null;
    _pcmResponseBuffer.clear();
    _playQueue.clear();
    try { _player.stop(); } catch (_) {}
  }

  Future<String> _fetchSignedWsUrl() async {
    final Uri url = signedUrlEndpoint.replace(queryParameters: <String, String>{
      'agent_id': agentId,
    });
    final http.Response res = await http.get(url);
    if (res.statusCode != 200) {
      throw Exception('Failed to fetch signed URL: ${res.statusCode}');
    }
    try {
      final dynamic data = jsonDecode(res.body);
      if (data is Map<String, dynamic>) {
        if (data['url'] is String) return data['url'] as String;
        if (data['signedUrl'] is String) return data['signedUrl'] as String;
        if (data['ws_url'] is String) return data['ws_url'] as String;
      }
    } catch (_) {}
    final String body = res.body.trim();
    if (body.startsWith('ws')) return body;
    throw Exception('Signed URL response not recognized');
  }

  Future<String> _fetchSignedWsUrlFromElevenLabs() async {
    final Uri url = Uri.parse('https://api.elevenlabs.io/v1/convai/conversation/get_signed_url')
        .replace(queryParameters: <String, String>{'agent_id': agentId});
    final http.Response res = await http.get(
      url,
      headers: <String, String>{
        if (apiKey != null) 'xi-api-key': apiKey!,
      },
    );
    if (res.statusCode != 200) {
      throw Exception('ElevenLabs signed URL error: ${res.statusCode} ${res.body}');
    }
    final dynamic data = jsonDecode(res.body);
    if (data is Map<String, dynamic>) {
      final String? s1 = data['signedUrl'] as String?;
      final String? s2 = data['signed_url'] as String?;
      final String? s3 = data['url'] as String?;
      if (s1 != null) return s1;
      if (s2 != null) return s2;
      if (s3 != null) return s3;
    }
    throw Exception('ElevenLabs signed URL response not recognized');
  }

  void _handleWsMessageString(String message) {
    lastEvent.value = message;
    Map<String, dynamic>? obj;
    try {
      obj = jsonDecode(message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final String? type = obj['type'] as String?;
    if (type == null) return;

    // 받은 타입 로그
    AppLog.I.wsIn(type);

    switch (type) {
      case 'ping':
        final dynamic pe = obj['ping_event'];
        final int? eventId = (pe is Map<String, dynamic>) ? pe['event_id'] as int? : obj['event_id'] as int?;
        _safeSend(<String, dynamic>{'type': 'pong', if (eventId != null) 'event_id': eventId});
        break;
              case 'conversation_initiation_metadata': {
          final out = obj['agent_output_audio_format']?.toString() ?? '';
          final inp = obj['user_input_audio_format']?.toString() ?? '';
          _negotiatedSr = out.contains('8000') ? 8000 : 16000;
          AppLog.I.i('INIT user=$inp output=$out sr=$_negotiatedSr');
          connectionReady.value = true;
          conversationStatus.value = '연결 완료! 에이전트와 대화할 수 있습니다.';
          break;
        }
              // 1) 오디오 스트리밍 델타가 올 때 누적
        case 'response.audio.delta': {
          if (_micActive) break; // 바지인 중엔 TTS 프레임 무시
          final String? b64 = obj['delta'] as String?;
          if (b64 != null) {
            _pcmResponseBuffer.addAll(base64.decode(b64));
            _scheduleFlush();
          }
          break;
        }
        // 2) 오디오 스트리밍이 끝났을 때 한번에 재생
        case 'response.audio.completed':
        // 3) 혹시 모델이 텍스트/오디오 전체 완료 신호만 줄 때도 커버
        case 'response.completed': {
          AppLog.I.i('AUDIO ✅ complete (buf=${_pcmResponseBuffer.length})');
          _audioDebounce?.cancel();
          _playAccumulatedPcm();
          break;
        }
        case 'audio': {
          if (_micActive) break; // 바지인 중엔 TTS 프레임 무시
          // 우선: audio_event.audio_base_64, 폴백: top-level 'audio'
          final evt = obj['audio_event'] as Map<String, dynamic>?;
          String? b64 = evt?['audio_base_64'] as String?;
          b64 ??= obj['audio'] as String?;
          if (b64 != null) {
            try {
              final bytes = base64.decode(b64);
              _pcmResponseBuffer.addAll(bytes);
              AppLog.I.i('AUDIO(evt) +${bytes.length}B (buf=${_pcmResponseBuffer.length})');
              _scheduleFlush(); // 디바운스 재생
            } catch (e) {
              AppLog.I.e('audio decode err: $e');
            }
          }
          break;
        }
              case 'agent_response': {
          // 상태 유무와 무관하게 한 번은 재생 보장
          _audioDebounce?.cancel();
          _audioDebounce = null;
          _playAccumulatedPcm();               // await 없이 트리거
          conversationStatus.value = '에이전트 응답 생성 중...';
          break;
        }
      case 'agent_response_correction': {
        // 화면의 이전 텍스트를 수정본으로 교체 → "사라졌다" 보이는 게 정상 동작
        conversationStatus.value = '에이전트 응답 수정 중...';
        break;
      }
      case 'vad_score':
        // VAD 점수 - 마이크 입력 인식 확인
        conversationStatus.value = '음성 감지됨';
        break;
      case 'user_transcript':
        // 사용자 음성 전사 - 마이크 입력 성공 확인
        final String? text = obj['text'] as String?;
        if (text != null) {
          conversationStatus.value = '전사: $text';
        }
        break;
      case 'transcript': {
        final String? text = obj['text'] as String?;
        if (text != null) {
          conversationStatus.value = '전사: $text';
        }
        break;
      }
      case 'error':
        connectionError.value = obj['error']?.toString() ?? 'Unknown WS error';
        break;
      default:
        // ignore: avoid_print
        print('WS event: $type');
        break;
    }
  }

  // 🔧 디바운스 재생 스케줄링
  void _scheduleFlush() {
    if (_audioDebounce != null) return; // 이미 예약되어 있으면 유지
    _audioDebounce = Timer(const Duration(milliseconds: 200), () async {
      _audioDebounce = null;
      await _playAccumulatedPcm();       // 누적분 재생
      if (_pcmResponseBuffer.isNotEmpty) {
        _scheduleFlush();                // 아직 남았으면 다시 예약
      }
    });
  }

  // 🔧 샘플레이트 문자열을 정수로 변환하는 헬퍼
  int? _intOr(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is String) {
      if (value.contains('16000')) return 16000;
      if (value.contains('8000')) return 8000;
      if (value.contains('22050')) return 22050;
      if (value.contains('44100')) return 44100;
    }
    return null;
  }


  Future<void> _playAccumulatedPcm() async {
    if (_pcmResponseBuffer.isEmpty) return;
    final wav = _wrapPcmAsWav(
      Uint8List.fromList(_pcmResponseBuffer),
      sampleRate: _negotiatedSr, numChannels: 1, bitsPerSample: 16,
    );
    _pcmResponseBuffer.clear();
    _enqueueForPlayback(wav);
  }

  // 3) 큐 직렬 재생
  void _enqueueForPlayback(Uint8List wav) {
    _playQueue.add(wav);
    if (!_isPlaying) _startNextInQueue();
  }

  Future<void> _startNextInQueue() async {
    if (_playQueue.isEmpty) { _isPlaying = false; return; }
    _isPlaying = true;
    final wav = _playQueue.removeAt(0);
    try {
      await _player.setSourceBytes(wav);  // ← stop()로 갈아치우지 않음
      await _player.resume();
      AppLog.I.i('PLAY ${wav.length}B @$_negotiatedSr Hz');
    } catch (e) {
      AppLog.I.e('play err: $e');
      _isPlaying = false;
      // 실패해도 다음 큐 시도
      _startNextInQueue();
    }
  }

  void _safeSend(Map<String, dynamic> data) {
    try {
      final String payload = jsonEncode(data);
      lastEvent.value = 'send: $payload';
      // 로그 추가
      final t = (data['type'] ?? 'unknown').toString();
      AppLog.I.wsOut(t);
      _channel?.sink.add(payload);
    } catch (e) {
      AppLog.I.e('Send error: $e');
    }
  }

  void _cleanupWs() {
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    _wsSub = null;
    _audioDebounce?.cancel(); // 타이머 정리
    connectionReady.value = false;
    conversationStatus.value = '연결 해제됨';
    // ignore: avoid_print
    print('WS disconnected');
  }

  Uint8List _wrapPcmAsWav(
    Uint8List pcm, {
    required int sampleRate,
    required int numChannels,
    required int bitsPerSample,
  }) {
    final int byteRate = sampleRate * numChannels * (bitsPerSample ~/ 8);
    final int blockAlign = numChannels * (bitsPerSample ~/ 8);
    final int dataSize = pcm.lengthInBytes;
    final int chunkSize = 36 + dataSize;

    final BytesBuilder b = BytesBuilder();
    b.add(ascii.encode('RIFF'));
    b.add(_le32(chunkSize));
    b.add(ascii.encode('WAVE'));
    b.add(ascii.encode('fmt '));
    b.add(_le32(16));
    b.add(_le16(1));
    b.add(_le16(numChannels));
    b.add(_le32(sampleRate));
    b.add(_le32(byteRate));
    b.add(_le16(blockAlign));
    b.add(_le16(bitsPerSample));
    b.add(ascii.encode('data'));
    b.add(_le32(dataSize));
    b.add(pcm);
    return b.toBytes();
  }

  Uint8List _le16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little);
  Uint8List _le32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);
}



