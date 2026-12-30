import { useCallback, useEffect, useState } from 'react';
import { invokeFunction } from '../lib/api';
import type { DashboardData } from '../types';

export default function Dashboard() {
  const [data, setData] = useState<DashboardData | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const result = await invokeFunction<DashboardData>('pk-admin-license-management', { action: 'dashboard' });
      setData(result);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  const stats = data?.stats;
  const cards: Array<[string, number | undefined]> = [
    ['Total Keys', stats?.total],
    ['Available', stats?.available],
    ['Redeemed', stats?.redeemed],
    ['Revoked', stats?.revoked],
    ['Expired', stats?.expired],
    ['Disabled', stats?.disabled],
    ['Active Memberships', stats?.active_memberships],
  ];

  return (
    <div>
      <div className="page-header">
        <h2>Dashboard</h2>
        <button onClick={() => void load()} disabled={loading}>{loading ? 'Refreshing…' : 'Refresh'}</button>
      </div>
      {error && <div className="error">{error}</div>}
      <div className="stat-grid">
        {cards.map(([label, value]) => (
          <div className="stat-card" key={label}>
            <div className="stat-value">{value ?? '—'}</div>
            <div className="stat-label">{label}</div>
          </div>
        ))}
      </div>

      <div className="two-col">
        <section className="card">
          <h3>Active Memberships by Plan</h3>
          {stats && Object.keys(stats.distribution).length > 0 ? (
            <table>
              <thead><tr><th>Plan</th><th>Active memberships</th></tr></thead>
              <tbody>
                {Object.entries(stats.distribution).map(([plan, count]) => (
                  <tr key={plan}><td>{plan}</td><td>{count}</td></tr>
                ))}
              </tbody>
            </table>
          ) : <p className="muted">No active memberships yet.</p>}
        </section>

        <section className="card">
          <h3>Recent Activations</h3>
          {data && data.recent_redemptions.length > 0 ? (
            <table>
              <thead><tr><th>Plan</th><th>Masked Key</th><th>Account</th><th>When</th></tr></thead>
              <tbody>
                {data.recent_redemptions.map((r) => (
                  <tr key={r.id}>
                    <td>{r.plan_id}</td>
                    <td className="mono">{r.masked_key ?? '—'}</td>
                    <td className="mono">{r.account_id}</td>
                    <td>{new Date(r.redeemed_at).toLocaleString()}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          ) : <p className="muted">No activations yet.</p>}
        </section>
      </div>

      <section className="card">
        <h3>Recent Administrative Activity</h3>
        {data && data.recent_activity.length > 0 ? (
          <table>
            <thead><tr><th>When</th><th>Admin</th><th>Action</th><th>Target</th></tr></thead>
            <tbody>
              {data.recent_activity.map((a) => (
                <tr key={a.id}>
                  <td>{new Date(a.created_at).toLocaleString()}</td>
                  <td>{a.admin_email ?? '—'}</td>
                  <td>{a.action}</td>
                  <td>{a.target_type ?? '—'} {a.target_id ?? ''}</td>
                </tr>
              ))}
            </tbody>
          </table>
        ) : <p className="muted">No administrative activity yet.</p>}
      </section>
    </div>
  );
}
