import { useCallback, useEffect, useState } from 'react';
import { invokeFunction } from '../lib/api';
import type { LicenseKey, Plan, Redemption } from '../types';

export default function LicensesPage() {
  const [plans, setPlans] = useState<Plan[]>([]);
  const [keys, setKeys] = useState<LicenseKey[]>([]);
  const [total, setTotal] = useState(0);
  const [filters, setFilters] = useState({ search: '', status: '', planId: '' });
  const [detail, setDetail] = useState<{ key: LicenseKey; redemptions: Redemption[] } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const result = await invokeFunction<{ keys: LicenseKey[]; total: number }>('pk-admin-license-management', {
        action: 'list',
        search: filters.search || undefined,
        status: filters.status || undefined,
        planId: filters.planId || undefined,
        limit: 100,
      });
      setKeys(result.keys ?? []);
      setTotal(result.total ?? 0);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setLoading(false);
    }
  }, [filters]);

  useEffect(() => {
    void invokeFunction<{ plans: Plan[] }>('pk-admin-manage-plans', { action: 'list' })
      .then((r) => setPlans(r.plans ?? []))
      .catch(() => undefined);
  }, []);

  useEffect(() => { void load(); }, [load]);

  const openDetail = async (keyId: string) => {
    setError(null);
    try {
      const result = await invokeFunction<{ key: LicenseKey; redemptions: Redemption[] }>('pk-admin-license-management', {
        action: 'key_detail', keyId,
      });
      setDetail(result);
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const setKeyState = async (keyId: string, action: 'disable' | 'enable') => {
    setError(null);
    try {
      await invokeFunction('pk-admin-license-management', { action, keyId });
      setNotice(`Key ${action}d.`);
      await load();
      if (detail?.key.id === keyId) await openDetail(keyId);
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const revokeKey = async (keyId: string) => {
    if (!window.confirm('Revoke this activation key? It can no longer be redeemed. Already granted memberships are NOT revoked by this action.')) return;
    setError(null);
    try {
      await invokeFunction('pk-revoke-key', { keyId, reason: 'revoked_from_admin_console' });
      setNotice('Key revoked. Existing memberships were not changed.');
      await load();
      if (detail?.key.id === keyId) await openDetail(keyId);
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const revokeEntitlement = async (entitlementId: string) => {
    if (!window.confirm('Revoke this account membership? The user loses the plan immediately after their next refresh.')) return;
    setError(null);
    try {
      await invokeFunction('pk-revoke-entitlement', { entitlementId, reason: 'revoked_from_license_detail' });
      setNotice('Membership revoked.');
      if (detail) await openDetail(detail.key.id);
    } catch (err) {
      setError((err as Error).message);
    }
  };

  return (
    <div>
      <div className="page-header"><h2>License Management <span className="muted small">({total} records)</span></h2></div>
      {error && <div className="error">{error}</div>}
      {notice && <div className="notice">{notice}</div>}

      <section className="card">
        <div className="filters">
          <input placeholder="Search masked key" value={filters.search} onChange={(e) => setFilters({ ...filters, search: e.target.value })} />
          <select value={filters.status} onChange={(e) => setFilters({ ...filters, status: e.target.value })}>
            <option value="">All statuses</option>
            {['available', 'redeemed', 'expired', 'disabled', 'revoked'].map((s) => <option key={s} value={s}>{s}</option>)}
          </select>
          <select value={filters.planId} onChange={(e) => setFilters({ ...filters, planId: e.target.value })}>
            <option value="">All plans</option>
            {plans.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
          </select>
          <button onClick={() => void load()} disabled={loading}>{loading ? 'Loading…' : 'Search'}</button>
        </div>

        <table>
          <thead>
            <tr><th>Masked Key</th><th>Plan</th><th>Status</th><th>Uses</th><th>Deadline</th><th>Created</th><th></th></tr>
          </thead>
          <tbody>
            {keys.map((k) => (
              <tr key={k.id}>
                <td className="mono">{k.masked_key}</td>
                <td>{k.plan_id}</td>
                <td>{k.status}{k.redeem_by && new Date(k.redeem_by) < new Date() && k.status === 'available' ? ' (past deadline)' : ''}</td>
                <td>{k.redemption_count} / {k.max_redemptions}</td>
                <td>{k.redeem_by ? new Date(k.redeem_by).toLocaleDateString() : '—'}</td>
                <td>{new Date(k.created_at).toLocaleDateString()}</td>
                <td><button onClick={() => void openDetail(k.id)}>Inspect</button></td>
              </tr>
            ))}
            {keys.length === 0 && !loading && <tr><td colSpan={7} className="muted">No keys match these filters.</td></tr>}
          </tbody>
        </table>
      </section>

      {detail && (
        <section className="card detail-card">
          <div className="page-header">
            <h3>Key <span className="mono">{detail.key.masked_key}</span></h3>
            <button onClick={() => setDetail(null)}>Close</button>
          </div>
          <div className="kv">
            <div><span>Plan</span><strong>{detail.key.plan_id}</strong></div>
            <div><span>Status</span><strong>{detail.key.status}</strong></div>
            <div><span>Uses</span><strong>{detail.key.redemption_count} / {detail.key.max_redemptions}</strong></div>
            <div><span>Duration</span><strong>{detail.key.is_lifetime ? 'Lifetime' : detail.key.duration_days ? `${detail.key.duration_days} days` : 'Plan default'}</strong></div>
            <div><span>Redeem by</span><strong>{detail.key.redeem_by ? new Date(detail.key.redeem_by).toLocaleString() : 'No deadline'}</strong></div>
            <div><span>Assigned account</span><strong className="mono">{detail.key.assigned_account ?? '—'}</strong></div>
            <div><span>Notes</span><strong>{detail.key.notes ?? '—'}</strong></div>
            <div><span>Source</span><strong>{detail.key.creation_source}</strong></div>
          </div>
          <div className="row">
            {detail.key.status === 'available' || detail.key.status === 'expired' ? (
              <button onClick={() => void setKeyState(detail.key.id, 'disable')}>Disable Key</button>
            ) : null}
            {detail.key.status === 'disabled' ? (
              <button onClick={() => void setKeyState(detail.key.id, 'enable')}>Enable Key</button>
            ) : null}
            {detail.key.status !== 'revoked' && (
              <button className="danger" onClick={() => void revokeKey(detail.key.id)}>Revoke Key</button>
            )}
          </div>

          <h4>Redemptions</h4>
          {detail.redemptions.length === 0 ? <p className="muted">This key has not been redeemed.</p> : (
            <table>
              <thead><tr><th>Account</th><th>Redeemed</th><th>Entitlement</th><th></th></tr></thead>
              <tbody>
                {detail.redemptions.map((r) => (
                  <tr key={r.id}>
                    <td className="mono">{r.account_id}</td>
                    <td>{new Date(r.redeemed_at).toLocaleString()}</td>
                    <td className="mono">{r.entitlement_id ?? '—'}</td>
                    <td>{r.entitlement_id && <button className="danger" onClick={() => void revokeEntitlement(r.entitlement_id as string)}>Revoke Membership</button>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>
      )}
    </div>
  );
}
