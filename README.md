# Meerkat Meter

<img src="Resources/AppIconPreview.png" alt="일출을 바라보는 미어캣 두 마리" width="128">

Claude 구독, Codex, OpenRouter, LiteLLM의 사용량을 프로필별 Mac 상태바와 위젯에서 확인하는 앱이다. macOS 15 이상과 Apple Silicon을 대상으로 한다.

## 다운로드

[GitHub Releases](https://github.com/KimJaehee0725/meerkat-meter/releases)에서 개발 미리보기 DMG를 내려받아 앱을 응용 프로그램 폴더로 옮긴다. macOS 15 이상과 Apple Silicon이 필요하다. Claude 및 Codex 연동에는 각각 공식 Claude Code 또는 Codex CLI를 별도로 설치한다. 미리보기는 임시 서명되며 Apple 공증과 별도 Mac 설치 검증은 진행되지 않았다.

## 개발

Xcode와 Swift가 필요하다. `swift test --disable-sandbox`로 핵심 로직을 검증한다. `scripts/build-app.sh`로 앱을 만들고 `scripts/package-dmg.sh`로 개발용 DMG를 만든다. 빌드 산출물은 `build` 폴더에 생성된다. 이 저장소는 외부 패키지 의존성이 없다.

## 사용

앱을 실행하고 시작 안내에서 Claude 또는 Codex 프로필을 추가한다. Claude 프로필의 **Claude 로그인**을 누르면 Terminal이 열리고 Claude Code 공식 브라우저 로그인으로 이어진다. 해당 계정으로 로그인한 뒤 **Claude Code 열기**를 사용한다. 앱에서 연 세션은 프로필 전용 Claude Code 설정 폴더를 사용하며, 첫 응답 후 사용량이 전달되면 해당 프로필에 자동으로 반영한다. 여러 계정을 쓰면 계정마다 이 과정을 한 번 진행한다. 연동을 설정한 프로필은 상태바 메뉴에서도 Claude Code를 열 수 있다.

기본 터미널에서 직접 실행하는 Claude Code는 기존 방식대로 **전체 설정 → 도움말 → Claude Code 연동 설정**으로 연결할 수 있다. 기본 세션은 **Claude Code 세션 연결**에서 앱 전용 폴더를 쓰지 않는 프로필에 지정한다. 수동 값은 새 자동 데이터로 교체된다. 초기화 시간을 받지 못하면 표시하지 않는다.

앱에서 **Claude 로그인**으로 연결한 프로필은 Claude Code의 `/usage`로 자동 갱신한다. Team 플랜도 지원하며 별도 대화 세션을 열어 둘 필요는 없다. [Claude Code 명령](https://code.claude.com/docs/en/commands)

Codex 프로필에서 별도 로그인을 시작하고 공식 브라우저 로그인 화면에서 인증을 마친 뒤 갱신한다. 기존 Codex의 로그인 정보는 가져오지 않는다. 학교 조직 정책에 따라 조회가 제한되면 연결 실패로 표시한다. 모델 요청을 보내 사용량을 발생시키지 않는다.

LiteLLM은 **LiteLLM** 프로필의 **연결**에서 게이트웨이의 HTTPS Base URL과 발급 키를 입력하고 저장한다. Base URL은 `/v1`으로 끝나야 한다. 이전 개발 빌드에서 전환할 때도 한 번 입력한다. 키는 macOS 키체인에 저장하며, 앱은 해당 게이트웨이의 공유 풀 한도를 조회한다.

OpenRouter는 **OpenRouter** 프로필을 추가한 뒤 연결에서 API 키를 저장한다. 일반 키는 해당 키의 지출 한도와 잔액을 표시하고, 한도가 없으면 누적 사용액을 표시한다. 관리 키는 계정 전체의 크레딧 잔액을 조회한다. 키는 macOS 키체인에 저장하며 사용량 조회는 모델 요청을 보내지 않는다. [키 조회 API](https://openrouter.ai/docs/api/api-reference/api-keys/get-current-key) [크레딧 조회 API](https://openrouter.ai/docs/api/api-reference/credits/get-credits)

상태바에는 서비스 마크와 5시간 한도 수치를 표시한다. 주간 또는 월간 한도가 소진되면 수치 자리에 느낌표를 표시한다. LiteLLM에 5시간 한도가 없으면 가장 많이 사용한 공유 풀 한도 수치를 표시하고, OpenRouter는 USD 금액을 표시한다. 프로필 이름과 모든 한도는 상태바 항목을 눌러 확인한다. 숫자의 사용량 또는 잔여량 표시는 프로필에서 선택할 수 있다.

위젯은 바탕화면의 위젯 편집 화면에서 Meerkat Meter를 검색해 추가한다. 작은 위젯은 한 프로필, 중간과 큰 위젯은 선택한 여러 프로필을 표시한다. 자동 표시 갱신은 macOS가 조절한다. 갱신 버튼은 실행 중인 앱에 조회를 요청한다.

## 현재 제한

Claude의 브라우저 자동 갱신은 제공하지 않는다. 검증되지 않은 화면 제어나 세션 토큰 조회를 수행하지 않는다. Claude Code가 같은 데이터를 반복 전달하면 관측 시각을 갱신하지 않아 오래된 값이 최신으로 보이지 않도록 한다.

실제 서비스 계정의 인증은 사용자가 직접 완료해야 한다. Claude Code는 프로필별 인증을 관리한다. Claude 프로필을 삭제하면 Meerkat 연동과 사용량을 지우고 Claude Code의 로그인과 대화 기록은 보존한다. 현재 값과 진단 기록은 해당 Mac에만 저장한다. 진단은 고정된 이벤트 코드만 기록하고 7일 뒤 삭제한다. Codex의 별도 인증 파일은 앱 전용 폴더에 제한된 권한으로 저장하며, 프로필 삭제 시 함께 지운다.

앱은 Apple 개발자 서명과 공증을 받지 않은 개발용 패키지다. 정식 배포 전 실행과 위젯 등록 검증이 필요하다. [패키징 문서](docs/packaging.md)에 검증 상태를 기록한다. GitHub 업데이트 확인을 사용하려면 설정에 실제 공개 저장소를 `owner/repository` 형식으로 입력해야 한다.

소스코드는 MIT 라이선스다. Codex 등 외부 구성 요소에는 각 라이선스가 적용된다. 공식 서비스와 제휴하거나 공식적으로 인증받은 앱이 아니다.
