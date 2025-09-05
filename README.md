# ElevenLabs ConvAI Flutter App

ElevenLabs Conversational AI Agent와 실시간 음성 대화를 위한 Flutter 애플리케이션입니다.

## 🎯 주요 기능

- **실시간 음성 대화**: ElevenLabs ConvAI Agent와 WebSocket을 통한 실시간 음성 통신
- **마이크 입력**: 실시간 PCM 오디오 스트리밍
- **음성 재생**: 에이전트 응답 음성 자동 재생
- **로그 모니터링**: 실시간 WebSocket 통신 로그 및 오디오 이벤트 추적
- **디버깅 도구**: 연결 상태, 오디오 버퍼, 재생 상태 모니터링

## 🛠 기술 스택

- **Flutter**: 크로스 플랫폼 모바일 앱 개발
- **WebSocket**: 실시간 양방향 통신
- **ElevenLabs ConvAI**: AI 음성 대화 에이전트
- **Audio Recording**: `record` 패키지로 실시간 마이크 입력
- **Audio Playback**: `audioplayers` 패키지로 음성 재생

## 📱 지원 플랫폼

- Android (API 21+)
- iOS (권한 설정 필요)

## 🔧 설치 및 실행

### 1. 의존성 설치
```bash
flutter pub get
```

### 2. Android 권한 설정
`android/app/src/main/AndroidManifest.xml`에 다음 권한이 설정되어 있습니다:
```xml
<uses-permission android:name="android.permission.RECORD_AUDIO"/>
<uses-permission android:name="android.permission.INTERNET"/>
```

### 3. API 키 설정
`lib/services/elevenlabs_realtime_service.dart`에서 다음 정보를 설정하세요:
- `signedUrlEndpoint`: ElevenLabs 서명된 URL 엔드포인트
- `agentId`: ElevenLabs Agent ID
- `voiceId`: ElevenLabs Voice ID
- `apiKey`: ElevenLabs API 키

### 4. 앱 실행
```bash
flutter run
```

## 🎤 사용 방법

1. **연결**: 앱 실행 후 자동으로 ElevenLabs Agent에 연결
2. **음성 대화**: 
   - "Start" 버튼을 눌러 마이크 활성화
   - 말하기
   - "Stop & Send" 버튼으로 음성 전송
3. **로그 확인**: 하단 로그 패널에서 실시간 통신 상태 모니터링

## 🔍 디버깅

### 로그 콘솔 기능
- **자동 스크롤**: 새 로그 자동 표시
- **로그 지우기**: Clear 버튼으로 로그 초기화
- **파일 저장**: Export 버튼으로 로그를 파일로 저장

### 주요 로그 이벤트
- `WS→`: 클라이언트에서 서버로 전송
- `WS←`: 서버에서 클라이언트로 수신
- `AUDIO Δ`: 오디오 스트리밍 청크 수신
- `AUDIO ✅`: 오디오 스트리밍 완료
- `PLAY`: 음성 재생 시작

## 🐛 문제 해결

### 음성이 재생되지 않는 경우
1. **로그 확인**: `AUDIO Δ` 이벤트가 수신되는지 확인
2. **재생 로그**: `PLAY ####B @16000 Hz` 로그가 있는지 확인
3. **에이전트 설정**: ElevenLabs 대시보드에서 Voice/TTS 설정 확인

### 연결이 안 되는 경우
1. **네트워크**: 인터넷 연결 상태 확인
2. **API 키**: ElevenLabs API 키 유효성 확인
3. **권한**: 마이크 권한 허용 여부 확인

## 📁 프로젝트 구조

```
lib/
├── main.dart                          # 메인 앱 UI
├── services/
│   └── elevenlabs_realtime_service.dart  # ElevenLabs WebSocket 서비스
└── utils/
    └── app_log.dart                   # 로그 유틸리티
```

## 🔐 보안 주의사항

- API 키는 절대 공개 저장소에 커밋하지 마세요
- 프로덕션 환경에서는 환경 변수나 보안 저장소를 사용하세요
- `.gitignore`에 API 키 관련 파일들이 포함되어 있습니다

## 📄 라이선스

이 프로젝트는 MIT 라이선스 하에 배포됩니다.

## 🤝 기여

버그 리포트나 기능 제안은 이슈로 등록해 주세요.

---

**개발자**: Flutter + ElevenLabs ConvAI 통합 프로젝트
**버전**: 1.0.0
**최종 업데이트**: 2024년