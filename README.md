# Meerkat Meter

<img src="Resources/AppIconPreview.png" alt="일출을 바라보는 미어캣 두 마리" width="96">

Claude, Codex, LiteLLM, OpenRouter 사용량을 Mac 상태바와 위젯에서 확인하세요. 개인 계정과 팀 계정은 프로필을 따로 만들어 관리할 수 있습니다.

**[macOS 미리보기 DMG 다운로드](https://github.com/KimJaehee0725/meerkat-meter/releases/download/v0.1.0-preview.1/Meerkat-Meter.dmg)**

[릴리스 노트](https://github.com/KimJaehee0725/meerkat-meter/releases/tag/v0.1.0-preview.1) | [전체 버전](https://github.com/KimJaehee0725/meerkat-meter/releases)

macOS 15 이상과 Apple Silicon이 필요합니다. 현재 미리보기는 임시 서명 빌드이며, Apple 공증과 다른 Mac에서의 설치 검증이 남아 있습니다.

## 빠른 시작

1. DMG를 열고 **Meerkat Meter**를 **응용 프로그램** 폴더로 옮겨 실행합니다.
2. **시작 안내**에서 서비스를 선택해 프로필을 추가합니다. 이후에는 설정 사이드바의 **`+`**에서 계정별 프로필을 추가할 수 있습니다.

   ![시작 안내에서 Claude, Codex, LiteLLM, OpenRouter 프로필을 추가하는 버튼](docs/screenshots/add-profile.png)

3. 프로필의 **연결**에서 로그인하거나 API 키를 저장합니다. **현재 상태**에서 사용량과 마지막 갱신 시각을 확인합니다. 즉시 조회하려면 **지금 갱신**을 누릅니다.

   ![OpenRouter 예시의 키 한도 잔액, 사용액, 마지막 갱신 시각과 지금 갱신 버튼](docs/screenshots/check-usage.png)

   *OpenRouter 예시 데이터입니다.*

## 서비스별 연결

- **Claude** 공식 Claude Code CLI를 설치한 뒤 **Claude 로그인**을 누르고 브라우저에서 계정을 선택합니다. 앱에서 연결한 프로필은 대화 세션을 열어 둘 필요 없이 5시간 및 주간 사용량을 자동으로 갱신합니다. Pro와 Team 계정에서 조회를 확인했습니다. [Claude Code 설치 안내](https://code.claude.com/docs/en/quickstart)

- **Codex** 공식 Codex CLI를 설치하고 **Codex 로그인**을 누른 뒤 브라우저에서 인증합니다. 이 프로필은 별도 로그인 환경에서 계정의 사용 한도를 조회합니다. 조직 정책에 따라 조회가 제한될 수 있습니다. [Codex CLI 설치 안내](https://developers.openai.com/codex/cli)

- **LiteLLM** 게이트웨이의 HTTPS **Base URL**과 발급 키를 입력하고 **키 저장 및 갱신**을 누릅니다. Base URL은 `/v1`으로 끝나야 합니다. 앱은 공유 풀 한도를 조회합니다.

- **OpenRouter** OpenRouter API 키를 입력하고 **키 저장 및 갱신**을 누릅니다. 일반 키는 키의 지출 한도와 잔액을 조회합니다. 한도를 설정하지 않은 키는 누적 사용액을 표시합니다. 계정 전체 크레딧 잔액을 보려면 관리 키를 사용합니다. [키 조회 API](https://openrouter.ai/docs/api/api-reference/api-keys/get-current-key) [크레딧 조회 API](https://openrouter.ai/docs/api/api-reference/credits/get-credits)

## 상태바와 위젯

- **상태바**에서 서비스 마크 옆에 5시간 한도를 확인할 수 있습니다. 주간 또는 월간 한도를 소진하면 수치 자리에 `!`가 표시됩니다. LiteLLM에 5시간 한도가 없으면 공유 풀에서 가장 많이 사용한 한도를, OpenRouter는 USD 금액을 표시합니다. 항목을 누르면 프로필 이름과 상세 한도를 볼 수 있습니다.
- **위젯**은 macOS 위젯 편집 화면에서 **Meerkat Meter**를 검색해 추가합니다. 작은 위젯은 한 프로필을, 중간과 큰 위젯은 여러 프로필을 표시할 수 있습니다.
- 앱의 기본 자동 갱신 간격은 **30분**이며 설정에서 바꿀 수 있습니다. 위젯의 표시 갱신 시점은 macOS가 결정합니다. 위젯의 갱신 버튼은 실행 중인 앱에 조회를 요청합니다.

<details>
<summary>기존 Claude Code 세션 연결</summary>

터미널에서 직접 시작한 Claude Code 세션은 **전체 설정 → 도움말 → Claude Code 연동 설정**으로 연결할 수 있습니다. 세션을 연 뒤 **Claude Code 세션 연결**에서 앱 전용 로그인 환경을 쓰지 않는 Claude 프로필을 선택합니다. 사용량은 Claude Code가 상태 표시줄에 전달할 때 반영됩니다.

</details>

## 데이터 저장

LiteLLM과 OpenRouter의 API 키는 macOS 키체인에 저장합니다. 사용량과 진단 기록은 이 Mac에 보관합니다. Codex 로그인 파일은 프로필별로 분리하며 프로필을 삭제하면 함께 지웁니다. Claude Code의 인증과 대화 기록은 Claude Code가 관리합니다.

## 개발

Xcode와 Swift가 필요합니다.

```bash
swift test --disable-sandbox
scripts/build-app.sh
MEERKAT_BUNDLE_CODEX=0 scripts/package-dmg.sh
```

앱과 DMG는 `build/`에 생성됩니다. 자세한 빌드와 검증 방법은 [패키징 안내](docs/packaging.md)와 [검증 기록](docs/검증결과.md)에서 확인할 수 있습니다.

## 라이선스

소스 코드는 [MIT 라이선스](LICENSE)를 따릅니다. 서비스의 이름과 마크는 각 권리자에게 속합니다. Meerkat Meter는 독립 프로젝트입니다.
