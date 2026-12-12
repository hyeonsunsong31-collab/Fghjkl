// Help (Hologram/Panels.swift HelpPanel): what to say, by topic. A line that starts with a quoted
// command runs it when clicked. The lines about the iPad's own hardware (the torch, the Shortcuts
// bridge) name what the PC does instead; the PC's keys are added under waking.
import { HUDLabel } from '../hud/Holo';
import { Holo, rounded } from '../hud/holoTheme';
import { act, useKyora } from '../store';
import { PanelContainer } from './common';

const KO: [string, string[]][] = [
  ['깨우기', ['"Wake up Kyora" / "쿄라 일어나"', '비상 웨이크 버튼(화면 오른쪽 아래)', '"잘 자" → 대기', 'Ctrl+Alt+K → 글로 입력 · Ctrl+Alt+Space → 앞으로 가져오기']],
  ['3D 설계', ['"금색 바퀴 6개와 스포일러가 달린 빨간 스포츠카 만들어"', '"파란 지붕에 굴뚝 있는 이층집" · "탑 6개인 성" · "눈이 빨간 로봇"',
    '만든 뒤 고치기: "바퀴를 금색으로 바꿔" · "굴뚝 추가해" · "스포일러 빼줘" · "다리 두 개 더"',
    '"높이 2미터" · "나무 의자" · "유리 탁자" · "홀로그램 모드" / "실사 모드"']],
  ['3D 공간', ['"3D 공간 열어줘"', '"빨간 큐브 세 개 만들어" · "헬멧 만들어"', '"세 번 복제해" · "두 배로 키워" · "왼쪽으로 30cm 옮겨"',
    '마우스 왼쪽 드래그로 이동, 가리킨 채 스크롤로 확대/축소', '"손 인식 켜" → 엄지·검지로 집어 이동, 양손 간격으로 크기 조절',
    '"배경화면으로 저장해" · "모델 내보내기"']],
  ['영상', ['"고양이가 나비를 쫓는 픽셀 아트 영상 만들어줘"', '"노을 지는 해변 강아지 3D 애니메이션" · "성으로 걷는 기사 HD-2D 영상" · "실사풍 밤 도시 자동차 영상"',
    '"실제 사진으로 바다 영상" · "내레이션 넣어줘" · "10초" · "세로 영상"', '만든 뒤 고치기: "더 길게" · "밤으로 바꿔줘" · "3D로 바꿔줘"']],
  ['음악·웹', ['"아이유 노래 틀어줘" · "일시정지" · "다음 곡"', '"서울 날씨 검색해줘" · "브라우저 열어"']],
  ['기기', ['"카카오톡 열어줘" · "음량 30%" · "밝기 50%"', '"5분 타이머" · "오전 7시 알람" · "엄마한테 전화해" (휴대폰과 연결)',
    '"와이파이 꺼" · "블루투스 켜" · "다크 모드"']],
  ['대화·설정', ['"심층 사고 켜" · "천천히 말해" · "목소리 루이스로 바꿔"', '"마이크 꺼" · "음성 꺼" · "기록 보여줘" · "신경망 보여줘"',
    '말하는 도중에 말씀하시면 즉시 멈추고 새 요청을 듣습니다']],
];

const EN: [string, string[]][] = [
  ['Wake', ['"Wake up Kyora"', 'Emergency wake button (bottom right)', '"Go to sleep" → standby', 'Ctrl+Alt+K → type · Ctrl+Alt+Space → bring to front']],
  ['3D design', ['"Design a red sports car with six gold wheels and a spoiler"', '"A two-storey house with a blue roof and a chimney" · "A castle with 6 towers"',
    'Refine it: "Make the wheels gold" · "Add a chimney" · "Remove the spoiler" · "Two more legs"',
    '"2 metres tall" · "a wooden chair" · "a glass table" · "Hologram mode" / "Realistic mode"']],
  ['3D space', ['"Open the 3D space"', '"Make three red cubes" · "Build a helmet"', '"Clone it twice" · "Make it twice as big" · "Move it left 30 cm"',
    'Left-click drag to move; scroll while pointing to scale', '"Hand tracking on" → pinch to grab, spread both hands to scale',
    '"Set as wallpaper" · "Export the model"']],
  ['Video', ['"Make a pixel art video of a cat chasing a butterfly"', '"A 3D animation of a dog on a beach at sunset" · "An HD-2D video of a knight" · "A realistic video of a city at night"',
    '"A video of the ocean with real photos" · "With narration" · "10 seconds" · "Vertical"', 'Then: "Make it longer" · "Now at night" · "Make it 3D"']],
  ['Music & web', ['"Play Bohemian Rhapsody" · "Pause" · "Next song"', '"Search for the best ramen in Seoul" · "Open the browser"']],
  ['Device', ['"Open KakaoTalk" · "Volume 30%" · "Brightness 50%"', '"Timer for 5 minutes" · "Alarm at 7am" · "Call mum" (Phone Link)',
    '"Turn off Wi-Fi" · "Bluetooth on" · "Dark mode"']],
  ['Conversation', ['"Deep think on" · "Speak slower" · "Use the Lewis voice"', '"Mute the mic" · "Text only" · "Show history" · "Show the neural core"',
    "Speak while I'm talking to interrupt me with a new request"]],
];

/** The command a line starts with (its first quoted part), or null for a plain note. */
export function lineCommand(line: string): string | null {
  if (!line.startsWith('"')) return null;
  return line.split('"')[1] ?? line;
}

export function HelpPanel() {
  const ko = useKyora((s) => s.currentLanguage === 'ko');
  const sections = ko ? KO : EN;
  return (
    <PanelContainer title={ko ? '도움말' : 'Help'} icon="questionmark.circle">
      <div className="holo-scroll" style={{ flex: 1, minHeight: 0, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 12 }}>
        {sections.map(([title, lines]) => (
          <div key={title} style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <HUDLabel text={title} color={Holo.amber} size={10} />
            {lines.map((line) => {
              const command = lineCommand(line);
              return (
                <button key={line} className="holo-button" onClick={() => { if (command) void act('submit', command, 'button'); }} style={{
                  ...rounded(13), color: 'rgba(255,255,255,0.9)', background: 'none', border: 0, padding: 0, textAlign: 'left',
                  cursor: command ? 'pointer' : 'default', width: '100%',
                }}>{'• ' + line}</button>
              );
            })}
          </div>
        ))}
      </div>
    </PanelContainer>
  );
}
