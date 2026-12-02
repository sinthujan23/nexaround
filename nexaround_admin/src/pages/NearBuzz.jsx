import { useEffect, useState } from 'react';
import { useApi, apiPost, apiPut } from '../api';
import { ExternalLinkIcon, RefreshIcon } from '../components/Icons';
import { Badge, Card, EmptyState, Modal, PageError, PageLoading, SearchBar, Toast } from '../components/Kit';
import { useToast } from '../hooks';
import './NearBuzz.css';

// NearBuzz: events and food offers near the explorer, read from public web
// pages (backend app/services/nearbuzz). Layout A (picked 2026-12-02): a
// header with the switch and four usage tiles, then one tab at a time —
// Listings (hide a wrong item), Pages (what is read; add or block one),
// Testing (tester emails, test city, test push) and Limits (the caps).
// The switch is Off | Everyone; testers always see NearBuzz.

const TZ = 'Asia/Colombo';
const fmtDay = (d) => (d ? new Date(`${d}T00:00:00`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }) : '');
const fmtWhen = (v) => (v
  ? new Date(v).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', timeZone: TZ })
  : '—');
const host = (u) => { try { return new URL(u).hostname.replace(/^www\./, ''); } catch { return u; } };
const dates = (x) => {
  if (x.start_date && x.end_date && x.end_date !== x.start_date) return `${fmtDay(x.start_date)} – ${fmtDay(x.end_date)}`;
  if (!x.start_date && x.end_date) return `Until ${fmtDay(x.end_date)}`;
  return fmtDay(x.start_date || x.end_date) || '—';
};
const emailList = (s) => (s || '').split(',').map((e) => e.trim()).filter(Boolean);

function Pager({ page, pages, setPage }) {
  if (pages <= 1) return null;
  return (
    <div className="nb-pager">
      <button type="button" className="btn btn-ghost btn-sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</button>
      <span>Page {page} of {pages}</span>
      <button type="button" className="btn btn-ghost btn-sm" disabled={page >= pages} onClick={() => setPage(page + 1)}>Next</button>
    </div>
  );
}

function useDebounced(value, ms = 300) {
  const [v, setV] = useState(value);
  useEffect(() => {
    const t = setTimeout(() => setV(value), ms);
    return () => clearTimeout(t);
  }, [value, ms]);
  return v;
}

// ── Header: switch + usage ──────────────────────────────────────────────────

function Tile({ label, value, cap, note }) {
  const pct = cap ? Math.min(100, Math.round(((value || 0) / cap) * 100)) : null;
  return (
    <div className="nb-tile">
      <div className="nb-tile-label">{label}</div>
      <div className="nb-tile-value">{value ?? '—'}{cap != null && <small> / {cap}</small>}</div>
      {pct != null
        ? <div className="nb-bar"><span className={pct >= 85 ? 'warn' : ''} style={{ width: `${pct}%` }} /></div>
        : null}
      <div className="nb-tile-note">{note}</div>
    </div>
  );
}

function Header({ settings, stats, onMode, saving }) {
  const on = settings.mode === 'on';
  const testers = emailList(settings.testers).length;
  return (
    <Card>
      <div className="nb-head">
        <div>
          <div className="nb-title"><span className={`nb-dot ${on ? 'on' : 'off'}`} />NearBuzz</div>
          <div className="nb-sub">Events &amp; food offers within 20 km for the next 5 days · Home pop-up + one morning push a day</div>
          {!settings.tavily_key_set && <div style={{ marginTop: 8 }}><Badge tone="red">Tavily key missing — add it in Settings</Badge></div>}
        </div>
        <div className="nb-switch">
          <div className="seg">
            {[['off', 'Off'], ['on', 'Everyone']].map(([v, l]) => (
              <button
                key={v} type="button" disabled={saving}
                className={`seg-btn ${settings.mode === v ? 'active' : ''}`}
                onClick={() => settings.mode !== v && onMode(v)}
              >{l}</button>
            ))}
          </div>
          <div className="nb-switch-note">
            {on ? 'Every explorer sees NearBuzz' : `Only testers see it (${testers})`}
          </div>
        </div>
      </div>
      {stats && (
        <div className="nb-tiles">
          <Tile
            label="Coming up"
            value={<>{stats.listings.upcoming_events} <small>events</small> · {stats.listings.upcoming_offers} <small>offers</small></>}
            note={`${stats.areas_active_14d} active areas · ${stats.explorers_7d ?? 0} explorers this week`}
          />
          <Tile label="Pages read today" value={stats.pages_read_today} cap={stats.pages_cap} note="Gemini Flash-Lite · about $0.0008 each" />
          <Tile label="Tavily this month" value={stats.tavily_this_month} cap={stats.tavily_cap} note="Free plan: 1,000 a month" />
          <Tile label="Map lookups today" value={stats.geocodes_today} cap={stats.geocodes_cap} note="Geoapify free tier" />
        </div>
      )}
    </Card>
  );
}

// ── Listings ────────────────────────────────────────────────────────────────

function Listings({ notify, onChange }) {
  const [show, setShow] = useState('upcoming');
  const [kind, setKind] = useState('');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  const [open, setOpen] = useState(null);
  const query = useDebounced(search.trim());
  const { data, error, refetch } = useApi(
    `/admin/nearbuzz/listings?show=${show}&page=${page}${kind ? `&kind=${kind}` : ''}${query ? `&q=${encodeURIComponent(query)}` : ''}`,
  );
  const items = data?.items || [];
  const pages = Math.max(1, Math.ceil((data?.total || 0) / 50));

  const hide = async (x, hidden) => {
    try {
      await apiPost(`/admin/nearbuzz/listings/${x.id}/hide`, { hidden });
      notify(hidden ? 'Hidden from the app' : 'Shown again');
      refetch();
      onChange();
    } catch (e) { notify(e.message || 'Could not save', 'error'); }
  };

  return (
    <Card>
      <div className="nb-toolbar">
        <div className="seg">
          {[['upcoming', 'Upcoming'], ['hidden', 'Hidden'], ['all', 'All']].map(([v, l]) => (
            <button key={v} type="button" className={`seg-btn ${show === v ? 'active' : ''}`} onClick={() => { setShow(v); setPage(1); }}>{l}</button>
          ))}
        </div>
        <div className="seg">
          {[['', 'Both'], ['event', 'Events'], ['offer', 'Offers']].map(([v, l]) => (
            <button key={v || 'both'} type="button" className={`seg-btn ${kind === v ? 'active' : ''}`} onClick={() => { setKind(v); setPage(1); }}>{l}</button>
          ))}
        </div>
        <div className="grow" />
        <SearchBar value={search} onChange={(v) => { setSearch(v); setPage(1); }} placeholder="Title, town, venue or site" style={{ minWidth: 240 }} />
        <button type="button" className="btn btn-ghost btn-sm" onClick={refetch} title="Refresh"><RefreshIcon size={14} /></button>
      </div>
      {error && <PageError error={error} onRetry={refetch} />}
      {!error && !data && <PageLoading />}
      {!error && data && !items.length && (
        <EmptyState title="Nothing here">Listings appear once explorers open the app in an area and its pages are read.</EmptyState>
      )}
      {!!items.length && (
        <div className="table-wrap">
          <table>
            <thead>
              <tr><th>Listing</th><th>When</th><th>Where</th><th>Price / offer</th><th>Source</th><th></th></tr>
            </thead>
            <tbody>
              {items.map((x) => (
                <tr key={x.id} style={x.hidden ? { opacity: 0.5 } : undefined}>
                  <td style={{ maxWidth: 340 }}>
                    <div className="nb-row-title">
                      <span className={`nb-pill ${x.kind}`}>{x.kind === 'event' ? 'Event' : 'Offer'}</span>{x.title}
                    </div>
                    <button type="button" className="nb-link" onClick={() => setOpen(open === x.id ? null : x.id)}>
                      {open === x.id ? 'Hide proof' : 'Show proof'}
                    </button>
                    {open === x.id && (
                      <div className="nb-proof">
                        {x.evidence
                          ? <>The page says: <q>{x.evidence}</q></>
                          : <>Taken from the page&apos;s own event data (schema.org).</>}
                        {x.booking_url && x.booking_url !== x.source_url && (
                          <div style={{ marginTop: 6 }}>
                            Book / offer link: <a href={x.booking_url} target="_blank" rel="noreferrer">{host(x.booking_url)}</a>
                          </div>
                        )}
                      </div>
                    )}
                  </td>
                  <td style={{ whiteSpace: 'nowrap' }}>
                    {dates(x)}
                    {x.times && <div className="nb-muted">{x.times}</div>}
                  </td>
                  <td style={{ maxWidth: 220 }}>
                    {x.chain_brand ? `All ${x.chain_brand} outlets` : (x.venue || '—')}
                    <div className="nb-muted">
                      {[x.town, x.country].filter(Boolean).join(', ')}{x.place_precision === 'town' && x.town ? ' · town centre' : ''}
                    </div>
                  </td>
                  <td style={{ maxWidth: 200 }}>
                    {x.discount_percent ? <b>{x.discount_percent}% off </b> : null}
                    {x.price_text || (x.discount_percent ? '' : '—')}
                    {x.coupon_code && <div><Badge tone="green">Code {x.coupon_code}</Badge></div>}
                  </td>
                  <td style={{ whiteSpace: 'nowrap' }}>
                    <a href={x.source_url} target="_blank" rel="noreferrer" style={{ display: 'inline-flex', gap: 4, alignItems: 'center' }}>
                      {host(x.source_url)} <ExternalLinkIcon size={12} />
                    </a>
                    <div className="nb-muted">Checked {fmtWhen(x.checked_at)}</div>
                  </td>
                  <td>
                    {x.hidden
                      ? <button type="button" className="btn btn-ghost btn-sm" onClick={() => hide(x, false)}>Show</button>
                      : <button type="button" className="btn btn-danger-ghost btn-sm" onClick={() => hide(x, true)}>Hide</button>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <Pager page={page} pages={pages} setPage={setPage} />
    </Card>
  );
}

// ── Pages ───────────────────────────────────────────────────────────────────

const STATUS = {
  active: ['green', 'Active'],
  blocked: ['red', 'Blocked'],
  dead: ['yellow', 'Not working'],
};
const FOUND_BY = { tavily: 'Search', follow: 'Linked from a list', admin: 'Added by hand' };

function Pages({ notify }) {
  const [status, setStatus] = useState('');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  const [adding, setAdding] = useState(false);
  const [busy, setBusy] = useState(null);
  const query = useDebounced(search.trim());
  const { data, error, refetch } = useApi(
    `/admin/nearbuzz/sources?page=${page}${status ? `&status=${status}` : ''}${query ? `&q=${encodeURIComponent(query)}` : ''}`,
  );
  const items = data?.items || [];
  const pages = Math.max(1, Math.ceil((data?.total || 0) / 50));

  const setSourceStatus = async (s, next) => {
    try {
      await apiPost(`/admin/nearbuzz/sources/${s.id}/status`, { status: next });
      notify(next === 'blocked' ? 'Blocked — this page is no longer read and its listings are hidden' : 'Unblocked — it will be read again');
      refetch();
    } catch (e) { notify(e.message || 'Could not save', 'error'); }
  };
  const readNow = async (s) => {
    setBusy(s.id);
    try {
      const res = await apiPost(`/admin/nearbuzz/sources/${s.id}/read-now`, {});
      notify(`Read: ${res.result}${res.listings != null ? ` · ${res.listings} listings` : ''}${res.last_error ? ` · ${res.last_error}` : ''}`);
      refetch();
    } catch (e) { notify(e.message || 'Could not read the page', 'error'); } finally { setBusy(null); }
  };

  return (
    <Card>
      <div className="nb-toolbar">
        <div className="seg">
          {[['', 'All'], ['active', 'Active'], ['blocked', 'Blocked'], ['dead', 'Not working']].map(([v, l]) => (
            <button key={v || 'all'} type="button" className={`seg-btn ${status === v ? 'active' : ''}`} onClick={() => { setStatus(v); setPage(1); }}>{l}</button>
          ))}
        </div>
        <div className="grow" />
        <SearchBar value={search} onChange={(v) => { setSearch(v); setPage(1); }} placeholder="Web address" style={{ minWidth: 220 }} />
        <button type="button" className="btn btn-primary btn-sm" onClick={() => setAdding(true)}>Add a page</button>
      </div>
      {error && <PageError error={error} onRetry={refetch} />}
      {!error && !data && <PageLoading />}
      {!error && data && !items.length && (
        <EmptyState title="No pages">Pages are found automatically for each area explorers are in, or add one by hand.</EmptyState>
      )}
      {!!items.length && (
        <div className="table-wrap">
          <table>
            <thead><tr><th>Page</th><th>Found by</th><th>Status</th><th>Listings</th><th>Last read</th><th></th></tr></thead>
            <tbody>
              {items.map((s) => (
                <tr key={s.id}>
                  <td style={{ maxWidth: 380, wordBreak: 'break-all' }}>
                    <a href={s.url} target="_blank" rel="noreferrer">{s.url.replace(/^https?:\/\/(www\.)?/, '').slice(0, 80)}</a>
                    <div className="nb-muted">{s.kind === 'offer' ? 'Food offers' : 'Events'}{s.country ? ` · ${s.country}` : ''}</div>
                  </td>
                  <td>{FOUND_BY[s.found_by] || s.found_by}</td>
                  <td>
                    <Badge tone={STATUS[s.status]?.[0]}>{STATUS[s.status]?.[1] || s.status}</Badge>
                    {s.last_error && <div className="nb-muted" style={{ marginTop: 3 }}>{s.last_error}</div>}
                  </td>
                  <td>{s.listings}</td>
                  <td style={{ whiteSpace: 'nowrap' }}>{fmtWhen(s.last_fetched_at)}</td>
                  <td style={{ whiteSpace: 'nowrap' }}>
                    {s.status !== 'blocked' && (
                      <button type="button" className="btn btn-ghost btn-sm" disabled={busy === s.id} onClick={() => readNow(s)}>
                        {busy === s.id ? 'Reading…' : 'Read now'}
                      </button>
                    )}{' '}
                    {s.status === 'blocked'
                      ? <button type="button" className="btn btn-ghost btn-sm" onClick={() => setSourceStatus(s, 'active')}>Unblock</button>
                      : <button type="button" className="btn btn-danger-ghost btn-sm" onClick={() => setSourceStatus(s, 'blocked')}>Block</button>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <Pager page={page} pages={pages} setPage={setPage} />
      {adding && (
        <AddPage
          onClose={() => setAdding(false)}
          onAdded={() => { setAdding(false); refetch(); notify('Added — it is read within a few minutes, or press Read now'); }}
        />
      )}
    </Card>
  );
}

function AddPage({ onClose, onAdded }) {
  const [url, setUrl] = useState('');
  const [kind, setKind] = useState('event');
  const [country, setCountry] = useState('');
  const [err, setErr] = useState('');
  const [saving, setSaving] = useState(false);
  const submit = async (e) => {
    e.preventDefault();
    setSaving(true);
    setErr('');
    try {
      await apiPost('/admin/nearbuzz/sources', { url: url.trim(), kind, country: country.trim() });
      onAdded();
    } catch (e2) { setErr(e2.message || 'Could not add'); } finally { setSaving(false); }
  };
  return (
    <Modal title="Add a page to read" onClose={onClose} maxWidth={520}>
      <form onSubmit={submit}>
        <p style={{ marginTop: 0, fontSize: 13, color: 'var(--text-secondary)' }}>
          A public page that lists events or food offers — a venue&apos;s “What&apos;s on” page, a restaurant&apos;s
          or bank&apos;s dining-offers page. Social media pages can&apos;t be read.
        </p>
        <div className="form-group">
          <label className="form-label">Web address</label>
          <input className="form-input" required placeholder="https://…" value={url} onChange={(e) => setUrl(e.target.value)} />
        </div>
        <div className="form-group">
          <label className="form-label">Country</label>
          <input className="form-input" required placeholder="e.g. Sri Lanka" value={country} onChange={(e) => setCountry(e.target.value)} />
        </div>
        <div className="form-group">
          <label className="form-label">It lists</label>
          <div className="seg">
            {[['event', 'Events'], ['offer', 'Food offers']].map(([v, l]) => (
              <button key={v} type="button" className={`seg-btn ${kind === v ? 'active' : ''}`} onClick={() => setKind(v)}>{l}</button>
            ))}
          </div>
        </div>
        {err && <div className="login-error" style={{ marginBottom: 12 }}>{err}</div>}
        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
          <button type="button" className="btn btn-ghost btn-sm" onClick={onClose}>Cancel</button>
          <button type="submit" className="btn btn-primary btn-sm" disabled={saving}>{saving ? 'Adding…' : 'Add page'}</button>
        </div>
      </form>
    </Modal>
  );
}

// ── Testing ─────────────────────────────────────────────────────────────────

function Testing({ settings, onSave, notify, saving }) {
  const { data: places, refetch: refetchPlaces } = useApi('/admin/nearbuzz/test-areas');
  const [adding, setAdding] = useState('');
  const [pushing, setPushing] = useState(false);
  const testers = emailList(settings.testers);
  const areaLabel = (a) => `${a.place || a.cell}${a.country ? `, ${a.country}` : ''} — ${a.events} events · ${a.offers} offers`;
  const best = places?.areas?.[0];
  const using = places?.using;

  const saveTesters = async (list) => {
    if (await onSave({ testers: list.join(', ') })) refetchPlaces();
  };
  const add = async (e) => {
    e.preventDefault();
    const email = adding.trim().toLowerCase();
    if (!email) return;
    if (testers.map((t) => t.toLowerCase()).includes(email)) { notify('Already a tester', 'error'); return; }
    await saveTesters([...testers, email]);
    setAdding('');
  };
  const push = async () => {
    setPushing(true);
    try {
      const res = await apiPost('/admin/nearbuzz/test-push', {});
      if (res.message) notify(res.message, 'error');
      else if (!res.sent) notify(`No tester's phone got it — they need to open the app signed in first (${res.testers} tester${res.testers === 1 ? '' : 's'})`, 'error');
      else notify(`Push sent to ${res.sent} of ${res.testers} tester${res.testers === 1 ? '' : 's'} (${res.place})`);
    } catch (e) {
      notify(e.message || 'Could not send', 'error');
    } finally {
      setPushing(false);
    }
  };

  return (
    <Card>
      <ol className="nb-steps">
        <li><b>Testers</b> always see NearBuzz, even while it is Off. Other explorers see no change.</li>
        <li>They see the <b>test city</b>&apos;s events and offers wherever they really are, as if their phone were there.</li>
        <li>The Home pop-up shows at most <b>2 times a day</b> per phone — log out and in to see it again. The app must be a build that has NearBuzz.</li>
      </ol>

      <div className="nb-section-label">Testers ({testers.length})</div>
      {testers.length
        ? (
          <div className="nb-chips">
            {testers.map((t) => (
              <span key={t} className="nb-chip">
                {t}
                <button type="button" title="Remove" disabled={saving} onClick={() => saveTesters(testers.filter((x) => x !== t))}>×</button>
              </span>
            ))}
          </div>
        )
        : <div className="nb-muted">No testers yet.</div>}
      <form className="nb-inline" style={{ marginTop: 10 }} onSubmit={add}>
        <input className="form-input" type="email" placeholder="Explorer's sign-in email" value={adding} onChange={(e) => setAdding(e.target.value)} />
        <button type="submit" className="btn btn-primary btn-sm" disabled={saving || !adding.trim()}>Add tester</button>
      </form>

      <div className="nb-section-label">Test city</div>
      <div className="nb-inline">
        <select
          className="form-select" disabled={saving || !places} value={settings.test_area || ''}
          onChange={async (e) => { if (await onSave({ test_area: e.target.value })) refetchPlaces(); }}
        >
          <option value="">{best ? `Best: ${areaLabel(best)}` : 'Best city (none has listings yet)'}</option>
          {(places?.areas || []).map((a) => <option key={a.cell} value={a.cell}>{areaLabel(a)}</option>)}
        </select>
      </div>
      <div className="nb-help">
        {testers.length
          ? <>{places?.testers_found ?? '…'} of {testers.length} tester account{testers.length === 1 ? '' : 's'} found · they now see <b>{using ? areaLabel(using) : 'nothing yet'}</b></>
          : 'Add a tester first.'}
      </div>

      <div className="nb-section-label">Morning push</div>
      <div className="nb-inline">
        <button type="button" className="btn btn-ghost btn-sm" disabled={pushing || !testers.length} onClick={push}>
          {pushing ? 'Sending…' : 'Send test push now'}
        </button>
        <span className="nb-muted">Sends the “happening near you” push to every tester now, instead of waiting for 9–11 am.</span>
      </div>
    </Card>
  );
}

// ── Limits ──────────────────────────────────────────────────────────────────

function Limits({ settings, onSave, saving }) {
  const [form, setForm] = useState(null);
  const f = form || settings;
  const set = (k) => (e) => setForm({ ...f, [k]: e.target.value });
  const save = async () => {
    const ok = await onSave({
      daily_pages: Number(f.daily_pages || 0),
      tavily_monthly: Number(f.tavily_monthly || 0),
      blocked_domains: f.blocked_domains || '',
    });
    if (ok) setForm(null);
  };
  return (
    <Card>
      <div className="nb-limits">
        <div className="form-group" style={{ margin: 0 }}>
          <label className="form-label">Pages read a day (max)</label>
          <input className="form-input" type="number" min={0} value={f.daily_pages} onChange={set('daily_pages')} />
          <div className="nb-help">Each changed page costs about $0.0008 (Gemini Flash-Lite). 400 a day ≈ $10 a month at most.</div>
        </div>
        <div className="form-group" style={{ margin: 0 }}>
          <label className="form-label">Tavily searches a month (max)</label>
          <input className="form-input" type="number" min={0} value={f.tavily_monthly} onChange={set('tavily_monthly')} />
          <div className="nb-help">Tavily&apos;s free plan has 1,000 a month. Keep this below that so it stays free.</div>
        </div>
        <div className="form-group wide" style={{ margin: 0 }}>
          <label className="form-label">Never read these sites</label>
          <input className="form-input" placeholder="example.com, another.lk" value={f.blocked_domains} onChange={set('blocked_domains')} />
          <div className="nb-help">Comma-separated. Its pages stop being read and their listings are hidden. Social media is never read anyway.</div>
        </div>
      </div>
      <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 18 }}>
        {form && <button type="button" className="btn btn-ghost btn-sm" onClick={() => setForm(null)}>Cancel</button>}
        <button type="button" className="btn btn-primary btn-sm" disabled={saving || !form} onClick={save}>Save limits</button>
      </div>
    </Card>
  );
}

// ── Page ────────────────────────────────────────────────────────────────────

export default function NearBuzz() {
  const [tab, setTab] = useState('listings');
  const [toast, notify] = useToast();
  const [saving, setSaving] = useState(false);
  const { data: settings, error, refetch } = useApi('/admin/nearbuzz/settings');
  const { data: stats, refetch: refetchStats } = useApi('/admin/nearbuzz/stats');

  if (error) return <PageError error={error} onRetry={refetch} />;
  if (!settings) return <PageLoading />;

  // Every settings change goes through here; true when it saved.
  const save = async (patch, message = 'Saved') => {
    setSaving(true);
    try {
      await apiPut('/admin/nearbuzz/settings', patch);
      refetch();
      refetchStats();
      notify(message);
      return true;
    } catch (e) {
      notify(e.message || 'Could not save', 'error');
      return false;
    } finally {
      setSaving(false);
    }
  };

  const testers = emailList(settings.testers).length;
  const TABS = [
    ['listings', 'Listings', stats ? stats.listings.shown : null],
    ['pages', 'Pages', stats ? Object.values(stats.sources || {}).reduce((a, b) => a + b, 0) : null],
    ['testing', 'Testing', testers],
    ['limits', 'Limits', null],
  ];

  return (
    <div className="nb-page">
      <Header
        settings={settings} stats={stats} saving={saving}
        onMode={(mode) => save({ mode }, mode === 'on' ? 'NearBuzz is on for everyone' : 'NearBuzz is off — testers still see it')}
      />
      <div className="seg nb-tabs">
        {TABS.map(([v, l, n]) => (
          <button key={v} type="button" className={`seg-btn ${tab === v ? 'active' : ''}`} onClick={() => setTab(v)}>
            {l}{n != null && <span className="seg-count">{n}</span>}
          </button>
        ))}
      </div>
      {tab === 'listings' && <Listings notify={notify} onChange={refetchStats} />}
      {tab === 'pages' && <Pages notify={notify} />}
      {tab === 'testing' && <Testing settings={settings} onSave={save} notify={notify} saving={saving} />}
      {tab === 'limits' && <Limits settings={settings} onSave={save} saving={saving} />}
      <Toast toast={toast} />
    </div>
  );
}
