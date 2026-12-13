// The window while Kyora looks (VisionWindow.swift): the live camera with what it understands, and the
// shared screen. Controls: flip the camera, send the current view to the chat, fold it to its caption,
// stop. The preview is the same camera the camera page looks through (the browser shares one device
// between its windows), mirrored for the front camera as the iPad's preview layer was.
import { useEffect, useRef } from 'react';
import { act, useKyoraShallow } from '../store';
import { HoloPanel, HUDLabel } from './Holo';
import { Holo, css, mono } from './holoTheme';
import { Icon } from './icons';

function IconButton({ name, onClick, label }: { name: string; onClick: () => void; label: string }) {
  return (
    <button type="button" aria-label={label} title={label} onClick={onClick} style={{
      width: 26, height: 24, borderRadius: 6, border: 'none', padding: 0, display: 'grid', placeItems: 'center', cursor: 'pointer',
      background: 'rgba(255,255,255,0.06)', color: css(Holo.cyan),
    }}>
      <Icon name={name} size={12} weight="semibold" />
    </button>
  );
}

/** CameraPreviewView: the live camera picture, filling its frame. */
function CameraPreview({ deviceId, mirrored }: { deviceId: string; mirrored: boolean }) {
  const video = useRef<HTMLVideoElement>(null);
  useEffect(() => {
    let stream: MediaStream | null = null;
    let cancelled = false;
    void navigator.mediaDevices.getUserMedia({ audio: false, video: { deviceId: { exact: deviceId }, width: { ideal: 640 }, height: { ideal: 360 } } })
      .then((s) => {
        if (cancelled) { s.getTracks().forEach((t) => t.stop()); return; }
        stream = s;
        if (video.current) video.current.srcObject = s;
      })
      .catch((e) => console.error('camera preview', e));
    return () => {
      cancelled = true;
      stream?.getTracks().forEach((t) => t.stop());
    };
  }, [deviceId]);
  return (
    <div style={{ position: 'relative', height: 150, borderRadius: 8, overflow: 'hidden', background: '#000' }}>
      <video ref={video} autoPlay muted playsInline
        style={{ width: '100%', height: '100%', objectFit: 'cover', display: 'block', transform: mirrored ? 'scaleX(-1)' : undefined }} />
      <div style={{ position: 'absolute', inset: 0, borderRadius: 8, boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.4)}`, pointerEvents: 'none' }} />
    </div>
  );
}

function CameraCard() {
  const s = useKyoraShallow((x) => ({
    ko: x.currentLanguage === 'ko', back: x.visionBack, collapsed: x.visionCollapsed, caption: x.visionCaption, status: x.visionStatus, camera: x.visionCamera,
  }));
  const side = s.back ? (s.ko ? '후면' : 'BACK') : (s.ko ? '전면' : 'FRONT');
  return (
    <HoloPanel corner={12} style={{ width: '100%' }} bodyStyle={{ padding: 10, display: 'flex', flexDirection: 'column', gap: 6 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <span style={{ width: 7, height: 7, borderRadius: '50%', background: css(Holo.red), flex: 'none' }} />
        <HUDLabel text={(s.ko ? '비전 · ' : 'VISION · ') + side} color={Holo.cyan} size={9} />
        <span style={{ flex: 1 }} />
        <IconButton name="arrow.triangle.2.circlepath.camera" label={s.ko ? '카메라 전환' : 'Switch camera'} onClick={() => void act('switchCamera')} />
        <IconButton name="photo.badge.plus" label={s.ko ? '대화에 사진 보내기' : 'Send to the chat'} onClick={() => void act('attachCameraPhoto')} />
        <IconButton name={s.collapsed ? 'chevron.down' : 'chevron.up'} label={s.collapsed ? (s.ko ? '펼치기' : 'Expand') : (s.ko ? '접기' : 'Collapse')} onClick={() => void act('collapseVision')} />
        <IconButton name="xmark" label={s.ko ? '카메라 끄기' : 'Stop the camera'} onClick={() => void act('stopVision')} />
      </div>
      {!s.collapsed && s.camera && <CameraPreview deviceId={s.camera} mirrored={!s.back} />}
      {s.caption ? (
        <div style={{ ...mono(10, 'regular'), color: css(Holo.ice, 0.85), lineHeight: 1.3, display: '-webkit-box', WebkitBoxOrient: 'vertical', WebkitLineClamp: s.collapsed ? 2 : 4, overflow: 'hidden' }}>
          {s.caption}
        </div>
      ) : s.status ? (
        <div style={{ ...mono(10, 'regular'), color: css(Holo.amber), lineHeight: 1.3 }}>{s.status}</div>
      ) : null}
    </HoloPanel>
  );
}

function ScreenCard() {
  const s = useKyoraShallow((x) => ({ ko: x.currentLanguage === 'ko', caption: x.screenCaption, status: x.screenStatus }));
  return (
    <HoloPanel corner={12} tint={Holo.amber} style={{ width: '100%' }} bodyStyle={{ padding: 10, display: 'flex', flexDirection: 'column', gap: 6 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <span style={{ color: css(Holo.amber), display: 'grid' }}><Icon name="rectangle.on.rectangle" size={12} /></span>
        <HUDLabel text={s.ko ? '화면 공유 · 실시간' : 'SCREEN SHARE · LIVE'} color={Holo.amber} size={9} />
        <span style={{ flex: 1 }} />
        <IconButton name="stop.fill" label={s.ko ? '화면 공유 끄기' : 'Stop sharing'} onClick={() => void act('stopScreenShare')} />
      </div>
      {/* A PC shares every app live (the iPad saw other apps only through screenshots). */}
      <div style={{ ...mono(9, 'regular'), color: css(Holo.ice, 0.6), lineHeight: 1.3 }}>
        {s.ko ? '다른 앱까지 화면 전체를 실시간으로 봅니다 · 스크린샷은 바로 봅니다' : 'Every app, live · saved screenshots are looked at at once'}
      </div>
      {s.caption ? (
        <div style={{ ...mono(10, 'regular'), color: css(Holo.ice, 0.85), lineHeight: 1.3, display: '-webkit-box', WebkitBoxOrient: 'vertical', WebkitLineClamp: 3, overflow: 'hidden' }}>
          {s.caption}
        </div>
      ) : s.status ? (
        <div style={{ ...mono(10, 'regular'), color: css(Holo.amber), lineHeight: 1.3 }}>{s.status}</div>
      ) : null}
    </HoloPanel>
  );
}

/** Live vision and screen sharing, at the top right (beside the command deck when the 3D space is open). */
export function VisionWindow() {
  const s = useKyoraShallow((x) => ({ vision: x.visionOn, screen: x.screenSharing }));
  if (!s.vision && !s.screen) return null;
  return (
    <div data-vision-window style={{ width: 270, display: 'flex', flexDirection: 'column', alignItems: 'flex-end', gap: 8 }}>
      {s.vision && <CameraCard />}
      {s.screen && <ScreenCard />}
    </div>
  );
}
