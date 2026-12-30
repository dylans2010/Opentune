import { useCallback, useEffect, useState } from 'react';
import { invokeFunction } from '../lib/api';
import type { AuditLog, MembershipEvent } from '../types';

export default function AuditPage() {
  const [kind, setKind] = useState<'admin' | 'events'>('admin');
  const [accountId, setAccountId] = useState('');
  const [logs, setLogs] = useState<AuditLog[]>([]);
  const [events, setEvents] = useState<MembershipEvent[]>([]);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setError(null);
    try {
      const result = await invokeFunction<{ logs?: AuditLog[]; events?: MembershipEvent[] }>('pk-admin-audit', {
        kind: kind === 'events' ? 'events' : 'admin', limit: 100,
        accountId: kind === 'events' && accountId ? accountId : undefined,
      });
      setLogs(result.logs ?? []);
      setEvents(result.events ?? []);
    } catch (err) {
      setError((err as Error).message);
    }
  }, [kind, accountId]);

  useEffect(() => { void load(); }, [load]);

  return (
    <div>
      <div className="page-header">
        <h2>Audit Trail</h2>
        <div className="row">
          <button className={kind === 'admin' ? 'primary' : ''} onClick={() => setKind('admin')}>Administrative Activity</button>
          <button className={kind === 'events' ? 'primary' : ''} onClick={() => setKind('events')}>Membership Events</button>
          <button onClick={() => void load()}>Refresh</button>
        </div>
      </div>
      {error && <div className="error">{error}</div>}

      {kind === 'events' && (
        <section className="card">
          <div className="filters">
            <input className="mono" placeholder="Filter by account identifier" value={accountId} onChange={(e) => setAccountId(e.target.value)} />
          </div>
        </section>
      )}

      <section className="card">
        {kind === 'admin' ? (
          <table>
            <thead><tr><th>When</th><th>Admin</th><th>Action</th><th>Target</th><th>Details</th></tr></thead>
            <tbody>
              {logs.map((l) => (
                <tr key={l.id}>
                  <td>{new Date(l.created_at).toLocaleString()}</td>
                  <td>{l.admin_email ?? '—'}</td>
                  <td>{l.action}</td>
                  <td>{l.target_type ?? '—'} <span className="mono">{l.target_id ?? ''}</span></td>
                  <td><code className="small">{JSON.stringify(l.details)}</code></td>
                </tr>
              ))}
              {logs.length === 0 && <tr><td colSpan={5} className="muted">No audit records.</td></tr>}
            </tbody>
          </table>
        ) : (
          <table>
            <thead><tr><th>When</th><th>Account</th><th>Event</th><th>Entitlement</th><th>Actor</th><th>Payload</th></tr></thead>
            <tbody>
              {events.map((ev) => (
                <tr key={ev.id}>
                  <td>{new Date(ev.created_at).toLocaleString()}</td>
                  <td className="mono">{ev.account_id}</td>
                  <td>{ev.event_type}</td>
                  <td className="mono">{ev.entitlement_id ?? '—'}</td>
                  <td className="mono">{ev.actor ?? '—'}</td>
                  <td><code className="small">{JSON.stringify(ev.payload)}</code></td>
                </tr>
              ))}
              {events.length === 0 && <tr><td colSpan={6} className="muted">No membership events.</td></tr>}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
