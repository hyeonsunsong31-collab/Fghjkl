// Cards for the last turn (Hologram/TurnCards.swift): workflow progress, explanations by purpose,
// adjustment options (tap = carry out) and recommendations.
import { useState } from 'react';
import type { DetectedLanguage, Explanation, Workflow } from '../../shared/types';
import { act, useKyora } from '../store';
import { HoloPanel, HUDLabel } from './Holo';
import { Holo, css, mono, rounded, type RGBA } from './holoTheme';
import { Icon } from './icons';

function progress(w: Workflow): number {
  if (!w.steps.length) return 1;
  return w.steps.filter((s) => s.status === 'succeeded' || s.status === 'skipped').length / w.steps.length;
}

/** Workflow.narration: one line per step with its mark, time and error. */
function narration(w: Workflow, language: DetectedLanguage): string {
  return w.steps.map((s, n) => {
    const mark = { succeeded: '✓', failed: '✗', running: '…', skipped: '–', pending: '○' }[s.status];
    let line = `${mark} ${n + 1}. ${s.title}`;
    if (s.startedAt != null && s.finishedAt != null) {
      const d = s.finishedAt - s.startedAt;
      line += language === 'ko' ? ` (${d.toFixed(1)}초)` : ` (${d.toFixed(1)}s)`;
    }
    if (s.error) line += language === 'ko' ? ` — 오류: ${s.error}` : ` — error: ${s.error}`;
    return line;
  }).join('\n');
}

function WorkflowCard({ workflow }: { workflow: Workflow }) {
  const p = progress(workflow);
  return (
    <HoloPanel corner={10} tint={Holo.green} style={{ padding: 10 }}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
        <div style={{ display: 'flex', alignItems: 'center' }}>
          <HUDLabel text={workflow.language === 'ko' ? '작업 진행' : 'Workflow'} color={Holo.green} size={9} />
          <div style={{ flex: 1 }} />
          <span style={{ ...mono(11, 'bold'), color: css(Holo.green) }}>{Math.trunc(p * 100)}%</span>
        </div>
        <div style={{ height: 4, borderRadius: 2, background: 'rgba(255,255,255,0.12)', overflow: 'hidden' }}>
          <div style={{ width: `${p * 100}%`, height: '100%', background: css(Holo.green), borderRadius: 2, transition: 'width .25s' }} />
        </div>
        <div style={{ ...mono(11), color: 'rgba(255,255,255,0.85)', whiteSpace: 'pre-wrap' }}>{narration(workflow, workflow.language)}</div>
      </div>
    </HoloPanel>
  );
}

export function ExplanationCard({ explanation, language }: { explanation: Explanation; language: DetectedLanguage }) {
  const [expanded, setExpanded] = useState(false);
  const ko = language === 'ko';
  const meta: Record<Explanation['kind'], [string, string, RGBA]> = {
    error: ['exclamationmark.triangle.fill', ko ? '오류 설명' : 'Error', Holo.red],
    answer: ['text.bubble.fill', ko ? '답변' : 'Answer', Holo.cyan],
    process: ['list.bullet.rectangle.portrait.fill', ko ? '진행 과정' : 'Process', Holo.green],
    timeEstimate: ['timer', ko ? '예상 소요 시간' : 'Time estimate', Holo.amber],
  };
  const [icon, title, color] = meta[explanation.kind];
  const long = [...explanation.text].length > 120;
  return (
    <HoloPanel corner={10} tint={color} style={{ padding: 10, cursor: 'pointer' }} onClick={() => setExpanded((e) => !e)}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 5 }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8, color: css(color) }}>
          <Icon name={icon} size={13} />
          <HUDLabel text={title} color={color} size={9} />
          <div style={{ flex: 1 }} />
          {long && <Icon name={expanded ? 'chevron.up' : 'chevron.down'} size={11} style={{ opacity: 0.8 }} />}
        </div>
        <div className="selectable" style={{
          ...(explanation.kind === 'process' ? mono(12.5, 'regular') : rounded(12.5)), color: 'rgba(255,255,255,0.88)', lineHeight: 1.25, whiteSpace: 'pre-wrap',
          ...(expanded ? {} : { display: '-webkit-box', WebkitLineClamp: 3, WebkitBoxOrient: 'vertical' as const, overflow: 'hidden' }),
        }}>{explanation.text}</div>
      </div>
    </HoloPanel>
  );
}

export function TurnCards({ maxHeight }: { maxHeight: number }) {
  const workflow = useKyora((s) => s.currentWorkflow);
  const turn = useKyora((s) => s.lastTurn);
  if (!workflow && !turn) return null;
  const ko = turn?.language === 'ko';
  return (
    <div className="holo-scroll" style={{ display: 'flex', flexDirection: 'column', gap: 8, maxHeight, overflowY: 'auto', padding: 4, flex: '0 1 auto', minHeight: 0 }}>
      <div style={{ marginTop: 'auto' }} />
      {workflow && <WorkflowCard workflow={workflow} />}
      {turn && turn.explanations.map((e, i) => <ExplanationCard key={i} explanation={e} language={turn.language} />)}
      {turn && turn.options.length > 0 && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
          <HUDLabel text={ko ? '조정 옵션' : 'Adjustments'} color={Holo.cyan} size={9} />
          <div className="holo-scroll" style={{ display: 'flex', gap: 8, overflowX: 'auto' }}>
            {turn.options.map((o) => (
              <button key={o.id} className="holo-lift" onClick={() => act('choose', o)} style={{
                ...mono(12, 'semibold'), color: css(Holo.cyan), padding: '7px 12px', borderRadius: 99, whiteSpace: 'nowrap', cursor: 'pointer',
                background: css(Holo.cyan, 0.12), border: 0, boxShadow: `inset 0 0 0 1px ${css(Holo.cyan, 0.6)}`,
              }}>{o.label}</button>
            ))}
          </div>
        </div>
      )}
      {turn && turn.recommendations.map((r) => (
        <HoloPanel key={r.id} corner={10} tint={Holo.amber} style={{ padding: 10 }}>
          <div style={{ display: 'flex', alignItems: 'flex-start', gap: 8 }}>
            <Icon name="lightbulb.max.fill" size={13} style={{ color: css(Holo.amber) }} />
            <span style={{ ...rounded(13), color: 'rgba(255,255,255,0.9)', flex: 1 }}>{r.text}</span>
            {r.utterance && (
              <button onClick={() => act('submit', r.utterance, 'button')} style={{ ...mono(11, 'bold'), color: css(Holo.amber), background: 'none', border: 0, cursor: 'pointer' }}>
                {ko ? '적용' : 'Apply'}
              </button>
            )}
          </div>
        </HoloPanel>
      ))}
    </div>
  );
}
