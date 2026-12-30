import { useCallback, useEffect, useMemo, useState } from 'react';
import { invokeFunction } from '../lib/api';

interface PatreonConfig {
  campaign_id: string;
  creator_url: string;
}

interface EditableMapping {
  tier_id: string;
  plan_id: string;
  precedence: number;
  is_enabled: boolean;
}

interface MappingRow extends EditableMapping {
  id?: string;
  campaign_id?: string;
}

interface PlanOption {
  id: string;
  name: string;
  is_enabled: boolean;
}

interface WebhookEvent {
  id: number;
  event_type: string;
  campaign_id: string | null;
  patreon_user_id: string | null;
  processing_status: string;
  attempts: number;
  last_error_code: string | null;
  received_at: string;
  processed_at: string | null;
}

interface OverviewResponse {
  ok: boolean;
  config: PatreonConfig;
  environment: Record<string, boolean>;
  configuration_ready: boolean;
  tier_mappings: MappingRow[];
  plans: PlanOption[];
  health: {
    links: { total: number; by_status: Record<string, number>; other_campaign: number };
    memberships: { total: number; by_verification_status: Record<string, number>; last_verified_at: string | null };
    webhooks: {
      total: number;
      last_24h: number;
      by_status: Record<string, number>;
      last_received_at: string | null;
      last_processed_at: string | null;
    };
  };
  recent_webhooks: WebhookEvent[];
}

interface PreviewResult {
  campaign_id: string;
  verified_members: number;
  would_verify: number;
  would_change: number;
  would_revoke: number;
  unaffected: number;
  by_plan: Record<string, number>;
  sample_changes: Array<{ account_id: string; previous_plan_id: string | null; next_plan_id: string | null }>;
  note: string;
}

interface LinkedMembership {
  id: string;
  account_id: string;
  patreon_user_id: string;
  campaign_id: string;
  connection_status: string;
  linked_at: string;
  last_verified_at: string | null;
  last_verification_status: string | null;
  last_verification_error: string | null;
  membership: {
    patron_status: string | null;
    verification_status: string | null;
    verification_error: string | null;
    mapped_plan_id: string | null;
    entitled_tier_ids: string[] | null;
    next_charge_date: string | null;
    last_charge_date: string | null;
    verified_at: string | null;
    updated_at: string | null;
  } | null;
}

interface LinkedResponse {
  ok: boolean;
  total: number;
  memberships: LinkedMembership[];
}

interface ReconcileResponse {
  ok: boolean;
  account_id: string;
  result: {
    status: string;
    plan_id: string | null;
    entitled_tier_ids: string[];
    entitlement_action: string | null;
    transient: boolean;
    error_code: string | null;
  };
}

const EMPTY_CONFIG: PatreonConfig = { campaign_id: '', creator_url: '' };
const PAGE_SIZE = 25;

function validateForm(campaignId: string, creatorUrl: string, mappings: EditableMapping[]): string | null {
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(campaignId.trim())) {
    return 'Campaign ID must be 1–64 letters, digits, - or _.';
  }
  if (!creatorUrl.trim()) return 'Creator URL is required.';
  let url: URL;
  try {
    url = new URL(creatorUrl.trim());
  } catch {
    return 'Creator URL is not a valid URL.';
  }
  if (url.protocol !== 'https:') return 'Creator URL must use HTTPS.';
  if (url.username || url.password) return 'Creator URL must not contain credentials.';
  const host = url.hostname.toLowerCase();
  if (host !== 'patreon.com' && host !== 'www.patreon.com') return 'Creator URL must point to patreon.com.';
  if (!url.pathname || url.pathname === '/') return 'Creator URL must point to a creator page.';
  const seen = new Set<string>();
  for (const mapping of mappings) {
    const tierId = mapping.tier_id.trim();
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(tierId)) return 'Each tier mapping needs a valid tier ID (letters, digits, - or _).';
    if (!/^[a-z0-9_-]{2,64}$/.test(mapping.plan_id)) return `Tier ${tierId || '(empty)'} needs a plan.`;
    if (!Number.isInteger(mapping.precedence) || mapping.precedence < 0 || mapping.precedence > 100000) {
      return 'Tier precedence must be an integer between 0 and 100000.';
    }
    if (seen.has(tierId)) return `Tier ${tierId} is mapped more than once.`;
    seen.add(tierId);
  }
  return null;
}

function formatDate(value: string | null | undefined): string {
  if (!value) return '—';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? value : date.toLocaleString();
}

function statusEntries(map: Record<string, number> | undefined): Array<[string, number]> {
  return Object.entries(map ?? {}).sort((a, b) => a[0].localeCompare(b[0]));
}

export default function PatreonPage() {
  const [overview, setOverview] = useState<OverviewResponse | null>(null);
  const [campaignId, setCampaignId] = useState('');
  const [creatorUrl, setCreatorUrl] = useState('');
  const [mappings, setMappings] = useState<EditableMapping[]>([]);
  const [preview, setPreview] = useState<PreviewResult | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);

  const [linked, setLinked] = useState<LinkedMembership[]>([]);
  const [linkedTotal, setLinkedTotal] = useState(0);
  const [linkedOffset, setLinkedOffset] = useState(0);
  const [search, setSearch] = useState('');
  const [linkedError, setLinkedError] = useState<string | null>(null);

  const planNames = useMemo(() => {
    const map: Record<string, string> = {};
    for (const plan of overview?.plans ?? []) map[plan.id] = plan.name;
    return map;
  }, [overview]);

  const loadOverview = useCallback(async () => {
    setError(null);
    try {
      const data = await invokeFunction<OverviewResponse>('pk-admin-patreon', { action: 'overview' });
      setOverview(data);
      const config = data.config ?? EMPTY_CONFIG;
      setCampaignId(config.campaign_id ?? '');
      setCreatorUrl(config.creator_url ?? '');
      setMappings(
        (data.tier_mappings ?? [])
          .filter((m) => m.campaign_id === undefined || m.campaign_id === config.campaign_id)
          .map((m) => ({
            tier_id: m.tier_id,
            plan_id: m.plan_id,
            precedence: Number(m.precedence ?? 100),
            is_enabled: m.is_enabled !== false,
          })),
      );
    } catch (err) {
      setError((err as Error).message);
    }
  }, []);

  const loadLinked = useCallback(async (offset: number, term: string) => {
    setLinkedError(null);
    try {
      const data = await invokeFunction<LinkedResponse>('pk-admin-patreon', {
        action: 'linked_memberships',
        limit: PAGE_SIZE,
        offset,
        search: term.trim(),
      });
      setLinked(data.memberships ?? []);
      setLinkedTotal(data.total ?? 0);
      setLinkedOffset(offset);
    } catch (err) {
      setLinkedError((err as Error).message);
    }
  }, []);

  useEffect(() => {
    void loadOverview();
    void loadLinked(0, '');
  }, [loadOverview, loadLinked]);

  const editConfig = (next: PatreonConfig) => {
    setCampaignId(next.campaign_id);
    setCreatorUrl(next.creator_url);
    setPreview(null);
    setNotice(null);
  };

  const editMappings = (next: EditableMapping[]) => {
    setMappings(next);
    setPreview(null);
    setNotice(null);
  };

  const otherCampaignMappings = useMemo(() => {
    if (!overview) return 0;
    const current = (overview.config.campaign_id ?? '').trim();
    return (overview.tier_mappings ?? []).filter((m) => m.campaign_id && m.campaign_id !== current).length;
  }, [overview]);

  const runPreview = async () => {
    setError(null);
    setNotice(null);
    const validation = validateForm(campaignId, creatorUrl, mappings);
    if (validation) { setError(validation); return; }
    setBusy('preview');
    try {
      const data = await invokeFunction<{ ok: boolean; preview: PreviewResult }>('pk-admin-patreon', {
        action: 'preview_impact',
        config: { campaign_id: campaignId.trim(), creator_url: creatorUrl.trim() },
        mappings,
      });
      setPreview(data.preview);
    } catch (err) {
      setError((err as Error).message);
      setPreview(null);
    } finally {
      setBusy(null);
    }
  };

  const confirmSave = async () => {
    if (!preview) return;
    setError(null);
    setNotice(null);
    const validation = validateForm(campaignId, creatorUrl, mappings);
    if (validation) { setError(validation); return; }
    const summary = `Save Patreon configuration for campaign ${campaignId.trim()}?\n\n`
      + `Verified members checked: ${preview.verified_members}\n`
      + `Would verify: ${preview.would_verify}\n`
      + `Would change plan: ${preview.would_change}\n`
      + `Would revoke Patreon plan: ${preview.would_revoke}\n\n`
      + 'Existing entitlements are not changed until each membership is reconciled.';
    if (!window.confirm(summary)) return;
    setBusy('save');
    try {
      await invokeFunction('pk-admin-patreon', {
        action: 'update_config',
        config: { campaign_id: campaignId.trim(), creator_url: creatorUrl.trim() },
        mappings,
      });
      setNotice('Patreon configuration saved and audited. Entitlements change only after reconciliation.');
      setPreview(null);
      await loadOverview();
      await loadLinked(linkedOffset, search);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(null);
    }
  };

  const reconcileAccount = async (accountId: string) => {
    setError(null);
    setNotice(null);
    setBusy(`reconcile:${accountId}`);
    try {
      const data = await invokeFunction<ReconcileResponse>('pk-admin-patreon', {
        action: 'reconcile_account',
        accountId,
      });
      const action = data.result.entitlement_action ? ` Entitlement: ${data.result.entitlement_action}.` : '';
      setNotice(`Reconciled ${accountId}: ${data.result.status}.${action} Entitlement: ${data.result.entitlement_action ?? 'unchanged'}.`);
      await loadOverview();
      await loadLinked(linkedOffset, search);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(null);
    }
  };

  const updateMapping = (index: number, patch: Partial<EditableMapping>) => {
    editMappings(mappings.map((m, i) => (i === index ? { ...m, ...patch } : m)));
  };

  return (
    <div>
      <div className="page-header">
        <h2>Patreon</h2>
        <div className="row">
          <button onClick={() => { void loadOverview(); void loadLinked(linkedOffset, search); }}>Refresh</button>
        </div>
      </div>
      {error && <div className="error">{error}</div>}
      {notice && <div className="notice">{notice}</div>}

      {!overview ? (
        <section className="card"><p className="muted">Loading Patreon configuration…</p></section>
      ) : (
        <>
          <section className="card">
            <h3>Configuration and health</h3>
            <div className="kv">
              <div><span>Configuration ready</span><strong>{overview.configuration_ready ? 'Yes' : 'No'}</strong></div>
              <div><span>Campaign ID</span><strong className="mono">{overview.config.campaign_id || 'Not set'}</strong></div>
              <div><span>Creator URL</span><strong>{overview.config.creator_url || 'Not set'}</strong></div>
              <div><span>Linked accounts</span><strong>{overview.health.links.total}</strong></div>
              <div><span>Other-campaign links</span><strong>{overview.health.links.other_campaign}</strong></div>
              <div><span>Last verification</span><strong>{formatDate(overview.health.memberships.last_verified_at)}</strong></div>
              <div><span>Webhooks (24h / total)</span><strong>{overview.health.webhooks.last_24h} / {overview.health.webhooks.total}</strong></div>
              <div><span>Last webhook</span><strong>{formatDate(overview.health.webhooks.last_received_at)}</strong></div>
            </div>
            <h4>Server environment (presence only — values are never shown)</h4>
            <div className="row">
              {Object.entries(overview.environment).map(([key, present]) => (
                <span key={key} className="badge" style={{ color: present ? 'var(--ok)' : 'var(--danger)' }}>
                  {key}: {present ? 'present' : 'missing'}
                </span>
              ))}
            </div>
            <h4>Connection and membership states</h4>
            <div className="row">
              {statusEntries(overview.health.links.by_status).map(([key, count]) => (
                <span key={key} className="badge">links · {key}: {count}</span>
              ))}
              {statusEntries(overview.health.memberships.by_verification_status).map(([key, count]) => (
                <span key={key} className="badge">membership · {key}: {count}</span>
              ))}
              {statusEntries(overview.health.webhooks.by_status).map(([key, count]) => (
                <span key={key} className="badge">webhook · {key}: {count}</span>
              ))}
            </div>
            {!overview.configuration_ready && (
              <p className="muted small">Patreon linking stays inactive until all four server secrets are set, a campaign ID and creator URL are saved, and at least one tier mapping is enabled.</p>
            )}
          </section>

          <section className="card form-card">
            <h3>Campaign and tier mapping</h3>
            <p className="muted small">Set the campaign ID and creator URL from Patreon. Map each Patreon tier ID to a Listenify plan. Only active patrons with an enabled mapped tier get a plan. Precedence is ascending; ties use plan ID then tier ID.</p>
            {otherCampaignMappings > 0 && (
              <div className="error">There are {otherCampaignMappings} tier mapping row(s) for a different campaign. Saving replaces all tier mappings with this campaign's rows.</div>
            )}
            <div className="form-grid">
              <label>Campaign ID<input value={campaignId} onChange={(e) => editConfig({ campaign_id: e.target.value, creator_url: creatorUrl })} placeholder="1234567" /></label>
              <label>Creator URL<input value={creatorUrl} onChange={(e) => editConfig({ campaign_id: campaignId, creator_url: e.target.value })} placeholder="https://www.patreon.com/creator" /></label>
            </div>

            <h4>Tier mappings</h4>
            {mappings.length === 0 && <p className="muted small">No tier mappings yet. Patreon members stay on the free plan until a tier is mapped.</p>}
            {mappings.length > 0 && (
              <table>
                <thead>
                  <tr><th>Tier ID</th><th>Listenify plan</th><th>Precedence</th><th>Enabled</th><th></th></tr>
                </thead>
                <tbody>
                  {mappings.map((mapping, index) => (
                    <tr key={`${index}-${mapping.tier_id}`}>
                      <td><input value={mapping.tier_id} onChange={(e) => updateMapping(index, { tier_id: e.target.value })} placeholder="tier-id" /></td>
                      <td>
                        <select value={mapping.plan_id} onChange={(e) => updateMapping(index, { plan_id: e.target.value })}>
                          <option value="">Choose plan…</option>
                          {overview.plans.filter((p) => p.is_enabled).map((plan) => (
                            <option key={plan.id} value={plan.id}>{plan.name} ({plan.id})</option>
                          ))}
                        </select>
                      </td>
                      <td><input type="number" value={mapping.precedence} onChange={(e) => updateMapping(index, { precedence: Number(e.target.value) })} /></td>
                      <td><input type="checkbox" style={{ width: 'auto' }} checked={mapping.is_enabled} onChange={(e) => updateMapping(index, { is_enabled: e.target.checked })} /></td>
                      <td><button className="danger" onClick={() => editMappings(mappings.filter((_, i) => i !== index))}>Remove</button></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
            <div className="row">
              <button onClick={() => editMappings([...mappings, { tier_id: '', plan_id: '', precedence: 100, is_enabled: true }])}>Add Tier Mapping</button>
              <button onClick={() => void runPreview()} disabled={busy !== null}>{busy === 'preview' ? 'Checking impact…' : 'Preview Impact'}</button>
              {preview && (
                <button className="primary" onClick={() => void confirmSave()} disabled={busy !== null}>
                  {busy === 'save' ? 'Saving…' : 'Confirm and Save Configuration'}
                </button>
              )}
            </div>

            {preview && (
              <div className="card" style={{ background: 'var(--bg)' }}>
                <h4>Impact preview (last verified snapshot)</h4>
                <div className="kv">
                  <div><span>Verified members in campaign</span><strong>{preview.verified_members}</strong></div>
                  <div><span>Would verify</span><strong>{preview.would_verify}</strong></div>
                  <div><span>Would change plan</span><strong>{preview.would_change}</strong></div>
                  <div><span>Would revoke Patreon plan</span><strong>{preview.would_revoke}</strong></div>
                  <div><span>Unaffected</span><strong>{preview.unaffected}</strong></div>
                </div>
                <div className="row">
                  {Object.entries(preview.by_plan).map(([planId, count]) => (
                    <span key={planId} className="badge">{planNames[planId] ?? planId}: {count}</span>
                  ))}
                </div>
                {preview.sample_changes.length > 0 && (
                  <>
                    <h4>Sample changes</h4>
                    <table>
                      <thead><tr><th>Account</th><th>Current plan</th><th>Next plan</th></tr></thead>
                      <tbody>
                        {preview.sample_changes.map((change) => (
                          <tr key={change.account_id}>
                            <td className="mono">{change.account_id}</td>
                            <td>{change.previous_plan_id ?? '—'}</td>
                            <td>{change.next_plan_id ?? 'None (Patreon plan revoked)'}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </>
                )}
                <p className="muted small">{preview.note}</p>
              </div>
            )}
          </section>

          <section className="card">
            <div className="page-header">
              <h3>Linked memberships</h3>
              <div className="row">
                <input
                  style={{ width: 260 }}
                  placeholder="Search account or Patreon user ID"
                  value={search}
                  onChange={(e) => setSearch(e.target.value)}
                  onKeyDown={(e) => { if (e.key === 'Enter') void loadLinked(0, search); }}
                />
                <button onClick={() => void loadLinked(0, search)}>Search</button>
              </div>
            </div>
            <p className="muted small">Only Listenify accounts linked to Patreon are listed. Patreon members who never linked a Listenify account are not stored or shown.</p>
            {linkedError && <div className="error">{linkedError}</div>}
            <table>
              <thead>
                <tr><th>Account</th><th>Patreon user</th><th>Connection</th><th>Membership</th><th>Plan</th><th>Patron status</th><th>Last verified</th><th></th></tr>
              </thead>
              <tbody>
                {linked.map((row) => (
                  <tr key={row.id}>
                    <td className="mono">{row.account_id}</td>
                    <td className="mono">{row.patreon_user_id}</td>
                    <td>{row.connection_status}</td>
                    <td>
                      {row.membership?.verification_status ?? row.last_verification_status ?? 'pending'}
                      {row.membership?.verification_error && <div className="muted small">{row.membership.verification_error}</div>}
                    </td>
                    <td>{row.membership?.mapped_plan_id ? (planNames[row.membership.mapped_plan_id] ?? row.membership.mapped_plan_id) : '—'}</td>
                    <td>{row.membership?.patron_status ?? '—'}</td>
                    <td>{formatDate(row.membership?.verified_at ?? row.last_verified_at)}</td>
                    <td>
                      <button
                        disabled={busy !== null}
                        onClick={() => void reconcileAccount(row.account_id)}
                      >
                        {busy === `reconcile:${row.account_id}` ? 'Reconciling…' : 'Reconcile'}
                      </button>
                    </td>
                  </tr>
                ))}
                {linked.length === 0 && (
                  <tr><td colSpan={8} className="muted">No linked memberships found.</td></tr>
                )}
              </tbody>
            </table>
            <div className="row" style={{ marginTop: 12 }}>
              <button disabled={linkedOffset === 0} onClick={() => void loadLinked(Math.max(0, linkedOffset - PAGE_SIZE), search)}>Previous</button>
              <span className="muted small">
                {linkedTotal === 0 ? '0' : `${linkedOffset + 1}–${Math.min(linkedOffset + PAGE_SIZE, linkedTotal)}`} of {linkedTotal}
              </span>
              <button disabled={linkedOffset + PAGE_SIZE >= linkedTotal} onClick={() => void loadLinked(linkedOffset + PAGE_SIZE, search)}>Next</button>
            </div>
          </section>

          <section className="card">
            <h3>Recent webhook deliveries</h3>
            <table>
              <thead>
                <tr><th>Received</th><th>Event</th><th>Patreon user</th><th>Status</th><th>Attempts</th><th>Last error</th><th>Processed</th></tr>
              </thead>
              <tbody>
                {overview.recent_webhooks.map((event) => (
                  <tr key={event.id}>
                    <td>{formatDate(event.received_at)}</td>
                    <td className="mono">{event.event_type}</td>
                    <td className="mono">{event.patreon_user_id ?? '—'}</td>
                    <td>{event.processing_status}</td>
                    <td>{event.attempts}</td>
                    <td>{event.last_error_code ?? '—'}</td>
                    <td>{formatDate(event.processed_at)}</td>
                  </tr>
                ))}
                {overview.recent_webhooks.length === 0 && (
                  <tr><td colSpan={7} className="muted">No webhook deliveries recorded yet.</td></tr>
                )}
              </tbody>
            </table>
          </section>
        </>
      )}
    </div>
  );
}
