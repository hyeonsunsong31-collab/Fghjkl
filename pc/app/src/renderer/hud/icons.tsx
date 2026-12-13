// SF Symbols the HUD uses, drawn with Lucide (outline symbols) and small SVGs for the filled
// circle symbols (a cut-out glyph in a filled disc, as SF draws them).
import type { CSSProperties, ReactNode } from 'react';
import {
  AppWindow, ArrowBigUp, ArrowLeftRight, AudioLines, BadgeCheck, BatteryMedium, Box, Brain, Camera, Circle, Cog, Cone, CopyPlus, CornerDownLeft,
  Crosshair, CircleX, Cylinder, Delete, Files, Flashlight, Hand, Image, Languages, Maximize2, Minimize2, Palette, Pill, Pyramid, Rabbit,
  RefreshCw, Square, Sun, Trash2, Turtle, Type, Undo2, Redo2, UserRound, Zap, ChevronDown, ChevronLeft, ChevronRight, ChevronUp, CircleDashed, CircleHelp, ClipboardPaste, Copy,
  Ear, Eye, EyeOff, File, FilePlus, Film, Globe, Hammer, History, Hourglass, Images, Keyboard, Lightbulb, ListChecks,
  MessageSquareText, Mic, MicOff, Monitor, MonitorX, Moon, Music, Paperclip, Pause, Play, Power, RotateCw, Settings, Share,
  SkipForward, Sparkles, SquareArrowOutUpRight, Stethoscope, Timer, TriangleAlert, Volume2, VolumeX, X, SwitchCamera, ImagePlus, Plus, Send, Download, Package, Clock, Code, Archive, Gamepad2, Clapperboard, FolderOpen, type LucideIcon,
} from 'lucide-react';

type Weight = 'regular' | 'medium' | 'semibold' | 'bold';

const STROKE: Record<Weight, number> = { regular: 1.9, medium: 2.1, semibold: 2.3, bold: 2.6 };

const OUTLINE: Record<string, { icon: LucideIcon; fill?: boolean }> = {
  'mic': { icon: Mic },
  'mic.fill': { icon: Mic, fill: true },
  'mic.slash': { icon: MicOff },
  'mic.slash.fill': { icon: MicOff, fill: true },
  'speaker.wave.2.fill': { icon: Volume2, fill: true },
  'speaker.slash.fill': { icon: VolumeX, fill: true },
  'keyboard': { icon: Keyboard },
  'hammer.fill': { icon: Hammer, fill: true },
  'film': { icon: Film },
  'film.stack': { icon: Clapperboard },
  'folder': { icon: FolderOpen },
  'cube.transparent': { icon: Box },
  'stethoscope': { icon: Stethoscope },
  'hourglass': { icon: Hourglass },
  'moon.zzz': { icon: Moon },
  'ear': { icon: Ear },
  'waveform': { icon: AudioLines },
  'lightbulb.max.fill': { icon: Lightbulb, fill: true },
  'text.bubble.fill': { icon: MessageSquareText },
  'exclamationmark.triangle.fill': { icon: TriangleAlert },
  'timer': { icon: Timer },
  'list.bullet.rectangle.portrait.fill': { icon: ListChecks },
  'arrow.triangle.2.circlepath.camera': { icon: SwitchCamera },
  // The studio.
  'hammer': { icon: Hammer },
  'plus': { icon: Plus },
  'paperplane.fill': { icon: Send, fill: true },
  'square.and.arrow.down': { icon: Download },
  'shippingbox': { icon: Package },
  'clock': { icon: Clock },
  'gearshape.2': { icon: Cog },
  'chevron.left.forwardslash.chevron.right': { icon: Code },
  'photo': { icon: Image },
  'archivebox': { icon: Archive },
  'gamecontroller': { icon: Gamepad2 },
  'doc': { icon: File },
  'photo.badge.plus': { icon: ImagePlus },
  'stop.fill': { icon: Square, fill: true },
  'chevron.up': { icon: ChevronUp },
  'chevron.down': { icon: ChevronDown },
  'paperclip': { icon: Paperclip },
  'arrow.up.forward.app': { icon: SquareArrowOutUpRight },
  'music.note': { icon: Music },
  'pause': { icon: Pause },
  'pause.fill': { icon: Pause, fill: true },
  'play.fill': { icon: Play, fill: true },
  'forward.fill': { icon: SkipForward, fill: true },
  'xmark': { icon: X },
  'power': { icon: Power },
  'eye': { icon: Eye },
  'eye.slash': { icon: EyeOff },
  'camera': { icon: Camera },
  'doc.badge.plus': { icon: FilePlus },
  'photo.on.rectangle': { icon: Images },
  'doc.on.clipboard': { icon: ClipboardPaste },
  'rectangle.on.rectangle': { icon: Copy },
  'rectangle.slash': { icon: MonitorX },
  'display': { icon: Monitor },
  'clock.arrow.circlepath': { icon: History },
  'circle.dotted': { icon: CircleDashed },
  'doc.fill': { icon: File, fill: true },
  'square.and.arrow.up': { icon: Share },
  'questionmark.circle': { icon: CircleHelp },
  'globe': { icon: Globe },
  'chevron.left': { icon: ChevronLeft },
  'chevron.right': { icon: ChevronRight },
  'arrow.clockwise': { icon: RotateCw },
  'text.badge.star': { icon: Sparkles },
  'gearshape.fill': { icon: Settings },
  'brain.head.profile': { icon: Brain },
  'arrow.left.arrow.right': { icon: ArrowLeftRight },
  'doc.on.doc': { icon: Files },
  'gearshape': { icon: Cog },
  'shift': { icon: ArrowBigUp },
  'shift.fill': { icon: ArrowBigUp, fill: true },
  'return': { icon: CornerDownLeft },
  'delete.left': { icon: Delete },
  'hand.raised.fingers.spread.fill': { icon: Hand, fill: true },
  'cube.fill': { icon: Box, fill: true },
  'circle.fill': { icon: Circle, fill: true },
  'cylinder.fill': { icon: Cylinder, fill: true },
  'cone.fill': { icon: Cone, fill: true },
  'circle.circle': { icon: Circle },
  'capsule.fill': { icon: Pill, fill: true },
  'pyramid.fill': { icon: Pyramid, fill: true },
  'square.fill': { icon: Square, fill: true },
  'textformat': { icon: Type },
  'plus.square.on.square': { icon: CopyPlus },
  'trash': { icon: Trash2 },
  'arrow.uturn.backward': { icon: Undo2 },
  'arrow.uturn.forward': { icon: Redo2 },
  'arrow.up.left.and.arrow.down.right': { icon: Maximize2 },
  'arrow.down.right.and.arrow.up.left': { icon: Minimize2 },
  'rotate.right': { icon: RotateCw },
  'paintpalette.fill': { icon: Palette, fill: true },
  'sparkles': { icon: Sparkles },
  'photo.on.rectangle.angled': { icon: Image },
  'scope': { icon: Crosshair },
  'xmark.circle': { icon: CircleX },
  'bolt.horizontal.circle.fill': { icon: Zap, fill: true },
  'person.wave.2.fill': { icon: UserRound, fill: true },
  'hare.fill': { icon: Rabbit, fill: true },
  'tortoise.fill': { icon: Turtle, fill: true },
  'flashlight.on.fill': { icon: Flashlight, fill: true },
  'sun.max.fill': { icon: Sun, fill: true },
  'battery.75percent': { icon: BatteryMedium },
  'app.badge': { icon: AppWindow },
  'arrow.triangle.2.circlepath': { icon: RefreshCw },
  'character.bubble': { icon: Languages },
  'moon.zzz.fill': { icon: Moon, fill: true },
  'checkmark.seal.fill': { icon: BadgeCheck },
  'exclamationmark.triangle': { icon: TriangleAlert },
};

/** Filled discs with a cut-out glyph (24×24). */
const DISCS: Record<string, (id: string) => ReactNode> = {
  'plus.circle.fill': () => <path d="M12 7.5v9M7.5 12h9" />,
  'arrow.up.circle.fill': () => <path d="M12 17V7.6M7.8 11.4 12 7.2l4.2 4.2" />,
  'questionmark.circle.fill': () => (
    <>
      <path d="M9.3 9.4a2.8 2.8 0 1 1 3.9 2.6c-.8.4-1.2.9-1.2 1.8v.4" />
      <path d="M12 17.2h.01" />
    </>
  ),
  'mic.circle.fill': () => (
    <>
      <rect x="10" y="5.6" width="4" height="7.6" rx="2" fill="#000" />
      <path d="M8.2 11.4a3.8 3.8 0 0 0 7.6 0M12 15.2v2.6" />
    </>
  ),
  'waveform.circle.fill': () => <path d="M7 10.8v2.4M9.4 9v6M12 7.2v9.6M14.6 9v6M17 10.8v2.4" />,
  'checkmark.circle.fill': () => <path d="M7.6 12.3l3 3 5.8-6.4" />,
  'xmark.circle.fill': () => <path d="M8.6 8.6l6.8 6.8M15.4 8.6l-6.8 6.8" />,
};

/** Filled octagons with a cut-out glyph (`xmark.octagon.fill`). */
const OCTAGONS: Record<string, () => ReactNode> = {
  'xmark.octagon.fill': () => <path d="M8.8 8.8l6.4 6.4M15.2 8.8l-6.4 6.4" />,
};

let discCounter = 0;

export function Icon({ name, size, weight = 'semibold', style }: { name: string; size: number; weight?: Weight; style?: CSSProperties }) {
  // An SF symbol at font size N is about 1.2 N tall.
  const box = Math.round(size * 1.2 * 10) / 10;
  const disc = DISCS[name];
  if (disc) {
    const id = `kyora-disc-${++discCounter}`;
    return (
      <svg width={box} height={box} viewBox="0 0 24 24" style={{ display: 'block', flex: 'none', ...style }} aria-hidden>
        <defs>
          <mask id={id}>
            <rect width="24" height="24" fill="#fff" />
            <g stroke="#000" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" fill="none">{disc(id)}</g>
          </mask>
        </defs>
        <circle cx="12" cy="12" r="10.5" fill="currentColor" mask={`url(#${id})`} />
      </svg>
    );
  }
  const octagon = OCTAGONS[name];
  if (octagon) {
    const id = `kyora-oct-${++discCounter}`;
    return (
      <svg width={box} height={box} viewBox="0 0 24 24" style={{ display: 'block', flex: 'none', ...style }} aria-hidden>
        <defs>
          <mask id={id}>
            <rect width="24" height="24" fill="#fff" />
            <g stroke="#000" strokeWidth={2.2} strokeLinecap="round" fill="none">{octagon()}</g>
          </mask>
        </defs>
        <path d="M8.1 1.6h7.8l5.5 5.5v7.8l-5.5 5.5H8.1l-5.5-5.5V7.1z" fill="currentColor" stroke="currentColor" strokeWidth={1.2} strokeLinejoin="round" mask={`url(#${id})`} />
      </svg>
    );
  }
  if (name === 'keyboard.fill') {
    // SF's filled keyboard: a solid key bed with the keys cut out.
    const id = `kyora-kbd-${++discCounter}`;
    return (
      <svg width={box} height={box} viewBox="0 0 24 24" style={{ display: 'block', flex: 'none', ...style }} aria-hidden>
        <defs>
          <mask id={id}>
            <rect width="24" height="24" fill="#fff" />
            <g fill="#000">
              {[6, 9.3, 12.6, 15.9].map((x) => <rect key={`a${x}`} x={x - 0.9} y="8.1" width="1.8" height="1.8" rx="0.4" />)}
              {[7.6, 10.9, 14.2].map((x) => <rect key={`b${x}`} x={x - 0.9} y="11.1" width="1.8" height="1.8" rx="0.4" />)}
              <rect x="7.5" y="14.2" width="9" height="1.8" rx="0.6" />
            </g>
          </mask>
        </defs>
        <rect x="2" y="5" width="20" height="14" rx="2.6" fill="currentColor" mask={`url(#${id})`} />
      </svg>
    );
  }
  if (name === 'keyboard.chevron.compact.down') {
    // A keyboard over a small chevron: put the keyboard away.
    return (
      <svg width={box} height={box} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={STROKE[weight] * 0.85}
        strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', flex: 'none', ...style }} aria-hidden>
        <rect x="3" y="3" width="18" height="12" rx="2" />
        <path d="M7 7h.01M11 7h.01M15 7h.01M7 11h10" />
        <path d="M9 18.5l3 2.5 3-2.5" />
      </svg>
    );
  }
  if (name === 'mic.circle') {
    return (
      <svg width={box} height={box} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={STROKE[weight] * 0.8}
        strokeLinecap="round" strokeLinejoin="round" style={{ display: 'block', flex: 'none', ...style }} aria-hidden>
        <circle cx="12" cy="12" r="10" />
        <rect x="10" y="6" width="4" height="7.4" rx="2" />
        <path d="M8.2 11.4a3.8 3.8 0 0 0 7.6 0M12 15.2v2.6" />
      </svg>
    );
  }
  const entry = OUTLINE[name];
  if (!entry) return <span style={{ width: box, height: box, display: 'inline-block', ...style }} />;
  const C = entry.icon;
  return (
    <C size={box} strokeWidth={STROKE[weight]} fill={entry.fill ? 'currentColor' : 'none'} fillOpacity={entry.fill ? 0.95 : undefined}
      style={{ display: 'block', flex: 'none', ...style }} aria-hidden />
  );
}

export { CircleHelp };
