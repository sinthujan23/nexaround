import { useMemo, useState } from 'react';
import { apiPatch, apiPost, useApi } from '../api';
import { EditIcon, ExternalLinkIcon, PlusIcon } from '../components/Icons';
import { Badge, Card, Drawer, EmptyState, PageError, PageLoading, SearchBar, Switch, Toast } from '../components/Kit';
import { useToast } from '../hooks';
import './NevaQuestions.css';

// Neva's ready-made questions: what explorers can tap instead of typing
// (backend app/api/v1/neva_questions.py; the client's list, 2026-12-17).
// Categories on the left, their questions on the right. Test asks the real
// Neva at a chosen city; only a question marked Correct can be switched on.

const STATUS = {
  draft: { label: 'To test', tone: 'yellow' },
  correct: { label: 'Correct', tone: 'green' },
  needs_fix: { label: 'Needs fix', tone: 'red' },
  hidden: { label: 'Hidden', tone: 'ghost' },
};
const NEEDS = {
  places: 'Place search',
  better_search: 'Better search',
  app_feature: 'Our own features',
  no_service: 'No service yet',
};
const FILTERS = [['', 'All'], ['live', 'On in app'], ['draft', 'To test'], ['correct', 'Correct'], ['needs_fix', 'Needs fix'], ['hidden', 'Hidden']];
const CITIES = [
  ['Downtown Dubai, Dubai', 25.1972, 55.2744],
  ['Covent Garden, London', 51.5115, -0.1240],
  ['Khlong Toei, Bangkok', 13.7373, 100.5605],
  ['Midtown, New York', 40.7549, -73.9840],
  ['Shinjuku, Tokyo', 35.6909, 139.7003],
  ['Pinheiros, São Paulo', -23.5614, -46.6823],
  ['Westlands, Nairobi', -1.2676, 36.8108],
  ['Fort, Colombo', 6.9344, 79.8428],
  ['Fort Kochi, Kerala', 9.9658, 76.2421],
  ['Sydney CBD, Sydney', -33.8708, 151.2073],
];

const matches = (q, filter) => !filter || (filter === 'live' ? q.is_live : q.status === filter);
const km = (m) => (m < 1000 ? `${m} m` : `${(m / 1000).toFixed(1)} km`);
const day = (v) => new Date(v).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' });

/** Neva's reply the way the app shows it: **bold**, "* " bullets, an action button. */
function Reply({ text }) {
  const bold = (line) => line.split(/\*\*(.+?)\*\*/g).map((part, i) => (i % 2 ? <b key={i}>{part}</b> : part));
  return (
    <div className="nq-reply">
      {text.split('\n').filter((l) => l.trim()).map((line, i) => {
        const action = line.trim().match(/^\[action:[^|\]]+\|([^\]]+)\]$/);
        if (action) return <div key={i}><Badge tone="green">{action[1]}</Badge></div>;
        const bullet = line.match(/^\s*[*-]\s+(.*)$/);
        return bullet
          ? <div key={i} className="nq-bullet">{bold(bullet[1])}</div>
          : <p key={i}>{bold(line)}</p>;
      })}
    </div>
  );
}

// ── Test ────────────────────────────────────────────────────────────────────

function TestDrawer({ question, rule, onClose, onSave }) {
  const [city, setCity] = useState(0);
  const [answer, setAnswer] = useState(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState('');
  const [note, setNote] = useState(question.note || '');

  const ask = async () => {
    setBusy('ask');
    setError('');
    const [area, latitude, longitude] = CITIES[city];
    try {
      const res = await apiPost(`/admin/neva-questions/${question.id}/test`, { area, latitude, longitude });
      setAnswer({ ...res, area });
    } catch (e) { setError(e.message || 'Neva could not answer. Please try again.'); }
    setBusy('');
  };
  const save = async (changes) => {
    setBusy('save');
    if (!await onSave({ ...changes, note: note.trim() })) setBusy('');
  };

  return (
    <Drawer
      wide title={question.text} subtitle="See Neva's real answer, then decide" onClose={onClose}
      footer={(
        <>
          <button type="button" className="btn btn-ghost" disabled={!!busy} onClick={() => save({ status: 'needs_fix' })}>Needs fix</button>
          <button type="button" className="btn btn-ghost" disabled={!!busy} onClick={() => save({ status: 'correct' })}>Correct</button>
          <button type="button" className="btn btn-primary" disabled={!!busy} onClick={() => save({ status: 'correct', is_live: true })}>Correct, switch on</button>
        </>
      )}
    >
      <div className="nq-ask">
        <select className="form-select" value={city} onChange={(e) => setCity(Number(e.target.value))} aria-label="Where the explorer is">
          {CITIES.map(([name], i) => <option key={name} value={i}>{name}</option>)}
        </select>
        <button type="button" className="btn btn-primary" disabled={!!busy} onClick={ask}>
          {busy === 'ask' ? 'Asking Neva…' : answer ? 'Ask again' : 'Ask Neva'}
        </button>
      </div>
      <div className="nq-hint">Each test costs about 1 cent, like one question from an explorer.</div>
      {error && <div className="nq-error">{error}</div>}

      {answer && (
        <div className="nq-answer">
          <div className="nq-label">
            Her answer in {answer.area}
            <span>{answer.query ? `Searched “${answer.query}”` : 'Did not search'} · {answer.seconds}s</span>
          </div>
          <Reply text={answer.text} />
          <div className="nq-label">Pinned on the map <span>{answer.places.length || 'None'}</span></div>
          {answer.places.map((p, i) => (
            <div key={`${p.name}-${i}`} className="nq-place">
              <span className="nq-pin">{i + 1}</span>
              <div>
                <b>{p.name}</b> <span className="nq-muted">{km(p.distance_m)}{p.kind && ` · ${p.kind}`}</span>
                {p.address && <div className="nq-muted">{p.address}</div>}
              </div>
              <a
                href={`https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(`${p.name} ${p.address}`.trim())}`}
                target="_blank" rel="noreferrer" title="Check on Google Maps"
              ><ExternalLinkIcon size={14} /></a>
            </div>
          ))}
        </div>
      )}

      <div className="form-group" style={{ marginTop: 20 }}>
        <label className="form-label" htmlFor="nq-note">Note</label>
        <textarea id="nq-note" className="form-textarea" value={note} maxLength={2000} onChange={(e) => setNote(e.target.value)} placeholder="What was wrong, or what to remember" />
      </div>
      {question.tip && <div className="nq-hint">Tip for Neva: {question.tip}</div>}
      {(question.keep_words || question.drop_words) && (
        <div className="nq-hint">
          Places: {question.keep_words ? `only with “${question.keep_words}”` : 'all'}
          {question.drop_words ? `, never with “${question.drop_words}”` : ''}
        </div>
      )}
      {rule && <div className="nq-hint">Category rule: {rule}</div>}
    </Drawer>
  );
}

// ── Add / edit a question ───────────────────────────────────────────────────

function QuestionDrawer({ question, categories, categoryId, onClose, onSave }) {
  const [form, setForm] = useState({
    text: question?.text || '',
    category_id: question?.category_id || categoryId || categories[0]?.id,
    needs: question?.needs || 'places',
    must_search: question ? question.must_search : true,
    tip: question?.tip || '',
    keep_words: question?.keep_words || '',
    drop_words: question?.drop_words || '',
    note: question?.note || '',
    ...(question ? { status: question.status } : {}),
  });
  const [saving, setSaving] = useState(false);
  const set = (k, v) => setForm((f) => ({ ...f, [k]: v }));

  const submit = async (e) => {
    e.preventDefault();
    setSaving(true);
    const body = {
      ...form, text: form.text.trim(), tip: form.tip.trim(), note: form.note.trim(),
      keep_words: form.keep_words.trim(), drop_words: form.drop_words.trim(),
    };
    // An unchanged status stays out, so the checked date is kept.
    if (question && body.status === question.status) delete body.status;
    if (!await onSave(body)) setSaving(false);
  };

  return (
    <Drawer
      title={question ? 'Edit question' : 'Add a question'}
      subtitle={question ? (question.ref ? `No. ${question.ref} in the client's list` : 'Added here') : 'It starts as “To test”'}
      onClose={onClose} onSubmit={submit}
      footer={(
        <>
          <button type="button" className="btn btn-ghost" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn btn-primary" disabled={saving || !form.text.trim()}>{saving ? 'Saving…' : 'Save'}</button>
        </>
      )}
    >
      <div className="form-group">
        <label className="form-label" htmlFor="nq-text">Question</label>
        <textarea id="nq-text" className="form-textarea" maxLength={300} value={form.text} onChange={(e) => set('text', e.target.value)} placeholder="Find a nearby ATM." />
      </div>
      <div className="form-group">
        <label className="form-label" htmlFor="nq-cat">Category</label>
        <select id="nq-cat" className="form-select" value={form.category_id} onChange={(e) => set('category_id', Number(e.target.value))}>
          {categories.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
        </select>
      </div>
      <div className="form-group">
        <label className="form-label" htmlFor="nq-needs">What it needs</label>
        <select id="nq-needs" className="form-select" value={form.needs} onChange={(e) => set('needs', e.target.value)}>
          {Object.entries(NEEDS).map(([v, l]) => <option key={v} value={v}>{l}</option>)}
        </select>
      </div>
      <div className="form-group">
        <Switch checked={form.must_search} onChange={(v) => set('must_search', v)} label="Neva must look up real places" />
        <div className="nq-hint">Turn off only for advice questions, like “I lost my passport”.</div>
      </div>
      <div className="form-group">
        <label className="form-label" htmlFor="nq-tip">Tip for Neva</label>
        <textarea id="nq-tip" className="form-textarea" maxLength={1000} value={form.tip} onChange={(e) => set('tip', e.target.value)} placeholder="Search 'yoga studio'. Name yoga studios, not gyms." />
        <div className="nq-hint">How Neva should answer this question: what to search for, what not to show. Leave empty when her answer is already right.</div>
      </div>
      <div className="form-group">
        <label className="form-label" htmlFor="nq-keep">Show only places with these words</label>
        <input id="nq-keep" className="form-input" maxLength={500} value={form.keep_words} onChange={(e) => set('keep_words', e.target.value)} placeholder="kind:beach" />
        <label className="form-label" htmlFor="nq-drop" style={{ marginTop: 10 }}>Never show places with these words</label>
        <input id="nq-drop" className="form-input" maxLength={500} value={form.drop_words} onChange={(e) => set('drop_words', e.target.value)} placeholder="club, bar, sport" />
        <div className="nq-hint">Separate words with commas. They are checked against each place's name and kind, before Neva sees the places. Start a word with “kind:” to check the kind only, or “name:” to check the name only. Leave both empty to show every place.</div>
      </div>
      {question && (
        <div className="form-group">
          <label className="form-label" htmlFor="nq-status">Status</label>
          <select id="nq-status" className="form-select" value={form.status} onChange={(e) => set('status', e.target.value)}>
            {Object.entries(STATUS).map(([v, s]) => <option key={v} value={v}>{s.label}</option>)}
          </select>
          {question.is_live && form.status !== 'correct' && <div className="nq-hint">This switches it off in the app.</div>}
        </div>
      )}
      <div className="form-group">
        <label className="form-label" htmlFor="nq-qnote">Note</label>
        <textarea id="nq-qnote" className="form-textarea" maxLength={2000} value={form.note} onChange={(e) => set('note', e.target.value)} />
      </div>
    </Drawer>
  );
}

function CategoryDrawer({ category, onClose, onSave }) {
  const [name, setName] = useState(category.name);
  const [shortName, setShortName] = useState(category.short_name);
  const [rule, setRule] = useState(category.rule);
  const [saving, setSaving] = useState(false);
  const submit = async (e) => {
    e.preventDefault();
    setSaving(true);
    if (!await onSave({ name: name.trim(), short_name: shortName.trim(), rule: rule.trim() })) setSaving(false);
  };
  return (
    <Drawer
      title="Edit category" onClose={onClose} onSubmit={submit}
      footer={(
        <>
          <button type="button" className="btn btn-ghost" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn btn-primary" disabled={saving || !name.trim() || !shortName.trim()}>{saving ? 'Saving…' : 'Save'}</button>
        </>
      )}
    >
      <div className="form-group">
        <label className="form-label" htmlFor="nq-cname">Name</label>
        <input id="nq-cname" className="form-input" maxLength={120} value={name} onChange={(e) => setName(e.target.value)} />
      </div>
      <div className="form-group">
        <label className="form-label" htmlFor="nq-short">Button name in the app</label>
        <input id="nq-short" className="form-input" maxLength={24} value={shortName} onChange={(e) => setShortName(e.target.value)} />
      </div>
      <div className="form-group">
        <label className="form-label" htmlFor="nq-rule">What Neva must be careful about</label>
        <textarea id="nq-rule" className="form-textarea" style={{ minHeight: 140 }} maxLength={2000} value={rule} onChange={(e) => setRule(e.target.value)} />
        <div className="nq-hint">Added to her instructions for every question in this category.</div>
      </div>
    </Drawer>
  );
}

// ── Page ────────────────────────────────────────────────────────────────────

export default function NevaQuestions() {
  const { data, error, refetch } = useApi('/admin/neva-questions');
  const [toast, notify] = useToast();
  const [saved, setSaved] = useState({ questions: {}, categories: {} }); // rows saved since the list was loaded
  const [picked, setPicked] = useState(null); // category id; null = all
  const [filter, setFilter] = useState('');
  const [search, setSearch] = useState('');
  const [drawer, setDrawer] = useState(null); // {kind: test | edit | add | category, row}

  const categories = useMemo(
    () => (data?.categories || []).map((c) => saved.categories[c.id] || c), [data, saved]);
  const questions = useMemo(() => {
    const loaded = data?.questions || [];
    const ids = new Set(loaded.map((q) => q.id));
    return [...loaded.map((q) => saved.questions[q.id] || q), ...Object.values(saved.questions).filter((q) => !ids.has(q.id))];
  }, [data, saved]);
  const counts = useMemo(
    () => Object.fromEntries(FILTERS.map(([v]) => [v, questions.filter((q) => matches(q, v)).length])), [questions]);

  if (error && !data) return <PageError error={error} onRetry={refetch} />;
  if (!data) return <PageLoading />;

  const words = search.trim().toLowerCase();
  const found = questions.filter((q) => matches(q, filter) && (!words || q.text.toLowerCase().includes(words) || String(q.ref) === words));
  const shown = picked ? found.filter((q) => q.category_id === picked) : found;
  const category = categories.find((c) => c.id === picked);
  const categoryOf = (q) => categories.find((c) => c.id === q.category_id);

  const keep = (kind, row) => setSaved((s) => ({ ...s, [kind]: { ...s[kind], [row.id]: row } }));
  const run = async (kind, call, done) => {
    try {
      keep(kind, await call());
      notify(done);
      setDrawer(null);
      return true;
    } catch (e) {
      notify(e.message || 'Could not save', 'error');
      return false;
    }
  };
  const saveQuestion = (q, changes, done = 'Saved') => run('questions', () => apiPatch(`/admin/neva-questions/${q.id}`, changes), done);
  const saveCategory = (c, changes, done = 'Saved') => run('categories', () => apiPatch(`/admin/neva-questions/categories/${c.id}`, changes), done);
  const addQuestion = (body) => run('questions', () => apiPost('/admin/neva-questions', body), 'Question added');

  return (
    <div className="nq-page">
      <div className="nq-toolbar">
        <div className="seg">
          {FILTERS.map(([v, l]) => (
            <button key={v || 'all'} type="button" className={`seg-btn ${filter === v ? 'active' : ''}`} onClick={() => setFilter(v)}>
              {l} <span className="seg-count">{counts[v]}</span>
            </button>
          ))}
        </div>
        <SearchBar value={search} onChange={setSearch} placeholder="Search words or No." />
        <button type="button" className="btn btn-primary btn-sm" onClick={() => setDrawer({ kind: 'add' })}><PlusIcon size={14} /> Add question</button>
      </div>

      <div className="nq-split">
        <Card className="nq-cats">
          <button type="button" className={`nq-cat ${picked ? '' : 'active'}`} onClick={() => setPicked(null)}>
            <span>All categories</span><small>{found.length}</small>
          </button>
          {categories.map((c) => (
            <button key={c.id} type="button" className={`nq-cat ${picked === c.id ? 'active' : ''} ${c.is_active ? '' : 'off'}`} onClick={() => setPicked(c.id)}>
              <span>{c.name}</span>
              <small>{c.is_active ? found.filter((q) => q.category_id === c.id).length : 'Off'}</small>
            </button>
          ))}
        </Card>

        <Card className="nq-list">
          <div className="nq-head">
            <div>
              <h3>{category ? category.name : 'All categories'}</h3>
              <div className="nq-muted">
                {questions.filter((q) => q.is_live && (!category || q.category_id === category.id)).length} on in the app
                {category && !category.is_active && ' · this category is off, so none are shown'}
              </div>
            </div>
            {category && (
              <div className="nq-actions">
                <button type="button" className="btn btn-ghost btn-sm" onClick={() => setDrawer({ kind: 'category', row: category })}><EditIcon size={14} /> Edit rule</button>
                <Switch
                  checked={category.is_active} label={category.is_active ? 'On' : 'Off'}
                  onChange={(v) => saveCategory(category, { is_active: v }, v ? 'Category switched on' : 'Category switched off')}
                />
              </div>
            )}
          </div>

          {!shown.length ? (
            <EmptyState title="No questions here">Try another filter, category or search.</EmptyState>
          ) : (
            <div className="table-wrap">
              <table>
                <thead><tr><th>No.</th><th>Question</th><th>Status</th><th>Taps</th><th>In the app</th><th></th></tr></thead>
                <tbody>
                  {shown.map((q) => (
                    <tr key={q.id}>
                      <td className="nq-muted">{q.ref || '—'}</td>
                      <td className="nq-text">
                        <div>{q.text}</div>
                        <div className="nq-muted">
                          {[!category && categoryOf(q)?.name, NEEDS[q.needs], q.note].filter(Boolean).join(' · ')}
                        </div>
                      </td>
                      <td>
                        <Badge tone={STATUS[q.status].tone} title={q.checked_at ? `${q.checked_by}, ${day(q.checked_at)}` : undefined}>{STATUS[q.status].label}</Badge>
                      </td>
                      <td>{q.taps}</td>
                      <td>
                        <span title={q.status === 'correct' ? undefined : 'Test it and mark it Correct first'}>
                          <Switch
                            checked={q.is_live} disabled={q.status !== 'correct'} label={q.is_live ? 'On' : 'Off'}
                            onChange={(v) => saveQuestion(q, { is_live: v }, v ? 'Now shown in the app' : 'No longer shown in the app')}
                          />
                        </span>
                      </td>
                      <td>
                        <div className="nq-actions">
                          <button type="button" className="btn btn-ghost btn-sm" onClick={() => setDrawer({ kind: 'test', row: q })}>Test</button>
                          <button type="button" className="icon-btn" title="Edit" onClick={() => setDrawer({ kind: 'edit', row: q })}><EditIcon size={16} /></button>
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </Card>
      </div>

      {drawer?.kind === 'test' && (
        <TestDrawer
          question={drawer.row} rule={categoryOf(drawer.row)?.rule} onClose={() => setDrawer(null)}
          onSave={(changes) => saveQuestion(drawer.row, changes, changes.is_live ? 'Correct and switched on' : 'Saved')}
        />
      )}
      {(drawer?.kind === 'edit' || drawer?.kind === 'add') && (
        <QuestionDrawer
          question={drawer.row} categories={categories} categoryId={picked} onClose={() => setDrawer(null)}
          onSave={(body) => (drawer.row ? saveQuestion(drawer.row, body) : addQuestion(body))}
        />
      )}
      {drawer?.kind === 'category' && (
        <CategoryDrawer category={drawer.row} onClose={() => setDrawer(null)} onSave={(changes) => saveCategory(drawer.row, changes)} />
      )}
      <Toast toast={toast} />
    </div>
  );
}
