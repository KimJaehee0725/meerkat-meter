# 서비스별 연결 가이드

Meerkat Meter에서 Claude, Codex, LiteLLM, OpenRouter를 연결하는 방법입니다. 화면은 앱의 한국어 설정을 기준으로 합니다. 아래 캡처는 로그인 또는 키 저장 전의 예시 화면입니다.

- [Claude](#claude)
- [Codex](#codex)
- [LiteLLM](#litellm)
- [OpenRouter](#openrouter)

## 프로필 추가

1. Meerkat Meter를 열고 설정을 엽니다. 처음 실행할 때는 **시작 안내**에서 바로 서비스를 선택할 수 있습니다.
2. 설정 사이드바 아래의 **`+`**를 누르고 연결할 서비스를 선택합니다.
3. 새 프로필을 선택합니다. 같은 서비스의 계정이 여러 개라면 프로필을 각각 만들고 **이름**을 바꿔 구분합니다.

![시작 안내에 표시된 Claude, Codex, LiteLLM, OpenRouter 추가 버튼](screenshots/add-profile.png)

## Claude

1. 공식 Claude Code CLI를 설치합니다. 터미널에서 `claude --version`이 버전을 표시하는지 확인합니다. [Claude Code 설치 안내](https://code.claude.com/docs/en/quickstart)
2. Meerkat Meter의 **Claude** 프로필에서 **연결 → Claude 로그인**을 누릅니다. Terminal이 열리고 브라우저에서 Claude 로그인이 시작됩니다.
3. 브라우저에서 이 프로필에 사용할 Claude 계정으로 인증합니다. 여러 계정이나 조직을 쓰는 경우 의도한 계정을 선택합니다.
4. Meerkat Meter로 돌아와 **현재 상태 → 지금 갱신**을 누릅니다. **5h**, **7d**, **마지막 갱신**이 표시되는지 확인합니다.
5. 다음 조회부터는 앱의 자동 갱신을 사용합니다. **Claude Code 열기**는 해당 계정으로 대화를 시작할 때 누릅니다. 로그인 후 사용량 조회는 백그라운드에서 진행됩니다.

![Claude 프로필의 Claude 로그인 버튼과 Claude Code 열기 버튼](screenshots/connect-claude.png)

**갱신이 실패하면** 이 프로필의 **Claude 로그인**을 다시 눌러 브라우저 인증을 마친 뒤 **지금 갱신**을 누릅니다. Pro와 Team 계정에서 백그라운드 조회를 확인했습니다.

## Codex

1. 공식 Codex CLI를 설치합니다. 터미널에서 `codex --version`이 버전을 표시하는지 확인합니다. 공개 미리보기에는 CLI가 포함되어 있지 않습니다. [Codex CLI 설치 안내](https://developers.openai.com/codex/cli)
2. Meerkat Meter의 **Codex** 프로필에서 **연결 → Codex 로그인**을 누릅니다.
3. 열린 브라우저에서 조회할 ChatGPT 계정으로 인증을 완료합니다. Meerkat Meter는 프로필별로 별도 로그인 환경을 사용합니다.
4. 앱으로 돌아와 **현재 상태 → 지금 갱신**을 누릅니다. 계정이 제공하는 5시간 한도, 주간 한도, 초기화 시각 중 확인 가능한 항목이 표시됩니다.

![Codex 프로필의 연결 섹션과 Codex 로그인 버튼](screenshots/connect-codex.png)

**브라우저가 열리지 않으면** 현재 미리보기 버전과 Codex CLI 설치 상태를 확인합니다. Homebrew 또는 npm으로 설치한 Codex CLI는 실행 환경에서 Node.js를 찾을 수 있어야 합니다. 인증 후에도 조회가 실패하면 연결할 계정과 조직 정책을 확인합니다.

## LiteLLM

1. 게이트웨이 운영자가 제공한 **HTTPS Base URL**과 **발급 API 키**를 준비합니다. 예시 주소는 `https://gateway.example/v1`입니다.
2. Meerkat Meter의 **LiteLLM** 프로필에서 **연결 → Base URL**에 실제 주소를 입력합니다. 주소는 `/v1`으로 끝나야 합니다. `/key/info`, `/user/info`, `/usage` 같은 조회 경로는 주소에 붙이지 않습니다.
3. **포털 발급 API 키**에 키를 붙여 넣고 **키 저장 및 갱신**을 누릅니다. 입력한 키는 macOS 키체인에 저장됩니다.
4. **키 상태**에 **키체인에 저장됨**이 표시되는지 확인합니다. 이어서 **현재 상태**에서 공유 풀 한도와 **마지막 갱신**을 확인합니다.

![LiteLLM 연결의 Base URL, 포털 발급 API 키, 키 저장 및 갱신 버튼](screenshots/connect-litellm.png)

**조회가 실패하면** Base URL과 해당 게이트웨이에서 발급한 키가 서로 맞는지 확인합니다. 저장된 키의 게이트웨이를 바꾸려면 **저장된 키 삭제** 후 새 주소와 새 키를 입력합니다.

## OpenRouter

1. 어떤 값을 볼지 정하고 그에 맞는 키를 준비합니다.
   - **일반 API 키**는 해당 키의 지출 한도와 남은 금액을 조회합니다. 한도가 없는 키는 누적 사용액을 표시합니다. [OpenRouter 키 조회 문서](https://openrouter.ai/docs/api/api-reference/api-keys/get-current-key)
   - **관리 키**는 계정 전체 크레딧 잔액을 조회합니다. [OpenRouter 크레딧 조회 문서](https://openrouter.ai/docs/api/api-reference/credits/get-credits)
2. Meerkat Meter의 **OpenRouter** 프로필을 선택합니다. 키가 필요하면 **연결 → OpenRouter 키 설정 열기**를 누릅니다.
3. **OpenRouter API Key**에 키를 붙여 넣고 **키 저장 및 갱신**을 누릅니다. 입력한 키는 macOS 키체인에 저장됩니다.
4. **키 상태**에 **키체인에 저장됨**이 표시되는지 확인합니다. **현재 상태**에 키 한도 잔액, 키 사용액, 또는 계정 크레딧 잔액이 USD로 표시됩니다. **OpenRouter 크레딧 보기**에서 OpenRouter의 크레딧 화면을 열 수 있습니다.

![OpenRouter 연결의 보안 API 키 입력란, 키 저장 및 갱신 버튼, 키 설정 링크](screenshots/connect-openrouter.png)

**계정 크레딧이 보이지 않으면** 일반 키로 연결했는지와 관리 키에 크레딧 조회 권한이 있는지 확인합니다. 키는 **키 교체 및 갱신**으로 바꿀 수 있습니다.

![OpenRouter 예시 프로필에 표시된 키 한도 잔액, 사용액, 한도와 갱신 시각](screenshots/check-usage.png)

*사용량 화면의 수치는 예시 데이터입니다.*
