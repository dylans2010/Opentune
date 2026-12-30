import { useEffect, useState } from 'react';
import { invokeFunction } from '../lib/api';
import type { Entitlement, MembershipEvent, Plan, Redemption } from '../types';

interface LookupResult {
  account_id: string;
  entitlements: Entitlement[];
  events: MembershipEvent[];
  redemptions: Redemption[];
}

export default function AccountsPage() {
  const [plans, setPlans] = useState<Plan[]>([]);
  const [accountId, setAccountId] = useState('');
  const [lookup, setLookup] = useState<LookupResult | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [grant, setGrant] = useState({ planId: 'plus', durationDays: '30', lifetime: false, reason: 'Complimentary grant' });

  useEffect(() => {
    void invokeFunction<{ plans: Plan[] }>('pk-admin-manage-plans', { action: 'list' })
      .then((r) => setPlans((r.plans ?? []).filter((p) => !p.is_free)))
      .catch(() => undefined);
  }, []);

  const search = async (id = accountId) => {
    setError(null);
    setNotice(null);
    try {
      const result = await invokeFunction<LookupResult>('pk-admin-license-management', { action: 'account_lookup', accountId: id });
      setLookup(result);
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const grantMembership = async () => {
    if (!accountId.trim()) { setError('Enter an account identifier first.'); return; }
    if (!window.confirm(`Grant ${grant.planId} to ${accountId}?`)) return;
    setError(null);
    try {
      await invokeFunction('pk-admin-license-management', {
        action: 'grant_entitlement',
        accountId: accountId.trim(),
        planId: grant.planId,
        lifetime: grant.lifetime,
        durationDays: grant.lifetime ? undefined : Number(grant.durationDays),
        reason: grant.reason,
      });
      setNotice('Complimentary membership granted.');
      await search(accountId.trim());
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const revoke = async (entitlement: Entitlement) => {
    if (!window.confirm(`Revoke membership ${entitlement.id} for ${entitlement.account_id}?`)) return;
    setError(null);
    try {
      await invokeFunction('pk-revoke-entitlement', { entitlementId: entitlement.id, reason: 'revoked_from_accounts_page' });
      setNotice('Membership revoked.');
      await search(entitlement.account_id);
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const correct = async (entitlement: Entitlement, value: string) => {
    setError(null);
    try {
      await invokeFunction('pk-admin-license-management', {
        action: 'correct_entitlement',
        entitlementId: entitlement.id,
        expiresAt: value === 'lifetime' ? undefined : new Date(value).toISOString(),
        lifetime: value === 'lifetime',
      });
      setNotice('Membership corrected.');
      await search(entitlement.account_id);
    } catch (err) {
      setError((err as Error).message);
    }
  };

  return (
    <div>
      <div className="page-header"><h2>Account Membership</h2></div>
      {error && <div className="error">{error}</div>}
      {notice && <div className="notice">{notice}</div>}

      <section className="card">
        <div className="filters">
          <input className="mono" placeholder="Permanent account identifier (e.g. auth0|…)" value={accountId} onChange={(e) => setAccountId(e.target.value)} />
          <button onClick={() => void search()}>Look Up</button>
        </div>
        <p className="muted small">Accounts are identified by the permanent Auth0 subject from a signed-in Listenify session. Membership belongs to the account, not a device.</p>
      </section>

      {lookup && (
        <>
          <section className="card">
            <h3>Entitlements for <span className="mono">{lookup.account_id}</span></h3>
            {lookup.entitlements.length === 0 ? <p className="muted">This account has no membership records.</p> : (
              <table>
                <thead><tr><th>Plan</th><th>Source</th><th>Activated</th><th>Expires</th><th>Revoked</th><th>Actions</th></tr></thead>
                <tbody>
                  {lookup.entitlements.map((e) => (
                    <tr key={e.id}>
                      <td>{e.plan_id}</td>
                      <td>{e.source}</td>
                      <td>{new Date(e.activated_at).toLocaleString()}</td>
                      <td>{e.is_lifetime ? 'Lifetime' : e.expires_at ? new Date(e.expires_at).toLocaleString() : '—'}</td>
                      <td>{e.revoked_at ? `${new Date(e.revoked_at).toLocaleString()} (${e.revocation_reason ?? ''})` : '—'}</td>
                      <td className="actions">
                        {!e.revoked_at && <button className="danger" onClick={() => void revoke(e)}>Revoke</button>}
                        {!e.revoked_at && (
                          <input
                            type="datetime-local"
                            aria-label="New expiry"
                            onChange={(ev) => { if (ev.target.value) void correct(e, ev.target.value); }}
                          />
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>

          <section className="card form-card">
            <h3>Grant Complimentary Membership</h3>
            <div className="form-grid">
              <label>Plan
                <select value={grant.planId} onChange={(e) => setGrant({ ...grant, planId: e.target.value })}>
                  {plans.map((p) => <option key={p.id} value={p.id}>{p.name} ({p.id})</option>)}
                </select>
              </label>
              <label>Duration (days)<input type="number" min={1} disabled={grant.lifetime} value={grant.durationDays} onChange={(e) => setGrant({ ...grant, durationDays: e.target.value })} /></label>
              <label className="wide">Reason<input value={grant.reason} onChange={(e) => setGrant({ ...grant, reason: e.target.value })} /></label>
              <div className="checks"><label><input type="checkbox" checked={grant.lifetime} onChange={(e) => setGrant({ ...grant, lifetime: e.target.checked })} /> Lifetime</label></div>
            </div>
            <button className="primary" onClick={() => void grantMembership()}>Grant Membership</button>
          </section>

          <section className="card">
            <h3>Redemptions</h3>
            {lookup.redemptions.length === 0 ? <p className="muted">No redemption history.</p> : (
              <table>
                <thead><tr><th>Plan</th><th>Masked Key</th><th>Redeemed</th></tr></thead>
                <tbody>
                  {lookup.redemptions.map((r) => (
                    <tr key={r.id}><td>{r.plan_id}</td><td className="mono">{r.masked_key}</td><td>{new Date(r.redeemed_at).toLocaleString()}</td></tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>

          <section className="card">
            <h3>Membership Events</h3>
            {lookup.events.length === 0 ? <p className="muted">No events.</p> : (
              <table>
                <thead><tr><th>When</th><th>Type</th><th>Entitlement</th><th>Actor</th></tr></thead>
                <tbody>
                  {lookup.events.map((ev) => (
                    <tr key={ev.id}>
                      <td>{new Date(ev.created_at).toLocaleString()}</td>
                      <td>{ev.event_type}</td>
                      <td className="mono">{ev.entitlement_id ?? '—'}</td>
                      <td className="mono">{ev.actor ?? '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
        </>
      )}
    </div>
  );
}
