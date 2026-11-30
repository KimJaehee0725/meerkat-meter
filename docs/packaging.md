# macOS 패키징

macOS 15 이상, Apple Silicon, Xcode 명령줄 도구가 필요하다. `scripts/build-app.sh`는 `build/Meerkat Meter.app`을 만든다. `scripts/package-dmg.sh`는 앱과 Applications 바로가기가 포함된 `build/Meerkat-Meter.dmg`를 만든다. 실행 환경이 디스크 이미지 생성을 제한하면 일반 터미널에서 실행한다.

이 패키지는 개발용이다. 앱과 확장은 임시 서명되며 Apple 인증 및 공증이 없다. Gatekeeper가 실행을 차단할 수 있다. WidgetKit 확장과 App Intents 메타데이터를 함께 빌드한다. 샌드박스 확장은 사용량 파일만 읽고, 별도의 요청 파일만 읽고 쓸 수 있도록 홈 상대경로 임시 예외를 사용한다. 이 예외는 별도 ad hoc 서명 샌드박스 시험 앱에서 검증했다. 위젯은 앱이 만든 요청 파일에 선택된 ID와 요청 ID, 시각을 기록한다. 작은 위젯에는 첫 프로필을 표시하며 중간과 큰 위젯에는 선택한 프로필을 모아 표시한다.

별도 Mac에서 DMG를 설치하여 위젯 등록, 프로필 선택, 버튼으로 요청된 갱신, 앱 종료 및 재시작, 잠자기 복귀를 확인해야 한다. 위젯 표시 갱신 시점은 시스템이 결정한다. 이 검증을 통과한 후 안정 버전을 배포한다.

Codex 공식 바이너리가 `Resources/vendor/codex`에 있으면 `Resources/bin/codex`로 포함하며 제공된 LICENSE와 NOTICE도 복사한다. 공개 배포 전에는 바이너리의 전체 의존성 고지를 별도 확인해야 한다.

참고: [Apple App Sandbox 임시 예외](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html), [Apple 위젯 데이터 공유](https://developer.apple.com/documentation/widgetkit/developing-a-widgetkit-strategy).

`scripts/fetch-codex.sh`는 수동 실행 시 공식 0.172.0 릴리스와 해당 태그의 LICENSE, NOTICE를 받아 SHA-256을 검증한다. 네트워크 다운로드는 빌드 중 자동 실행하지 않는다. `scripts/check-release.sh`는 앱 서명, 위젯 메타데이터, 식별자, Codex 해시와 일부 비밀정보 패턴을 점검한다. 이 검색은 모든 비밀정보를 찾는 검사가 아니다.

출시 점검은 별도 Mac의 설치본에서 확인한 증거를 JSON 파일에 기록한 후 `MEERKAT_MANUAL_QA_RECORD=파일경로 scripts/check-release.sh`로 실행한다. JSON의 `installed_dmg`, `widget_registration`, `profile_selection`, `refresh_button`, `app_restart`, `wake`, `dependency_notices`는 각각 확인 환경과 결과를 설명하는 비어 있지 않은 문자열이다. 스크립트는 기록의 존재만 확인하며 내용의 사실 여부를 검증하지 않는다.

개발 Mac에서 사용자가 갤러리에서 위젯을 추가했고, 설치본에서 위젯 버튼을 눌러 실제 Codex 사용량을 갱신했다. 최종 DMG 체크섬과 내부 앱의 서명이 유효했으며, DMG와 현재 설치본의 위젯 실행 파일 해시가 일치했다. 상세 결과는 [검증 기록](검증결과.md)에 있다.

GitHub 미리보기는 `MEERKAT_BUNDLE_CODEX=0 scripts/package-dmg.sh`로 만들고 마운트한 앱을 `MEERKAT_PUBLIC_PREVIEW=1 scripts/check-release.sh "경로/Meerkat Meter.app"`으로 점검한다. 이 패키지는 별도로 설치한 공식 Codex CLI를 사용한다.
