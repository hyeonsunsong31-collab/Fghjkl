// A file sent together with a message (Chat/AttachmentReader.swift: ChatAttachment and the reader).
//
// The file is copied into Documents › Kyora › Inbox first (the iPad's drop handler did the same,
// so the original may move or vanish), then read. Office documents, text and code, programs,
// archives and ROMs are read in kyora-core by the original Swift code (attach.read). Pictures, PDFs,
// recordings and videos need the PC's platform — image decoding and vision, PDF text, ffmpeg and
// whisper — which the app supplies through `AttachmentReader.platform`. The rules around them
// (60 pages / 80,000 characters, OCR of the first four pages of a scan, frames at 10 / 50 / 90 %,
// transcripts) are the original's.
import fs from 'node:fs';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import type { AttachmentContent, CoreAPI, SceneSummary } from '../core/CoreAPI';
import type { AttachmentChip } from '../../shared/types';
import { newInboxFolder } from '../paths';
import { byteCount, clock } from '../../shared/format';
import { Log } from '../support/log';

/** What the PC's platform reads for the Core (set by main; vision and media fill in more). */
export interface AttachmentPlatform {
  /** A picture: its size, a JPEG data URL for the vision model (≤ 1280 px), and what it shows when vision is available. */
  image?(file: string): Promise<{ width: number; height: number; dataURL: string | null; scene: SceneSummary | null } | null>;
  /** A PDF's page count and the text of its first pages (at most 60), or null when it cannot be opened. */
  pdf?(file: string): Promise<{ pageCount: number; pages: (string | null)[] } | null>;
  /** OCR text of the first `pages` pages of a scanned PDF. */
  pdfScan?(file: string, pages: number): Promise<(string | null)[]>;
  /** A recording's length in seconds. */
  duration?(file: string): Promise<number>;
  /** Speech in a recording, transcribed on this PC (Korean or English). */
  transcribe?(file: string, timeoutSeconds: number): Promise<string | null>;
  /** What one frame of a video shows. */
  frameScene?(file: string, seconds: number): Promise<SceneSummary | null>;
}

export const AttachmentReader = {
  platform: {} as AttachmentPlatform,

  /** Everything Kyora understood from one file, and a picture for the vision model if it is one. */
  async read(core: CoreAPI, file: string, name: string): Promise<{ content: AttachmentContent; imageDataURL: string | null }> {
    const r = await core.attachRead(file, name);
    if (r.content) return { content: r.content, imageDataURL: null };
    const kindName = r.kind.name;
    switch (r.needs) {
      case 'image': return this.image(core, file, kindName);
      case 'pdf': return { content: await this.pdf(file), imageDataURL: null };
      case 'audio': return { content: await this.audio(file, kindName), imageDataURL: null };
      case 'video': return { content: await this.video(core, file, kindName), imageDataURL: null };
      default: return { content: { kindName, category: r.kind.category, summary: `${kindName}, ${byteCount(r.size)}`, text: '' }, imageDataURL: null };
    }
  },

  // MARK: Pictures

  async image(core: CoreAPI, file: string, kindName: string): Promise<{ content: AttachmentContent; imageDataURL: string | null }> {
    const picture = await this.platform.image?.(file).catch(() => null);
    if (!picture) return { content: { kindName, category: 'image', summary: kindName, text: 'A picture I could not open.' }, imageDataURL: null };
    const { width: w, height: h, scene } = picture;
    let text: string;
    if (scene) {
      text = await core.sceneSentence(scene, false);
      if (scene.textLines.length) text += '\nText in the picture:\n' + scene.textLines.join('\n');
      if (scene.barcodes.length) text += '\nCodes: ' + scene.barcodes.join(' | ');
    } else {
      // No on-device analysis yet: the picture itself goes to the vision language model.
      text = `A picture, ${w}×${h} pixels.`;
    }
    return { content: { kindName, category: 'image', summary: `${kindName}, ${w}×${h}`, text, scene }, imageDataURL: picture.dataURL };
  },

  // MARK: PDF

  async pdf(file: string): Promise<AttachmentContent> {
    const unreadable: AttachmentContent = { kindName: 'PDF document', category: 'document', summary: 'PDF (unreadable)', text: 'A PDF I could not open (it may be locked).' };
    if (!this.platform.pdf) return { ...unreadable, text: 'PDF text cannot be read on this PC yet (the document reader is not installed).' };
    const document = await this.platform.pdf(file).catch(() => null);
    if (!document) return unreadable;
    const pages = document.pageCount;
    const parts: string[] = [];
    let total = 0;
    for (let i = 0; i < Math.min(pages, 60); i++) {
      const text = document.pages[i]?.trim();
      if (!text) continue;
      parts.push(`— page ${i + 1} —\n` + text);
      total += [...text].length;
      if (total > 80_000) break;
    }
    let scanned = false;
    if (!parts.length) {
      // A scan: read the first pages with OCR.
      scanned = true;
      const read = (await this.platform.pdfScan?.(file, Math.min(pages, 4)).catch(() => [])) ?? [];
      read.forEach((text, i) => { if (text?.trim()) parts.push(`— page ${i + 1} (scanned) —\n` + text.trim()); });
    }
    const summary = `PDF, ${pages} page${pages === 1 ? '' : 's'}` + (scanned ? ', scanned' : '');
    return { kindName: 'PDF document', category: 'document', summary, text: parts.length ? parts.join('\n\n') : 'No readable text.' };
  },

  // MARK: Audio and video

  async audio(file: string, kindName: string): Promise<AttachmentContent> {
    const length = (await this.platform.duration?.(file).catch(() => 0)) ?? 0;
    const transcript = (await this.platform.transcribe?.(file, Math.max(30, length * 1.5)).catch(() => null)) ?? null;
    const text = transcript ? 'Transcript:\n' + transcript : 'No speech recognised (or speech recognition is off).';
    return { kindName, category: 'audio', summary: `${kindName}, ${clock(length)}`, text };
  },

  async video(core: CoreAPI, file: string, kindName: string): Promise<AttachmentContent> {
    const length = (await this.platform.duration?.(file).catch(() => 0)) ?? 0;
    const parts: string[] = [];
    for (const fraction of [0.1, 0.5, 0.9]) {
      if (length <= 0) break;
      const scene = await this.platform.frameScene?.(file, length * fraction).catch(() => null);
      if (!scene) continue;
      parts.push(`At ${clock(length * fraction)}: ` + await core.sceneSentence(scene, false));
    }
    const transcript = (await this.platform.transcribe?.(file, Math.max(30, length * 1.5)).catch(() => null)) ?? null;
    if (transcript) parts.push('Speech:\n' + transcript);
    return { kindName, category: 'video', summary: `${kindName}, ${clock(length)}`, text: parts.length ? parts.join('\n') : 'A video I could not read.' };
  },
};

/** A file sent together with a message (ChatAttachment). */
export class ChatAttachment {
  readonly id = randomUUID().toUpperCase();
  /** Where the file is read from: the inbox copy once it is made. */
  path: string;
  name: string;
  size = 0;
  state: 'reading' | 'ready' | 'failed' = 'reading';
  error = '';
  content: AttachmentContent | null = null;
  /** A picture for the vision language model (JPEG data URL), when the file is one. */
  imageDataURL: string | null = null;
  onChange?: () => void;

  constructor(source: string) {
    this.path = source;
    this.name = path.basename(source);
    try { this.size = fs.statSync(source).size; } catch { /* read reports it */ }
  }

  get failed(): boolean { return this.state === 'failed'; }
  get category(): string { return this.content?.category ?? 'binary'; }
  get sizeText(): string { return byteCount(this.size); }

  /** "notes.txt (Plain text, 3 lines): Meeting at 3 pm…" — for the conversation context. */
  contextText(limit: number): string {
    const content = this.content;
    if (!content) return `File ${this.name} (${this.sizeText}): not read yet`;
    const chars = [...content.text];
    const body = chars.length > limit ? chars.slice(0, limit).join('') + '…' : content.text;
    return `File ${this.name} (${content.summary}):\n` + body;
  }

  /** The chip in the input bar. */
  chip(): AttachmentChip {
    return { id: this.id, name: this.name, size: this.size, category: this.category, state: this.state, note: this.content?.summary ?? (this.failed ? this.error : this.sizeText) };
  }

  /** For attach.describe (AttachmentAnswer). */
  dto(): { name: string; content: AttachmentContent | null } { return { name: this.name, content: this.content }; }

  /** Copy into Kyora's inbox, then read it (in the background; `onChange` tells the input bar). */
  async copyAndRead(core: CoreAPI): Promise<void> {
    try {
      const target = path.join(newInboxFolder(), this.name);
      await fs.promises.copyFile(this.path, target);
      this.path = target;
      this.size = (await fs.promises.stat(target)).size;
    } catch (e: any) {
      // A file that cannot be copied may still be readable where it is.
      Log.agent.error(`Attachment copy failed (${this.name}): ${e?.message ?? e}`);
    }
    try {
      const { content, imageDataURL } = await AttachmentReader.read(core, this.path, this.name);
      this.content = content;
      this.imageDataURL = imageDataURL;
      this.state = 'ready';
      Log.agent.info(`Attachment read: ${content.summary}`);
    } catch (e: any) {
      this.state = 'failed';
      this.error = String(e?.message ?? e);
      Log.agent.error(`Attachment read failed (${this.name}): ${this.error}`);
    }
    this.onChange?.();
  }
}

/** What to ask when files arrive without words (AttachmentRouting.defaultRequest). */
export async function attachmentDefaultRequest(core: CoreAPI, korean: boolean, count: number): Promise<string> {
  try { return await core.attachDefaultRequest(korean, count); } catch {
    if (korean) return count === 1 ? '첨부한 파일의 내용을 알려줘.' : '첨부한 파일들의 내용을 알려줘.';
    return count === 1 ? "Tell me what's in the attached file." : "Tell me what's in the attached files.";
  }
}
