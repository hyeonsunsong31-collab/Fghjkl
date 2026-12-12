// The command deck (Hologram/CommandDeck.swift): buttons for every function while the 3D space is open,
// on two pages (modelling, system). Each button runs the same command path as voice and text. The
// iPad's torch has no PC counterpart: its button asks for it anyway, and Kyora says so, as on a device
// without one.
import { useState } from 'react';
import { HoloPanel, HUDLabel } from '../hud/Holo';
import { Holo, css, glowFilter, mono, opacity, type RGBA } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { act, useKyoraShallow } from '../store';

interface Item { icon: string; en: string; ko: string; active?: boolean; tint?: RGBA; action: () => void }

/** HoloButton(compact: true). */
function HoloButton({ item, label }: { item: Item; label: string }) {
  const [pressed, setPressed] = useState(false);
  const tint = item.tint ?? Holo.cyan;
  const active = !!item.active;
  return (
    <button className="holo-button" aria-label={label} onClick={item.action}
      onPointerDown={() => setPressed(true)} onPointerUp={() => setPressed(false)} onPointerLeave={() => setPressed(false)}
      style={{
        minWidth: 52, minHeight: 46, padding: '0 6px', borderRadius: 10, border: 0, cursor: 'pointer',
        display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', gap: 3,
        color: active ? css(tint) : css(Holo.ice, 0.9), background: active ? css(tint, 0.18) : 'rgba(255,255,255,0.03)',
        boxShadow: `inset 0 0 0 ${active ? 1.4 : 1}px ${css(tint, active ? 0.9 : 0.28)}`,
        transform: pressed ? 'scale(0.94)' : undefined, transition: 'transform .08s',
      }}>
      <span style={{ filter: glowFilter(active ? tint : opacity(tint, 0.5), active ? 10 : 4), display: 'grid' }}><Icon name={item.icon} size={16} /></span>
      <span style={{ ...mono(9, 'semibold'), whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis', maxWidth: 76 }}>{label}</span>
    </button>
  );
}

export function CommandDeck({ renderStyle }: { renderStyle: 'auto' | 'hologram' | 'solid' }) {
  const j = useKyoraShallow((x) => ({
    ko: x.currentLanguage === 'ko', hands: x.handTrackingEnabled, music: x.musicPlaying, panel: x.activePanel,
    deep: x.deepThinkEnabled, micMuted: x.micMuted, voiceMuted: x.voiceMuted,
  }));
  const [page, setPage] = useState(0);
  const ko = j.ko;
  const say = (en: string, kr: string) => () => void act('submit', ko ? kr : en, 'button');
  const panel = (p: 'studio' | 'video' | 'browser' | 'history' | 'brain') => () => void act('showPanel', j.panel === p ? null : p);
  const holographic = renderStyle === 'hologram';
  const style: [string, string, string, string] = holographic ? ['REALISTIC', '실사 재질', 'realistic mode', '실사 모드'] : ['HOLOGRAM', '홀로그램', 'hologram mode', '홀로그램 모드'];
  const modelling: Item[] = [
    { icon: 'hand.raised.fingers.spread.fill', en: 'HANDS', ko: '손 인식', active: j.hands, tint: Holo.amber, action: () => void act('setHandTracking', !j.hands) },
    { icon: 'cube.fill', en: 'CUBE', ko: '큐브', action: say('make a cube', '큐브 만들어') },
    { icon: 'circle.fill', en: 'SPHERE', ko: '구', action: say('make a sphere', '구 만들어') },
    { icon: 'cylinder.fill', en: 'CYLINDER', ko: '원기둥', action: say('make a cylinder', '원기둥 만들어') },
    { icon: 'cone.fill', en: 'CONE', ko: '원뿔', action: say('make a cone', '원뿔 만들어') },
    { icon: 'circle.circle', en: 'TORUS', ko: '토러스', action: say('make a torus', '토러스 만들어') },
    { icon: 'capsule.fill', en: 'CAPSULE', ko: '캡슐', action: say('make a capsule', '캡슐 만들어') },
    { icon: 'pyramid.fill', en: 'PYRAMID', ko: '피라미드', action: say('make a pyramid', '피라미드 만들어') },
    { icon: 'square.fill', en: 'PLANE', ko: '평면', action: say('make a plane', '평면 만들어') },
    { icon: 'textformat', en: 'TEXT', ko: '텍스트', action: say('make text "KYORA"', '텍스트 "KYORA" 만들어') },
    { icon: 'plus.square.on.square', en: 'CLONE', ko: '복제', action: say('clone it', '복제해') },
    { icon: 'trash', en: 'DELETE', ko: '삭제', tint: Holo.red, action: say('delete it', '삭제해') },
    { icon: 'arrow.uturn.backward', en: 'UNDO', ko: '되돌리기', action: say('undo', '되돌려') },
    { icon: 'arrow.uturn.forward', en: 'REDO', ko: '다시', action: say('redo', '다시 실행') },
    { icon: 'arrow.up.left.and.arrow.down.right', en: 'BIGGER', ko: '크게', action: say('make it bigger', '크게 만들어') },
    { icon: 'arrow.down.right.and.arrow.up.left', en: 'SMALLER', ko: '작게', action: say('make it smaller', '작게 만들어') },
    { icon: 'rotate.right', en: 'ROTATE', ko: '회전', action: say('rotate it 45 degrees', '45도 회전해') },
    { icon: 'paintpalette.fill', en: 'GOLD', ko: '금색', action: say('make it gold', '금색으로 바꿔') },
    { icon: 'sparkles', en: 'DESIGN', ko: '설계', action: say('design a red sports car with gold wheels and a spoiler', '금색 바퀴와 스포일러가 달린 빨간 스포츠카 만들어') },
    { icon: 'cube.transparent', en: style[0], ko: style[1], action: say(style[2], style[3]) },
    { icon: 'square.and.arrow.up', en: 'EXPORT', ko: '내보내기', action: say('export the model', '모델 내보내기') },
    { icon: 'photo.on.rectangle.angled', en: 'WALLPAPER', ko: '배경화면', action: say('set as wallpaper', '배경화면으로 저장해') },
    { icon: 'scope', en: 'RESET VIEW', ko: '시점 초기화', action: say('reset the view', '시점 초기화') },
    { icon: 'xmark.circle', en: 'CLEAR', ko: '전체 삭제', tint: Holo.red, action: say('delete everything', '전부 지워') },
  ];
  const system: Item[] = [
    { icon: 'music.note', en: 'MUSIC', ko: '음악', active: j.music, action: say('play some music', '음악 틀어줘') },
    { icon: 'pause.fill', en: 'PAUSE', ko: '일시정지', action: say('pause', '일시정지') },
    { icon: 'forward.fill', en: 'NEXT', ko: '다음 곡', action: say('next song', '다음 곡') },
    { icon: 'hammer.fill', en: 'STUDIO', ko: '스튜디오', active: j.panel === 'studio', action: panel('studio') },
    { icon: 'film', en: 'VIDEO', ko: '영상', active: j.panel === 'video', action: panel('video') },
    { icon: 'globe', en: 'BROWSER', ko: '브라우저', active: j.panel === 'browser', action: panel('browser') },
    { icon: 'clock.arrow.circlepath', en: 'HISTORY', ko: '기록', active: j.panel === 'history', action: panel('history') },
    { icon: 'brain.head.profile', en: 'NEURAL', ko: '신경망', active: j.panel === 'brain', action: panel('brain') },
    { icon: 'bolt.horizontal.circle.fill', en: 'DEEP THINK', ko: '심층 사고', active: j.deep, tint: Holo.amber,
      action: say(j.deep ? 'deep think off' : 'deep think on', j.deep ? '심층 사고 꺼' : '심층 사고 켜') },
    { icon: j.micMuted ? 'mic.slash.fill' : 'mic.fill', en: 'MIC', ko: '마이크', active: !j.micMuted, action: () => void act('setMicMuted', !j.micMuted) },
    { icon: j.voiceMuted ? 'speaker.slash.fill' : 'speaker.wave.2.fill', en: 'AI VOICE', ko: 'AI 음성', active: !j.voiceMuted, action: () => void act('setVoiceMuted', !j.voiceMuted) },
    { icon: 'person.wave.2.fill', en: 'VOICE', ko: '목소리', action: say('use the lewis voice', '목소리 루이스로 바꿔') },
    { icon: 'hare.fill', en: 'FASTER', ko: '빠르게', action: say('speak faster', '빨리 말해') },
    { icon: 'tortoise.fill', en: 'SLOWER', ko: '천천히', action: say('speak slower', '천천히 말해') },
    { icon: 'flashlight.on.fill', en: 'TORCH', ko: '손전등', action: say('turn on the flashlight', '손전등 켜') },
    { icon: 'sun.max.fill', en: 'BRIGHT', ko: '밝게', action: say('brighter', '밝기 올려') },
    { icon: 'battery.75percent', en: 'BATTERY', ko: '배터리', action: say('battery level', '배터리 얼마야') },
    { icon: 'timer', en: 'TIMER 5M', ko: '타이머 5분', action: say('set a timer for 5 minutes', '5분 타이머 맞춰줘') },
    { icon: 'app.badge', en: 'OPEN APP', ko: '앱 열기', action: say('open settings app', '카카오톡 열어줘') },
    { icon: 'arrow.triangle.2.circlepath', en: 'RESUME', ko: '작업 재개', action: say('resume the task', '작업 재개해') },
    { icon: 'character.bubble', en: 'LANGUAGE', ko: '언어', action: say('auto language', '언어 자동') },
    { icon: 'questionmark.circle', en: 'HELP', ko: '도움말', action: () => void act('showPanel', 'help') },
    { icon: 'gearshape.fill', en: 'SETTINGS', ko: '설정', action: () => void act('showPanel', 'settings') },
    { icon: 'moon.zzz.fill', en: 'SLEEP', ko: '대기', action: () => void act('sleep') },
    { icon: 'xmark', en: 'CLOSE 3D', ko: '3D 닫기', tint: Holo.amber, action: () => void act('setSpaceOpen', false) },
  ];
  const pages: [string, Item[]][] = [[ko ? '모델링' : 'MODELLING', modelling], [ko ? '시스템' : 'SYSTEM', system]];
  const items = pages[Math.min(page, pages.length - 1)][1];
  return (
    <HoloPanel style={{ padding: 10, display: 'flex', flexDirection: 'column', minHeight: 0, maxHeight: '100%' }}
      bodyStyle={{ display: 'flex', flexDirection: 'column', gap: 8, minHeight: 0, flex: 1 }}>
      <div data-space-ui style={{ display: 'flex', gap: 4 }}>
        {pages.map(([title], i) => (
          <button key={title} className="holo-button" onClick={() => setPage(i)} style={{
            padding: '4px 8px', borderRadius: 99, border: 0, cursor: 'pointer', background: page === i ? css(Holo.cyan, 0.15) : 'transparent',
          }}><HUDLabel text={title} color={page === i ? Holo.cyan : opacity(Holo.ice, 0.5)} size={10} /></button>
        ))}
      </div>
      <div className="holo-scroll" style={{ overflowY: 'auto', minHeight: 0, display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(66px, 1fr))', gap: 8 }}>
        {items.map((item) => <HoloButton key={item.en} item={item} label={ko ? item.ko : item.en} />)}
      </div>
    </HoloPanel>
  );
}
