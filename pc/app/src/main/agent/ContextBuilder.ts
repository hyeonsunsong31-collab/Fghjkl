// Gathers the candidate context channels the thalamus chooses from (Agent/ContextBuilder.swift).
import type { JarvisController } from './JarvisController';
import type { ChannelInput } from '../core/CoreAPI';
import type { DetectedLanguage } from '../../shared/types';
import { DeviceState } from '../support/DeviceState';
import { ToolRegistry } from '../tools/ToolRegistry';

export async function contextChannels(c: JarvisController, language: DetectedLanguage): Promise<ChannelInput[]> {
  const out: ChannelInput[] = conversation(c, language);
  const scene = sceneChannel(c);
  if (scene) out.push(scene);
  out.push(deviceChannel(language));
  const task = await taskChannel(c, language);
  if (task) out.push(task);
  out.push(...screenChannels(c));
  out.push(...visionChannels(c));
  out.push(...attachmentChannels(c));
  out.push(...toolChannels());
  out.push(profileChannel(language));
  return out;
}

/** Recent conversation (most recent first gets highest recency). */
function conversation(c: JarvisController, language: DetectedLanguage): ChannelInput[] {
  const recent = c.messages.filter((m) => m.role !== 'system' && m.text && !m.restored).slice(-8);
  const userName = language === 'ko' ? '사용자' : 'User';
  return recent.map((m, i) => ({
    id: `msg-${m.id}`, kind: 'conversation', text: `${m.role === 'user' ? userName : 'Kyora'}: ${[...m.text].slice(0, 400).join('')}`,
    salience: 0.5, recency: (i + 1) / Math.max(1, recent.length),
  }));
}

/** The 3D workspace. */
function sceneChannel(c: JarvisController): ChannelInput | null {
  const open = c.spaceOpen;
  if (!open && c.scene.objectCount === 0) return null;
  return { id: 'scene', kind: 'scene', text: c.scene.summary, salience: open ? 0.7 : 0.3, recency: open ? 0.9 : 0.3 };
}

/** Device state and time (DateFormatter .full date, .short time, ko_KR / en_GB). */
function deviceChannel(language: DetectedLanguage): ChannelInput {
  const body = DeviceState.body();
  const now = new Intl.DateTimeFormat(language === 'ko' ? 'ko-KR' : 'en-GB', { dateStyle: 'full', timeStyle: 'short' }).format(new Date());
  const battery = Math.trunc(body.batteryLevel * 100);
  const charging = body.isCharging ? ' (charging)' : '';
  return { id: 'device', kind: 'device', text: `Now: ${now}. Device: ${DeviceState.deviceName}, battery ${battery}%${charging}.`, salience: 0.35, recency: 1 };
}

/** The running (or interrupted) workflow. */
async function taskChannel(c: JarvisController, language: DetectedLanguage): Promise<ChannelInput | null> {
  const wf = c.currentWorkflow ?? c.interruptedWorkflow;
  if (!wf) return null;
  const narration = await c.core.narration(wf, language).catch(() => '');
  return { id: 'task', kind: 'task', text: `Task “${wf.title}”: ${narration}`, salience: 0.6, recency: 0.8 };
}

/** What is on screen: the agent browser and the music player. */
function screenChannels(c: JarvisController): ChannelInput[] {
  const out: ChannelInput[] = [];
  if (c.activePanel === 'browser' && c.web.currentURL) {
    out.push({ id: 'screen', kind: 'screen', text: `Browser shows: ${c.web.title} (${c.web.currentURL})`, salience: 0.5, recency: 0.9 });
  }
  const song = c.music.nowPlaying;
  if (song) out.push({ id: 'music', kind: 'screen', text: `Now playing: ${song}`, salience: 0.3, recency: 0.7 });
  return out;
}

/** What the camera sees and what the shared screen shows, right now. */
function visionChannels(c: JarvisController): ChannelInput[] {
  const out: ChannelInput[] = [];
  if (c.vision.isOn && c.vision.latestText) {
    out.push({ id: 'camera', kind: 'screen', text: c.vision.latestText, salience: 0.85, recency: 1, pinned: true });
  }
  if (c.screenShare.isSharing && c.screenShare.latestText) {
    out.push({ id: 'shared-screen', kind: 'screen', text: c.screenShare.latestText, salience: 0.85, recency: 1, pinned: true });
  }
  return out;
}

/** Files sent with this message (always included), or with the last ones (for follow-ups). */
function attachmentChannels(c: JarvisController): ChannelInput[] {
  const current = c.turnAttachments;
  if (current.length) {
    // The original shared 2,400 characters (at least 400 each); the PC's larger window scales it.
    const budget = Math.max(400, Math.trunc(c.performance.attachmentChars(true) / current.length));
    return current.map((f, i) => ({ id: `file-${i}`, kind: 'toolResult', text: f.contextText(budget), salience: 0.95, recency: 1, pinned: true }));
  }
  const earlier = c.performance.attachmentChars(false);
  return c.recentAttachments.slice(0, 3).map((f, i) => ({ id: `recent-file-${i}`, kind: 'toolResult', text: f.contextText(earlier), salience: 0.55, recency: 0.6 }));
}

/** Results of the last turn's tools. */
function toolChannels(): ChannelInput[] {
  return ToolRegistry.shared.log.calls.slice(-3).map((call, i) => ({
    id: `tool-${i}`, kind: 'toolResult', text: `${call.name} → ${[...call.result].slice(0, 300).join('')}`, salience: 0.5, recency: 0.6,
  }));
}

/** The user profile. */
function profileChannel(language: DetectedLanguage): ChannelInput {
  const text = language === 'ko'
    ? '사용자는 한국어와 영어를 모두 사용합니다. 응답은 사용자의 언어로 합니다.'
    : "The user speaks Korean and English; reply in the user's language.";
  return { id: 'profile', kind: 'profile', text, salience: 0.3, recency: 0.5 };
}
