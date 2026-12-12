# K.Y.O.R.A — 아이패드·아이폰 완전 로컬 에이전틱 AI

> "Wake up Kyora." — "Kyora at your service, sir."

> 예전 이름은 Jarvis였습니다. 이미 설치한 앱의 기록·모델·단축어가 그대로 이어지도록 프로젝트 폴더(`Jarvis.swiftpm`)와 번들 ID는 바꾸지 않았고, 예전 `jarvis://` 링크도 계속 작동합니다. 파일 앱의 `Jarvis` 폴더는 첫 실행 때 `Kyora`로 옮겨집니다.

클라우드·유료 서비스·PC 없이 **아이패드/아이폰 안에서만** 동작하는 영국 숙녀 집사형 에이전트 AI입니다. 처음 한 번 Wi-Fi로 음성·모델 파일을 받은 뒤에는 완전히 오프라인으로 작동합니다.

- **신경 코어**: 시냅스 구성요소를 가진 새 퍼셉트론(단기가소성·지연·수상돌기·3요인 학습)으로 만든 **206,158,430,208개** 퍼셉트론의 3D 뇌. 소뇌·대뇌 피질·시상과 기저핵·해마·편도체·시상하부·뇌간이 AI의 출력(무엇을 보고, 어떻게 행동하고, 얼마나 길고 어떤 속도로 말할지)을 제어하도록 학습합니다.
- **대화**: Apple Intelligence 온디바이스 모델(기본) + 선택형 Qwen3 4B "심층 사고"(자체 Swift/Metal 런타임).
- **바이브 코딩 스탯(실측)**: 설정 › 바이브 코딩 스탯. JavaScript 과제 24개(쉬움·보통·어려움 각 8개)를 기기 안 모델이 직접 풀고, 모델이 보지 못한 숨겨진 테스트 146개로 채점한 실제 통과율만 표시합니다. 손으로 넣은 숫자나 추정치는 없고, 클라우드 모델(예: Opus 5.5)은 실행하지 않으므로 비교 수치도 표시하지 않습니다. 과제와 정답 검증은 `tools/bench/`(생성: `node tools/bench/gen.mjs`)에 있습니다.
- **음성**: 한국어·영어 동시 인식, "wake up Kyora" 웨이크, 말하는 도중 끼어들기, Kokoro 영국 여성 뉴럴 음성(Emma)에 로봇 에코 질감.
- **홀로그램 UI + 3D 작업 공간**: 마우스 드래그·스크롤 확대, 카메라 손동작(집어서 이동, 양손으로 확대), 복제, 내보내기, 바탕화면 저장.
- **자세한 요청 그대로 3D 설계**: "금색 바퀴 6개와 스포일러가 달린 빨간 스포츠카"처럼 부품별 색·개수·추가/제외 부품·재질·크기·스타일을 한국어/영어로 읽어 30종 파라메트릭 설계(20종 기본 도형, 실제 재질)로 만들고, "바퀴를 금색으로 바꿔"처럼 부품 단위로 수정합니다. 라이브러리에 없는 것은 Apple Intelligence가 부품 단위로 설계합니다([가이드 7-1장](docs/SETUP.ko.md)).
- **에이전트**: 앱 실행, 웹 검색·브라우저 제어, 웹 음악, 캘린더·미리 알림·연락처·파일, 손전등·밝기·음량·타이머, 단축어 브리지로 시스템 설정과 다른 앱까지.
- **전 기록**: 명령·작업·대화·설명(오류/답변/과정/소요 시간)·옵션·추천·생성 파일·워크플로 체크포인트를 모두 저장(파일 앱 › Kyora).

## 빠른 시작 (아이패드, PC 불필요)

1. Swift Playgrounds 4.7 이상 설치, 아이패드는 iPadOS 26 이상 + Apple Intelligence 켜기.
2. 이 저장소(브랜치 `claude/ios-ipad-jarvis-agent-db6yyi`)를 **Download ZIP** → 파일 앱에서 압축 해제.
3. **`Jarvis.swiftpm`** 을 열고 ▶︎ 실행 → 온보딩에서 권한 허용·Kokoro 음성 내려받기. 화면 맨 위 상태줄의 **BUILD 번호**(예: `BUILD 2026.12.05-a`)로 최신 버전이 실행 중인지 확인하십시오. 예전에 받은 같은 이름의 프로젝트가 Swift Playgrounds에 남아 있으면 그쪽이 열릴 수 있으니, 옛 프로젝트는 지우고 새로 여십시오.
4. 그냥 말씀하시거나 입력하십시오. 권한을 허용하면 쿄라는 **처음부터 깨어 있고 계속 듣습니다**(버튼을 누르고 있을 필요가 없습니다). 듣기가 꺼져 보이면 입력줄의 **말하기(TALK) 버튼을 한 번** 누르면 바로 듣기 시작합니다. "Wake up Kyora"와 오른쪽 아래 주황색 **비상 웨이크 버튼**도 그대로 동작합니다.
5. **글자 입력 — 쿄라 키보드**: iPadOS 27에서 Swift Playgrounds로 실행한 앱은 입력칸을 눌러도 **시스템 키보드가 나타나지 않습니다**(Apple이 확인한 Swift Playgrounds·iPadOS 27 호환성 문제이며, Apple 공식 예제 앱도 같습니다). 그래서 쿄라는 입력칸을 누르고 시스템 키보드가 뜨지 않으면 **자체 화면 키보드**를 띄웁니다. 한글(두벌식, 자동으로 글자 조합)·영문·숫자/기호를 지원하고, 붙여넣기 키와 보내기 키가 있습니다. 대화창과 스튜디오(바이브 코딩)의 모든 입력칸에서 쓸 수 있습니다. 입력칸 옆의 ⌨︎ 버튼으로 언제든 켜고 끌 수 있고, 붙여넣기와 Apple Pencil 손글씨(Scribble)도 됩니다.
6. 입력이나 음성이 반응하지 않으면 입력창 바로 위의 **상태줄(🩺 표시)을 누르십시오.** **입력 점검** 화면이 열려 마이크·음성 인식 권한, 듣기 상태, 사용 중인 음성 인식기, 마이크 신호, 마지막으로 알아들은 시각, 오류, 입력창 크기, 키보드 위치를 바로 보여 주고, 별도의 시스템 입력칸으로도 쿄라에게 보낼 수 있습니다. 이 화면을 캡처해 보내 주시면 원인을 정확히 고칠 수 있습니다.

앱 밖에서 깨우기(Siri·AssistiveTouch), 자동 실행에 가까운 설정, 바탕화면 자동화, 아이폰 설치 방법은 **[docs/SETUP.ko.md](docs/SETUP.ko.md)** 에 있습니다.

## 말해 보기

| 한국어 | English |
|---|---|
| 3D 공간 열어줘 · 빨간 큐브 세 개 만들어 · 두 번 복제해 | Open the 3D space · Make three red cubes · Clone it twice |
| 두 배로 키워 · 왼쪽으로 30cm 옮겨 · 헬멧 만들어 | Make it twice as big · Move it left 30 cm · Build a helmet |
| 손 인식 켜 / 꺼 · 배경화면으로 저장해 · 모델 내보내기 | Hand tracking on / off · Set as wallpaper · Export the model |
| 아이유 노래 틀어줘 · 일시정지 · 다음 곡 | Play Bohemian Rhapsody · Pause · Next song |
| 서울 날씨 검색해줘 · 카카오톡 열어줘 · 5분 타이머 | Search for ramen in Seoul · Open Spotify · Timer for 5 minutes |
| 마이크 꺼 · 음성 꺼 · 심층 사고 켜 · 천천히 말해 | Mute the mic · Text only · Deep think on · Speak slower |
| 기록 보여줘 · 신경망 보여줘 · 하던 작업 계속해 | Show history · Show the neural core · Resume the task |
| 카메라 켜 · 뭐가 보여? · 이거 읽어줘 · 손가락 몇 개야? · 후면 카메라로 바꿔 | Turn on the camera · What do you see? · Read this · How many fingers? · Use the back camera |
| 화면 공유해줘 · 화면에 뭐가 있어? · 화면 공유 중지 | Share my screen · What's on my screen? · Stop sharing |
| (파일 첨부 +) 이 문서 요약해줘 · 이 사진에 뭐가 있어? · json으로 바꿔줘 · exe로 만들어줘 | (attach a file +) Summarise this · What's in this picture? · Convert this to json · Turn it into an exe |
| 스튜디오 열어 · 파란 뱀 게임 만들어줘 · 뱀을 더 빠르게 하고 타이머 추가해 | Open the studio · Make a snake game with a blue snake · Make the snake faster and add a timer |
| 오목 게임 만들어줘 · 2048 게임 만들어줘 · 어려운 틱택토 · 블록 쌓기 게임 | Make a gomoku game · Make a 2048 game · A hard tic-tac-toe · A falling blocks game |
| 할 일 목록 앱 만들어줘 · 공학용 계산기 · 뽀모도로 타이머 · 메모장 앱 | Make a to-do list app · A scientific calculator · A pomodoro timer · A notes app |
| (스튜디오 터미널) ai 할 일 목록 앱 만들어줘 · fix · explain game.js | (studio terminal) ai make a to-do list app · fix · explain game.js |
| 자가 진단해 · 스스로 점검해 · 제대로 작동하고 있어? | Run a self check · Diagnose yourself · Are you working properly? |
| 고양이가 나비를 쫓는 픽셀 아트 영상 만들어줘 · 노을 지는 바닷가 강아지 3D 애니메이션 만들어 줘 | Make a pixel art video of a cat chasing a butterfly · A 3D animation of a dog on a beach at sunset |
| 성으로 걸어가는 기사 HD-2D 영상 · 밤 도시를 달리는 자동차 실사 영상 · 실제 사진으로 바다 영상 만들어줘 | An HD-2D video of a knight walking to a castle · A realistic video of a car in a city at night · A video of the ocean with real photos |
| (영상을 만든 뒤) 더 길게 해줘 · 밤으로 바꿔줘 · 3D로 바꿔줘 · 내레이션 넣어줘 · 영상 스튜디오 열어 | (after a video) Make it longer · Now at night · Make it 3D · Add narration · Open the video studio |

복합 명령("3D 공간 열고 큐브 만들어서 복제해")과 자유로운 표현도 처리합니다. 화면의 모든 버튼은 같은 명령을 실행합니다.

**보기·공유·첨부:** 채팅 입력줄의 **＋(첨부)** 버튼으로 파일·사진·동영상을 붙이거나(파일을 채팅창에 끌어다 놓아도 됩니다) 실시간 카메라 비전과 화면 공유를 켭니다. 첨부한 파일은 다음에 입력하거나 말하는 메시지와 함께 전달됩니다. 사진(사물·글자·QR), PDF(스캔본은 OCR), Word·Excel·PowerPoint·OpenDocument·EPUB, 텍스트·코드, 음성·동영상(기기 안 음성 인식), 프로그램·압축 파일·ROM(분석)을 모두 기기 안에서 읽습니다. 질문은 파일 내용을 바탕으로 답하고, 변환·패치·수정 요청은 스튜디오가 처리해 결과 파일을 돌려줍니다.

**스튜디오 템플릿(Apple Intelligence 없이도 바로 만듦):** 뱀, 벽돌깨기, 패들 대결(2인용 가능), 스카이 호퍼, 슈팅(보스·아이템), 무한 달리기, 피하기, 플랫포머, 기억력 카드, 틱택토·오목(컴퓨터 대전·2인용), 숫자 합치기(2048 방식), 블록 드롭(떨어지는 블록 퍼즐), 그리고 앱: 할 일 목록, 계산기(공학용 포함), 타이머·스톱워치·뽀모도로, 메모장. 요청에 담긴 색·속도·목숨·레벨·시간 제한·난이도를 반영하고, 각 제품은 자체 테스트를 통과해야 완성으로 보고합니다.

**코딩 에이전트:** 검증된 템플릿이 없는 요청, 터미널의 `ai`·`fix` 명령, 코드 파일을 첨부한 수정 요청은 기기 안 Apple Intelligence 코딩 에이전트가 맡습니다. 에이전트는 파일을 만들거나 고친 뒤 WebKit에서 직접 실행해 오류와 자체 테스트를 확인하고, 실패한 내용을 다음 시도에 반영합니다(최대 6회). 그래도 남은 문제는 그대로 알려 드립니다. Apple Intelligence가 없는 기기에서도 템플릿 제품은 계속 만들 수 있습니다.

**누구에게 하는 말인지 구분:** 깨어 있는 동안 Jarvis는 들리는 말이 자신에게 한 말인지, 옆 사람·통화 상대에게 한 말인지 스스로 판단해 자신에게 한 말에만 답합니다. 호칭("민수야", "엄마,", "Sarah,"), 명령·질문 형태, 잡담·맞장구, 직전 대화의 흐름(방금 Jarvis가 물어본 것에 대한 대답인지), 사용자 목소리와의 일치(기기 안에서 학습), 통화 중 여부, 선택하면 화면을 보고 말하는지(전면 카메라, 영상은 저장하지 않음)를 함께 봅니다. "쿄라"라고 부르면 언제나 답합니다. 잘못 판단하면 "너한테 한 말이야 / I was talking to you"(놓친 말을 바로 실행하고 배움) 또는 "너한테 한 말 아니야 / I wasn't talking to you"라고 말하거나 채팅의 **제게 하신 말** 버튼을 누르십시오. 설정 → **누구에게 하는 말인지 구별**에서 똑똑하게 / 이름 부를 때만 / 모든 말 중에 고르고, 배운 것을 초기화할 수 있습니다.

**영상 만들기 (API·키 없이 기기 안에서):** "○○ 영상 만들어줘"라고 말하거나 쓰면 영상 스튜디오가 요청을 스토리보드로 바꾸고, 그림·음악·효과음·내레이션까지 아이패드 안에서 만들어 MP4로 완성합니다. 스타일은 **2D 카툰**(벡터, Core Graphics), **2D 픽셀 아트**, **HD-2D**(픽셀 캐릭터가 조명·심도 효과가 있는 3D 디오라마 안에서 움직임), **3D 애니메이션**(셀 셰이딩·외곽선), **실사풍**(물리 기반 재질·그림자·안개·블룸) 다섯 가지이며, 3D 스타일은 GPU(SceneKit)로 그립니다. 등장 캐릭터 51종(동물·사람·탈것·판타지)은 관절이 있는 3D 모델로 걷고·날고·헤엄치고, 장소 20곳(우주·바닷속·해변·숲·설산·도시·성·던전·화산 등)과 아침·노을·밤, 비·눈·안개를 반영합니다. 음악은 장르·분위기에 맞춰 새로 작곡·합성하고, 내레이션은 영어는 신경망 영국 음성, 한국어는 시스템 음성으로 녹음해 섞습니다. 인터넷이 되면 **실제 사진**(NASA·Openverse·위키미디어 공용·인터넷 아카이브의 재사용 가능한 무료 공개 자료, 끝에 출처 표시)이나 **기기 안 이미지 생성**(Image Playground, Apple Intelligence 기기)으로 만들 수도 있습니다. 만든 영상은 품질 검사(빈 화면, 너무 어둡거나 밝은 장면, 멈춘 장면, 소리 문제)를 거치고, 문제가 있으면 보정해 한 번 더 만듭니다. 결과는 영상 스튜디오에서 바로 재생·사진 앱 저장·공유할 수 있고, 파일 앱 › Kyora › Videos에 자막(.srt)과 함께 남습니다. 만든 뒤에는 "더 길게", "밤으로", "3D로 바꿔줘"처럼 "영상"이라는 말 없이도 고칠 수 있습니다.

**자가 진단·자가 수리:** "자가 진단해"라고 하면 권한(마이크·음성 인식·카메라·사진), 한국어·영어 음성 인식기, 듣기, Apple Intelligence, 음성, 저장 공간, 이번·지난 세션의 멈춤과 비정상 종료, 발열·저전력 모드를 점검합니다. 멈춘 듣기, 영상이 끊긴 카메라, iOS가 끊은 화면 공유처럼 바로 고칠 수 있는 것은 그 자리에서 고칩니다. 나머지는 고칠 설정 위치와 함께 채팅에 정리합니다.

## iOS가 허용하지 않는 부분

전원을 켜면 앱이 자동 실행되는 기능, 다른 앱 위에 임의의 버튼을 띄우는 기능, 시스템 바탕화면 직접 변경, 다른 앱 데이터에 대한 전면 접근, 2000억 개 퍼셉트론 전체의 동시 계산은 **iOS(또는 기기 메모리)가 허용하지 않습니다.** Jarvis는 각각을 공식적으로 가능한 가장 가까운 방법(단축어 자동화, AssistiveTouch·PiP, 사진 앨범+배경화면 자동화, 단축어 브리지, 절차적 연결)으로 구현했습니다. 요구사항별 대조표: **[docs/LIMITATIONS.ko.md](docs/LIMITATIONS.ko.md)**

## 구조

```
Jarvis.swiftpm/                 ← Swift Playgrounds에서 여는 앱 (iPad·iPhone 겸용, iOS 26+)
  Package.swift, Info-Extra.plist
  Sources/KyoraCore/            모듈 1: 플랫폼 독립 핵심(리눅스·macOS에서 단위 테스트)
    Neuro/                      시냅스 퍼셉트론, 3D 격자, 절차적 연결, 뇌 영역, 출력 제어기
    Language/                   한/영 명령 문법, 웨이크워드, 언어 감지, 숫자·시간 파싱
    Agent/  Gesture/  Audio/    워크플로·페르소나·추천, 손동작 해석, 음성 활동 감지
    TTS/  LM/  Space/           영국식 G2P, Qwen3 런타임(CPU·Metal), 3D 메시·장면
  Sources/AppModule/            모듈 2: 앱(KyoraCore를 import)
    App · Agent · LLM · Voice · Tools · Memory · Hologram · Space3D · Presence · Support …
Package.swift, Tests/           개발용 테스트 패키지 (swift test)
tools/reference/                NumPy·HF tokenizers 참조 데이터 생성 스크립트
docs/                           아키텍처·설정·단축어·제약 문서
```

자세한 설계(퍼셉트론 수식, 격자 개수, 뇌 루프, 런타임): **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**

## 개발·검증

```bash
swift test          # 67개 단위 테스트 (신경 코어, 문법, G2P, 3D, Qwen3 런타임 vs NumPy·HF 참조)
```

GitHub Actions가 매 커밋마다 리눅스·macOS 단위 테스트, **Swift Playground 4.7과 같은 세대의 컴파일러(Xcode 26.2·26.3·26.4, Swift 6.2.x)로 실기기용 빌드**, 최신 Xcode로 iOS 시뮬레이터용 빌드, iPad 시뮬레이터 실행 테스트를 수행합니다. 실행 테스트는 첫 화면(온보딩)을 캡처한 뒤, 앱에 실제 명령 4개("open the 3D space" → "make three red cubes" → "clone it twice" → "파란 구 만들어줘")를 입력해 문법 → 신경 코어 → 실행기 → RealityKit 3D 장면까지 끝까지 동작하는지 로그와 스크린샷으로 확인합니다(실행 인수 `-JarvisScript "명령1 || 명령2"`).

## 사용한 공개 모델·데이터 (모두 기기에 1회 다운로드)

| 구성 | 출처 | 라이선스 |
|---|---|---|
| Kokoro-82M Core ML (영국 여성 음성 `bf_emma` 등) | [aufklarer/Kokoro-82M-CoreML-INT8](https://huggingface.co/aufklarer/Kokoro-82M-CoreML-INT8), 원본 [hexgrad/Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) | Apache-2.0 |
| 영국식 발음 사전 gb_gold / gb_silver | [hexgrad/misaki](https://github.com/hexgrad/misaki) | Apache-2.0 |
| 심층 사고 모델(선택) | [mlx-community/Qwen3-4B-Instruct-2507-4bit](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit), [Qwen3-1.7B-4bit](https://huggingface.co/mlx-community/Qwen3-1.7B-4bit) | Apache-2.0 |
| 대화 기본 모델 | Apple Foundation Models (iOS 내장) | Apple |

"Kyora"는 이 개인 프로젝트에서 사용자가 지정한 비서 이름이며, 홀로그램 디자인은 영화 에셋을 쓰지 않은 독자 디자인입니다.
