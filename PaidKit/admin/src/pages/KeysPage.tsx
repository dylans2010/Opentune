import { useEffect, useState } from 'react';
import { invokeFunction } from '../lib/api';
import type { Plan } from '../types';

interface GeneratedKey { id: string; key: string; masked_key: string }
interface Batch {
  id: string; name: string; plan_id: string; prefix: string; quantity: number; created_at: string;
}

export default function KeysPage() {
  const [plans, setPlans] = useState<Plan[]>([]);
  const [batches, setBatches] = useState<Batch[]>([]);
  const [generated, setGenerated] = useState<GeneratedKey[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [form, setForm] = useState({
    planId: 'plus', quantity: 1, prefix: 'LSTN', segmentLength: 4, segmentCount: 4,
    charset: 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789', batchName: '', redeemBy: '', durationDays: '',
    lifetime: false, maxRedemptions: 1, assignedAccount: '', notes: '', allowRepeatAccount: false,
  });

  useEffect(() => {
    void (async () => {
      try {
        const [planResult, batchResult] = await Promise.all([
          invokeFunction<{ plans: Plan[] }>('pk-admin-manage-plans', { action: 'list' }),
          invokeFunction<{ batches: Batch[] }>('pk-admin-license-management', { action: 'batches' }),
        ]);
        setPlans((planResult.plans ?? []).filter((p) => !p.is_free));
        setBatches(batchResult.batches ?? []);
        if (planResult.plans?.some((p) => p.id === 'plus')) setForm((f) => ({ ...f, planId: 'plus' }));
      } catch (err) {
        setError((err as Error).message);
      }
    })();
  }, []);

  const generate = async () => {
    setError(null);
    setGenerated([]);
    setBusy(true);
    try {
      const result = await invokeFunction<{ keys: GeneratedKey[]; batch_id: string }>('pk-generate-keys', {
        planId: form.planId,
        quantity: Number(form.quantity),
        prefix: form.prefix,
        segmentLength: Number(form.segmentLength),
        segmentCount: Number(form.segmentCount),
        charset: form.charset,
        batchName: form.batchName || undefined,
        redeemBy: form.redeemBy ? new Date(form.redeemBy).toISOString() : undefined,
        durationDays: form.lifetime || form.durationDays === '' ? undefined : Number(form.durationDays),
        lifetime: form.lifetime,
        maxRedemptions: Number(form.maxRedemptions),
        assignedAccount: form.assignedAccount || undefined,
        notes: form.notes || undefined,
        allowRepeatAccount: form.allowRepeatAccount,
      });
      setGenerated(result.keys ?? []);
      const batchResult = await invokeFunction<{ batches: Batch[] }>('pk-admin-license-management', { action: 'batches' });
      setBatches(batchResult.batches ?? []);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const copyAll = async () => {
    const text = generated.map((k) => k.key).join('\n');
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      setError('Clipboard is not available in this browser.');
    }
  };

  const exportCSV = () => {
    const csv = ['key,id,masked_key', ...generated.map((k) => `${k.key},${k.id},${k.masked_key}`)].join('\n');
    const blob = new Blob([csv], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = `listenify-keys-${new Date().toISOString().slice(0, 10)}.csv`;
    link.click();
    URL.revokeObjectURL(url);
  };

  return (
    <div>
      <div className="page-header">
        <h2>Generate Activation Keys</h2>
      </div>
      {error && <div className="error">{error}</div>}

      <section className="card form-card">
        <div className="form-grid">
          <label>Plan
            <select value={form.planId} onChange={(e) => setForm({ ...form, planId: e.target.value })}>
              {plans.map((p) => <option key={p.id} value={p.id}>{p.name} ({p.id})</option>)}
            </select>
          </label>
          <label>Quantity<input type="number" min={1} max={5000} value={form.quantity} onChange={(e) => setForm({ ...form, quantity: Number(e.target.value) })} /></label>
          <label>Batch name<input value={form.batchName} placeholder="Optional" onChange={(e) => setForm({ ...form, batchName: e.target.value })} /></label>
          <label>Prefix<input value={form.prefix} onChange={(e) => setForm({ ...form, prefix: e.target.value.toUpperCase() })} /></label>
          <label>Segment length<input type="number" min={4} max={12} value={form.segmentLength} onChange={(e) => setForm({ ...form, segmentLength: Number(e.target.value) })} /></label>
          <label>Segment count<input type="number" min={2} max={8} value={form.segmentCount} onChange={(e) => setForm({ ...form, segmentCount: Number(e.target.value) })} /></label>
          <label className="wide">Character set<input className="mono" value={form.charset} onChange={(e) => setForm({ ...form, charset: e.target.value.toUpperCase() })} /></label>
          <label>Redemption deadline<input type="datetime-local" value={form.redeemBy} onChange={(e) => setForm({ ...form, redeemBy: e.target.value })} /></label>
          <label>Membership duration (days)<input type="number" min={1} disabled={form.lifetime} value={form.durationDays} placeholder="Plan default" onChange={(e) => setForm({ ...form, durationDays: e.target.value })} /></label>
          <label>Max redemptions<input type="number" min={1} value={form.maxRedemptions} onChange={(e) => setForm({ ...form, maxRedemptions: Number(e.target.value) })} /></label>
          <label>Assigned account (optional)<input className="mono" value={form.assignedAccount} placeholder="auth0|…" onChange={(e) => setForm({ ...form, assignedAccount: e.target.value })} /></label>
          <label className="wide">Administrative notes<input value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} /></label>
          <div className="checks">
            <label><input type="checkbox" checked={form.lifetime} onChange={(e) => setForm({ ...form, lifetime: e.target.checked })} /> Lifetime membership</label>
            <label><input type="checkbox" checked={form.allowRepeatAccount} onChange={(e) => setForm({ ...form, allowRepeatAccount: e.target.checked })} /> Allow repeat redemption by same account</label>
          </div>
        </div>
        <p className="muted small">Keys must have at least 80 bits of entropy. Full keys are returned only once and are never stored in the database.</p>
        <button className="primary" onClick={() => void generate()} disabled={busy}>{busy ? 'Generating…' : 'Generate Keys'}</button>
      </section>

      {generated.length > 0 && (
        <section className="card generated-card">
          <div className="page-header">
            <h3>New Activation Keys — Copy Now</h3>
            <div className="row">
              <button onClick={() => void copyAll()}>Copy All</button>
              <button onClick={exportCSV}>Export CSV</button>
              <button onClick={() => setGenerated([])}>Hide</button>
            </div>
          </div>
          <div className="notice">These full keys are shown only in this response. Leaving this page clears them. If a key is lost, revoke it and generate a replacement.</div>
          <div className="key-list">
            {generated.map((k) => (
              <div className="key-row" key={k.id}>
                <code>{k.key}</code>
                <span className="mono muted">{k.masked_key}</span>
              </div>
            ))}
          </div>
        </section>
      )}

      <section className="card">
        <h3>Recent Batches</h3>
        {batches.length === 0 ? <p className="muted">No batches yet.</p> : (
          <table>
            <thead><tr><th>Name</th><th>Plan</th><th>Quantity</th><th>Created</th></tr></thead>
            <tbody>
              {batches.map((b) => (
                <tr key={b.id}>
                  <td>{b.name}</td><td>{b.plan_id}</td><td>{b.quantity}</td>
                  <td>{new Date(b.created_at).toLocaleString()}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
