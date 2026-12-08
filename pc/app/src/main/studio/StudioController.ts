// The local development studio inside Kyora (Studio/StudioController.swift): workspace slots, each
// with its own files, stacked requests, versions and a terminal (the Kyora shell). Requests build or
// adjust the workspace's product; web products get a preview and a link, file products a file to
// share. The shell, the templates, the converters and the coding agent's rules are the original
// Core's; the studio arrives with the studio update, and until then (`installed` false) its commands
// say so (support/Features.ts) and anything that still reaches it answers honestly.
import type { GrammarResult } from '../../shared/types';

/** How a request ended (StudioController.Outcome). */
export interface StudioOutcome {
  ok: boolean;
  summary: string;
  checks: string[];
  version?: number | null;
}

export class StudioController {
  readonly installed: boolean = false;
  /** The active workspace has a product that requests adjust. */
  hasActiveProduct = false;
  busy = false;
  /** A request finished: its language, the outcome and the product's link (web products). */
  onFinished?: (korean: boolean, outcome: StudioOutcome, link: string | null) => void;

  /** Stack a build or adjustment request on the active workspace and work through the queue. */
  request(text: string, korean: boolean): string {
    if (!text.trim()) return '';
    const summary = StudioController.notInstalledText(korean);
    setImmediate(() => this.onFinished?.(korean, { ok: false, summary, checks: [] }, null));
    return '';
  }

  /** Files sent with work for the studio ("convert this to a zip", "fix this code"): the reply. */
  async importAttachments(_paths: string[], _instruction: string, korean: boolean): Promise<string> {
    return StudioController.notInstalledText(korean);
  }

  /** "Make the button bigger" with a product open (Core StudioRouting.isStudioWork). */
  async isStudioWork(_text: string, _parsed: GrammarResult): Promise<boolean> { return false; }

  static notInstalledText(korean: boolean): string {
    return korean ? '스튜디오는 아직 이 PC 버전에 들어 있지 않습니다. 다음 업데이트에서 제공됩니다.'
      : "The studio isn't in this PC build yet, sir. It arrives with the next update.";
  }
}
