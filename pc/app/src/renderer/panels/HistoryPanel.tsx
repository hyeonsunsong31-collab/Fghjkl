// The complete record (Hologram/Panels.swift HistoryPanel): the counts, then the conversation (with
// a search), the tasks (each opens to its explanation cards and error) or the files Kyora made; the
// transcript export at the bottom. Everything is read from jarvis.sqlite in Documents\Kyora.
import { useCallback, useEffect, useState } from 'react';
import type { RecordsList } from '../../shared/ipc';
import type { ArtifactRecord, DetectedLanguage, Explanation, MessageRecord, RunRecord } from '../../shared/types';
import { byteCount, dateTime, timeOfDay } from '../../shared/format';
import { HUDLabel } from '../hud/Holo';
import { Holo, css, mono, rounded } from '../hud/holoTheme';
import { Icon } from '../hud/icons';
import { ExplanationCard } from '../hud/TurnCards';
import { useKyora } from '../store';
import { HudTextField, MonoButton, PanelContainer, SegmentedPicker, rowStyle } from './common';

const EMPTY: RecordsList = { messages: [], runs: [], artifacts: [], stats: { commands: 0, runs: 0, messages: 0, explanations: 0, artifacts: 0 } };

function MessageRow({ message }: { message: MessageRecord }) {
  const user = message.role === 'user';
  return (
    <div style={{ ...rowStyle, display: 'flex', flexDirection: 'column', gap: 2 }}>
      <HUDLabel text={`${message.role} · ${dateTime(message.timestamp)}`} color={user ? Holo.amber : Holo.cyan} size={8} />
      <div className="selectable" style={{ ...rounded(13), color: 'rgba(255,255,255,0.9)', whiteSpace: 'pre-wrap', wordBreak: 'break-word' }}>{message.text}</div>
    </div>
  );
}

function RunRow({ run, expanded, language, toggle }: { run: RunRecord; expanded: boolean; language: DetectedLanguage; toggle: () => void }) {
  const [explanations, setExplanations] = useState<Explanation[]>([]);
  useEffect(() => {
    if (!expanded) return;
    let live = true;
    void window.kyora.records({ kind: 'explanations', runID: run.id }).then((e) => { if (live) setExplanations(e); });
    return () => { live = false; };
  }, [expanded, run.id]);
  const [icon, color] = run.status === 'succeeded' ? ['checkmark.circle.fill', Holo.green] as const
    : run.status === 'running' ? ['circle.dotted', Holo.amber] as const : ['xmark.octagon.fill', Holo.red] as const;
  const timing = language === 'ko'
    ? `예상 ${(run.estimated ?? 0).toFixed(1)}초 · 실제 ${(run.actual ?? 0).toFixed(1)}초 · ${timeOfDay(run.start)}`
    : `est. ${(run.estimated ?? 0).toFixed(1)}s · actual ${(run.actual ?? 0).toFixed(1)}s · ${timeOfDay(run.start)}`;
  return (
    <div role="button" onClick={toggle} style={{ ...rowStyle, display: 'flex', flexDirection: 'column', gap: 4, cursor: 'pointer' }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <span style={{ color: css(color) }}><Icon name={icon} size={15} /></span>
        <span style={{ ...rounded(13, 'medium'), color: '#fff', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', minWidth: 0 }}>{run.title}</span>
        <div style={{ flex: 1 }} />
        <span style={{ ...mono(9), color: css(Holo.ice, 0.6), whiteSpace: 'nowrap' }}>{run.action}</span>
      </div>
      <span style={{ ...mono(10), color: css(Holo.ice, 0.6) }}>{timing}</span>
      {expanded && (
        <div onClick={(e) => e.stopPropagation()} style={{ display: 'flex', flexDirection: 'column', gap: 4, cursor: 'default' }}>
          {explanations.map((e, i) => <ExplanationCard key={i} explanation={e} language={language} />)}
          {run.error && <span className="selectable" style={{ ...mono(10), color: css(Holo.red) }}>{run.error}</span>}
        </div>
      )}
    </div>
  );
}

function ArtifactRow({ artifact, ko }: { artifact: ArtifactRecord; ko: boolean }) {
  const name = artifact.path.split('/').pop() ?? artifact.path;
  return (
    <div style={{ ...rowStyle, display: 'flex', alignItems: 'center', gap: 8 }}>
      <span style={{ color: css(Holo.cyan) }}><Icon name="doc.fill" size={15} /></span>
      <div style={{ display: 'flex', flexDirection: 'column', minWidth: 0 }}>
        <span style={{ ...rounded(13), color: '#fff', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{name}</span>
        <span style={{ ...mono(9), color: css(Holo.ice, 0.6) }}>{artifact.description} · {byteCount(artifact.size, ko)}</span>
      </div>
      <div style={{ flex: 1 }} />
      {/* The iPad shared the file; on the PC it is shown in its folder (to open, send or copy). */}
      <button className="holo-button" title={ko ? '폴더에서 보기' : 'Show in folder'} aria-label={ko ? '폴더에서 보기' : 'Show in folder'}
        onClick={() => void window.kyora.records({ kind: 'reveal', path: artifact.path })}
        style={{ background: 'none', border: 0, padding: 0, color: css(Holo.cyan), cursor: 'pointer' }}>
        <Icon name="square.and.arrow.up" size={15} />
      </button>
    </div>
  );
}

export function HistoryPanel() {
  const language = useKyora((s) => s.currentLanguage);
  const ko = language === 'ko';
  const [tab, setTab] = useState(0);
  const [search, setSearch] = useState('');
  const [list, setList] = useState<RecordsList>(EMPTY);
  const [selectedRun, setSelectedRun] = useState<string | null>(null);
  const [exported, setExported] = useState<string | null>(null);

  const reload = useCallback((query = search) => {
    void window.kyora.records({ kind: 'list', search: query }).then(setList);
  }, [search]);
  // .onAppear(perform: reload) and .onChange(of: tab) { reload() }
  useEffect(() => { reload(); }, [tab]); // eslint-disable-line react-hooks/exhaustive-deps

  const s = list.stats;
  const stats = ko
    ? `명령 ${s.commands} · 작업 ${s.runs} · 메시지 ${s.messages} · 설명 ${s.explanations} · 파일 ${s.artifacts}`
    : `Commands ${s.commands} · Runs ${s.runs} · Messages ${s.messages} · Explanations ${s.explanations} · Files ${s.artifacts}`;

  return (
    <PanelContainer title={ko ? '전체 기록' : 'Complete record'} icon="clock.arrow.circlepath">
      <span style={{ ...mono(10), color: css(Holo.ice, 0.7), flexShrink: 0 }}>{stats}</span>
      <SegmentedPicker value={tab} onChange={setTab} options={[
        { value: 0, label: ko ? '대화' : 'Conversation' },
        { value: 1, label: ko ? '작업' : 'Tasks' },
        { value: 2, label: ko ? '파일' : 'Files' },
      ]} />
      {tab === 0 && (
        <HudTextField id="history-search" value={search} onChange={setSearch} onSubmit={(q) => reload(q)}
          placeholder={ko ? '검색' : 'Search'} style={{ flexShrink: 0 }} />
      )}
      <div className="holo-scroll" style={{ flex: 1, minHeight: 0, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 8 }}>
        {tab === 0 && list.messages.map((m) => <MessageRow key={m.id} message={m} />)}
        {tab === 1 && list.runs.map((r) => (
          <RunRow key={r.id} run={r} expanded={selectedRun === r.id} language={language}
            toggle={() => setSelectedRun((id) => (id === r.id ? null : r.id))} />
        ))}
        {tab === 2 && list.artifacts.map((a) => <ArtifactRow key={a.id} artifact={a} ko={ko} />)}
      </div>
      <div style={{ display: 'flex', alignItems: 'center', gap: 12, flexShrink: 0 }}>
        <MonoButton label={ko ? '대화 내보내기' : 'Export transcript'} onClick={() => {
          void window.kyora.records({ kind: 'export' }).then((file) => { setExported(file); reload(); });
        }} />
        {exported && (
          <MonoButton label={ko ? '폴더에서 보기' : 'Show in folder'} icon="square.and.arrow.up" weight="medium"
            onClick={() => void window.kyora.records({ kind: 'reveal', path: exported })} />
        )}
        <div style={{ flex: 1 }} />
        <span style={{ ...mono(9), color: css(Holo.ice, 0.5), textAlign: 'right' }}>
          {ko ? '문서 › Kyora 폴더에도 저장됩니다' : 'Also saved in Documents › Kyora'}
        </span>
      </div>
    </PanelContainer>
  );
}
