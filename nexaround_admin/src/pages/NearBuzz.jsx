import { useEffect, useState } from 'react';
import { useApi, apiPost, apiPut } from '../api';
import { ExternalLinkIcon, RefreshIcon } from '../components/Icons';
import { Badge, Card, EmptyState, Modal, PageError, PageLoading, SearchBar, Toast } from '../components/Kit';
import { useToast } from '../hooks';

// NearBuzz: events and food offers near the explorer, read from public web
// pages (backend app/services/nearbuzz). The switch and the caps keep it
// inside free tiers; Listings lets the team hide a wrong item; Pages are the
// web pages it reads (add one by hand, or stop reading a site).

const MODES = [
  { value: 'off', label: 'Off' },
  { value: 'test', label: 'Test accounts' },
  { value: 'on', label: 'Everyone' },
];
const TZ = 'Asia/Colombo';

const fmtDay = (d) => (d ? new Date(`${d}T00:00:00`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }) : '');
const fmtWhen = (v) => (v
  ? new Date(v).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', timeZone: TZ })
  : '—');
const host = (u) => { try { return new URL(u).hostname.replace(/^www\./, ''); } catch { return u; } };
const dates = (x) => (x.end_date && x.end_date !== x.start_date
  ? `${fmtDay(x.start_date) || '…'} – ${fmtDay(x.end_date)}` : fmtDay(x.start_date));

function SwitchCard({ notify }) {
  const { data, error, refetch } = useApi('/admin/nearbuzz/settings');
  const { data: stats, refetch: refetchStats } = useApi('/admin/nearbuzz/stats');
  const [edits, setEdits] = useState(null);
  const [saved, setSaved] = useState(null);
  const [saving, setSaving] = useState(false);
  const form = edits || saved || data;
  const setForm = setEdits;

  if (error) return <PageError error={error} onRetry={refetch} />;
  if (!form) return <PageLoading />;

  const save = async (patch) => {
    setSaving(true);
    try {
      const res = await apiPut('/admin/nearbuzz/settings', patch);
      setSaved(res);
      setEdits(null);
      refetchStats();
      notify('Saved');
    } catch (e) {
      notify(e.message || 'Could not save', 'error');
    } finally {
      setSaving(false);
    }
  };

  const capRow = (label, used, cap, note) => (
    <div style={{ minWidth: 150 }}>
      <div style={{ fontSize: 11, color: 'var(--text-secondary)', fontWeight: 700, textTransform: 'uppercase', letterSpacing: 0.6 }}>{label}</div>
      <div style={{ fontSize: 20, fontWeight: 800 }}>{used ?? '—'}<span style={{ fontSize: 13, color: 'var(--text-secondary)', fontWeight: 600 }}> / {cap}</span></div>
      <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>{note}</div>
    </div>
  );

  return (
    <Card
      title="NearBuzz"
      action={(
        <div className="seg">
          {MODES.map((m) => (
            <button
              key={m.value} type="button" disabled={saving}
              className={`seg-btn ${form.mode === m.value ? 'active' : ''}`}
              onClick={() => form.mode !== m.value && save({ mode: m.value })}
            >{m.label}</button>
          ))}
        </div>
      )}
    >
      <p style={{ marginTop: 0, fontSize: 13, color: 'var(--text-secondary)' }}>
        Events and food offers within 20 km for the next 5 days, read from public web pages. Shown as a
        pop-up on Home and one morning push a day. <b>Test accounts</b> are the emails under
        Payments &amp; Plans › Testing.
        {!form.tavily_key_set && <> <Badge tone="red">Tavily key missing — add it in Settings</Badge></>}
      </p>
      {stats && (
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 28, margin: '8px 0 18px' }}>
          {capRow('Pages read today', stats.pages_read_today, stats.pages_cap, 'Gemini Flash-Lite, ~$0.0008 each')}
          {capRow('Tavily this month', stats.tavily_this_month, stats.tavily_cap, 'Free plan: 1,000 a month')}
          {capRow('Map lookups today', stats.geocodes_today, stats.geocodes_cap, 'Geoapify free tier')}
          <div style={{ minWidth: 150 }}>
            <div style={{ fontSize: 11, color: 'var(--text-secondary)', fontWeight: 700, textTransform: 'uppercase', letterSpacing: 0.6 }}>Coming up</div>
            <div style={{ fontSize: 20, fontWeight: 800 }}>{stats.listings.upcoming_events} <span style={{ fontSize: 13, color: 'var(--text-secondary)', fontWeight: 600 }}>events</span> · {stats.listings.upcoming_offers} <span style={{ fontSize: 13, color: 'var(--text-secondary)', fontWeight: 600 }}>offers</span></div>
            <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>{stats.areas_active_14d} active areas · {stats.explorers_7d ?? 0} explorers this week</div>
          </div>
        </div>
      )}
      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 16, alignItems: 'flex-end' }}>
        <div className="form-group" style={{ margin: 0 }}>
          <label className="form-label">Pages read a day (max)</label>
          <input
            className="form-input" type="number" min={0} style={{ width: 140 }}
            value={form.daily_pages} onChange={(e) => setForm({ ...form, daily_pages: e.target.value })}
          />
        </div>
        <div className="form-group" style={{ margin: 0 }}>
          <label className="form-label">Tavily searches a month (max)</label>
          <input
            className="form-input" type="number" min={0} style={{ width: 140 }}
            value={form.tavily_monthly} onChange={(e) => setForm({ ...form, tavily_monthly: e.target.value })}
          />
        </div>
        <div className="form-group" style={{ margin: 0, flex: 1, minWidth: 240 }}>
          <label className="form-label">Never read these sites (comma-separated)</label>
          <input
            className="form-input" placeholder="example.com, another.lk"
            value={form.blocked_domains} onChange={(e) => setForm({ ...form, blocked_domains: e.target.value })}
          />
        </div>
        <button
          type="button" className="btn btn-primary btn-sm" disabled={saving}
          onClick={() => save({
            daily_pages: Number(form.daily_pages || 0),
            tavily_monthly: Number(form.tavily_monthly || 0),
            blocked_domains: form.blocked_domains || '',
          })}
        >Save limits</button>
      </div>
    </Card>
  );
}

function Listings({ notify }) {
  const [show, setShow] = useState('upcoming');
  const [kind, setKind] = useState('');
  const [search, setSearch] = useState('');
  const [query, setQuery] = useState('');
  const [page, setPage] = useState(1);
  useEffect(() => {
    const t = setTimeout(() => { setQuery(search.trim()); setPage(1); }, 300);
    return () => clearTimeout(t);
  }, [search]);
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
    } catch (e) { notify(e.message || 'Could not save', 'error'); }
  };

  return (
    <Card
      title={`Listings${data ? ` · ${data.total}` : ''}`}
      action={(
        <div style={{ display: 'flex', gap: 10, alignItems: 'center', flexWrap: 'wrap' }}>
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
          <SearchBar value={search} onChange={setSearch} placeholder="Title, town, venue or site" style={{ minWidth: 220 }} />
          <button type="button" className="btn btn-ghost btn-sm" onClick={refetch} title="Refresh"><RefreshIcon size={14} /></button>
        </div>
      )}
    >
      {error && <PageError error={error} onRetry={refetch} />}
      {!error && data && !items.length && <EmptyState title="Nothing here yet">Listings appear once explorers open the app in an area and its pages are read.</EmptyState>}
      {!!items.length && (
        <div className="table-wrap">
          <table>
            <thead>
              <tr><th>What</th><th>When</th><th>Where</th><th>Price / offer</th><th>From</th><th></th></tr>
            </thead>
            <tbody>
              {items.map((x) => (
                <tr key={x.id} style={x.hidden ? { opacity: 0.5 } : undefined}>
                  <td style={{ maxWidth: 320 }}>
                    <div style={{ fontWeight: 700 }}>{x.title}</div>
                    <div style={{ marginTop: 4, display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                      <Badge tone={x.kind === 'event' ? 'blue' : 'yellow'}>{x.kind === 'event' ? 'Event' : 'Offer'}</Badge>
                      <Badge tone={x.verified_by === 'markup' ? 'green' : 'ghost'} title={x.evidence || ''}>
                        {x.verified_by === 'markup' ? 'Page markup' : 'Read from page'}
                      </Badge>
                    </div>
                    {x.evidence && <div style={{ fontSize: 11.5, color: 'var(--text-secondary)', marginTop: 4 }}>“{x.evidence}”</div>}
                  </td>
                  <td style={{ whiteSpace: 'nowrap' }}>{dates(x)}{x.times ? <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>{x.times}</div> : null}</td>
                  <td style={{ maxWidth: 220 }}>
                    {x.chain_brand ? <>All {x.chain_brand} outlets</> : <>{x.venue || '—'}</>}
                    <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>
                      {[x.town, x.country].filter(Boolean).join(', ')}{x.place_precision === 'town' && x.town ? ' (town centre)' : ''}
                    </div>
                  </td>
                  <td style={{ maxWidth: 200 }}>
                    {x.discount_percent ? <b>{x.discount_percent}% off </b> : null}{x.price_text || (x.discount_percent ? '' : '—')}
                    {x.coupon_code && <div><Badge tone="green">Code {x.coupon_code}</Badge></div>}
                  </td>
                  <td style={{ whiteSpace: 'nowrap' }}>
                    <a href={x.source_url} target="_blank" rel="noreferrer" style={{ display: 'inline-flex', gap: 4, alignItems: 'center' }}>
                      {host(x.source_url)} <ExternalLinkIcon size={12} />
                    </a>
                    <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>Checked {fmtWhen(x.checked_at)}</div>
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
      {pages > 1 && (
        <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end', alignItems: 'center', marginTop: 12 }}>
          <button type="button" className="btn btn-ghost btn-sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</button>
          <span style={{ fontSize: 12.5 }}>Page {page} of {pages}</span>
          <button type="button" className="btn btn-ghost btn-sm" disabled={page >= pages} onClick={() => setPage(page + 1)}>Next</button>
        </div>
      )}
    </Card>
  );
}

const STATUS_TONE = { active: 'green', blocked: 'red', dead: 'yellow' };

function Sources({ notify }) {
  const [status, setStatus] = useState('');
  const [search, setSearch] = useState('');
  const [query, setQuery] = useState('');
  const [page, setPage] = useState(1);
  const [adding, setAdding] = useState(false);
  const [busy, setBusy] = useState(null);
  useEffect(() => {
    const t = setTimeout(() => { setQuery(search.trim()); setPage(1); }, 300);
    return () => clearTimeout(t);
  }, [search]);
  const { data, error, refetch } = useApi(
    `/admin/nearbuzz/sources?page=${page}${status ? `&status=${status}` : ''}${query ? `&q=${encodeURIComponent(query)}` : ''}`,
  );
  const items = data?.items || [];
  const pages = Math.max(1, Math.ceil((data?.total || 0) / 50));

  const setSourceStatus = async (s, next) => {
    try {
      await apiPost(`/admin/nearbuzz/sources/${s.id}/status`, { status: next });
      notify(next === 'blocked' ? 'This page will not be read; its listings are hidden' : 'Page will be read again');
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
    <Card
      title={`Pages read${data ? ` · ${data.total}` : ''}`}
      action={(
        <div style={{ display: 'flex', gap: 10, alignItems: 'center', flexWrap: 'wrap' }}>
          <div className="seg">
            {[['', 'All'], ['active', 'Active'], ['blocked', 'Blocked'], ['dead', 'Not working']].map(([v, l]) => (
              <button key={v || 'all'} type="button" className={`seg-btn ${status === v ? 'active' : ''}`} onClick={() => { setStatus(v); setPage(1); }}>{l}</button>
            ))}
          </div>
          <SearchBar value={search} onChange={setSearch} placeholder="Web address" style={{ minWidth: 200 }} />
          <button type="button" className="btn btn-primary btn-sm" onClick={() => setAdding(true)}>Add a page</button>
        </div>
      )}
    >
      {error && <PageError error={error} onRetry={refetch} />}
      {!error && data && !items.length && <EmptyState title="No pages yet">Pages are found automatically for each area explorers are in, or add one by hand.</EmptyState>}
      {!!items.length && (
        <div className="table-wrap">
          <table>
            <thead><tr><th>Page</th><th>Found by</th><th>Status</th><th>Listings</th><th>Last read</th><th></th></tr></thead>
            <tbody>
              {items.map((s) => (
                <tr key={s.id}>
                  <td style={{ maxWidth: 380, wordBreak: 'break-all' }}>
                    <a href={s.url} target="_blank" rel="noreferrer">{s.url.replace(/^https?:\/\/(www\.)?/, '').slice(0, 90)}</a>
                    <div style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>{s.kind === 'offer' ? 'Food offers' : 'Events'}{s.country ? ` · ${s.country}` : ''}</div>
                  </td>
                  <td>{{ tavily: 'Search', follow: 'Linked from a list', admin: 'Added by hand' }[s.found_by] || s.found_by}</td>
                  <td>
                    <Badge tone={STATUS_TONE[s.status]}>{{ active: 'Active', blocked: 'Blocked', dead: 'Not working' }[s.status]}</Badge>
                    {s.last_error && <div style={{ fontSize: 11.5, color: 'var(--text-secondary)', marginTop: 3 }}>{s.last_error}</div>}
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
      {pages > 1 && (
        <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end', alignItems: 'center', marginTop: 12 }}>
          <button type="button" className="btn btn-ghost btn-sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</button>
          <span style={{ fontSize: 12.5 }}>Page {page} of {pages}</span>
          <button type="button" className="btn btn-ghost btn-sm" disabled={page >= pages} onClick={() => setPage(page + 1)}>Next</button>
        </div>
      )}
      {adding && <AddSource onClose={() => setAdding(false)} onAdded={() => { setAdding(false); refetch(); notify('Added — it is read within a few minutes, or press Read now'); }} />}
    </Card>
  );
}

function AddSource({ onClose, onAdded }) {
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
          A public page that lists events or food offers, e.g. a venue&apos;s “What&apos;s on” page or a
          restaurant&apos;s offers page. Social media pages can&apos;t be read.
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

export default function NearBuzz() {
  const [tab, setTab] = useState('listings');
  const [toast, notify] = useToast();
  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
      <SwitchCard notify={notify} />
      <div className="seg" style={{ alignSelf: 'flex-start' }}>
        <button type="button" className={`seg-btn ${tab === 'listings' ? 'active' : ''}`} onClick={() => setTab('listings')}>Listings</button>
        <button type="button" className={`seg-btn ${tab === 'sources' ? 'active' : ''}`} onClick={() => setTab('sources')}>Pages read</button>
      </div>
      {tab === 'listings' ? <Listings notify={notify} /> : <Sources notify={notify} />}
      <Toast toast={toast} />
    </div>
  );
}
