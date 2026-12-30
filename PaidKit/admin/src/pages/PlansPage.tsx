import { useCallback, useEffect, useState } from 'react';
import { invokeFunction } from '../lib/api';
import type { Feature, Plan } from '../types';

interface PlanForm {
  id: string;
  name: string;
  shortDescription: string;
  description: string;
  icon: string;
  accentColor: string;
  secondaryColor: string;
  displayPriority: number;
  durationDays: string;
  isLifetime: boolean;
  isPublic: boolean;
  isEnabled: boolean;
  featureIds: string[];
}

const emptyForm: PlanForm = {
  id: '', name: '', shortDescription: '', description: '', icon: 'star.fill',
  accentColor: '#8B5CF6', secondaryColor: '#1C1C1E', displayPriority: 100,
  durationDays: '30', isLifetime: false, isPublic: true, isEnabled: true, featureIds: [],
};

export default function PlansPage() {
  const [plans, setPlans] = useState<Plan[]>([]);
  const [features, setFeatures] = useState<Feature[]>([]);
  const [form, setForm] = useState<PlanForm | null>(null);
  const [featureForm, setFeatureForm] = useState<{ id: string; name: string; description: string; icon: string; category: string; is_enabled: boolean } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const load = useCallback(async () => {
    setError(null);
    try {
      const [planResult, featureResult] = await Promise.all([
        invokeFunction<{ plans: Plan[] }>('pk-admin-manage-plans', { action: 'list' }),
        invokeFunction<{ features: Feature[] }>('pk-admin-manage-features', { action: 'list' }),
      ]);
      setPlans(planResult.plans ?? []);
      setFeatures(featureResult.features ?? []);
    } catch (err) {
      setError((err as Error).message);
    }
  }, []);

  useEffect(() => { void load(); }, [load]);

  const openEdit = (plan: Plan) => {
    setNotice(null);
    setForm({
      id: plan.id, name: plan.name, shortDescription: plan.short_description ?? '', description: plan.description ?? '',
      icon: plan.icon, accentColor: plan.accent_color, secondaryColor: plan.secondary_color,
      displayPriority: plan.display_priority, durationDays: plan.duration_days != null ? String(plan.duration_days) : '',
      isLifetime: plan.is_lifetime, isPublic: plan.is_public, isEnabled: plan.is_enabled,
      featureIds: (plan.features ?? []).map((f) => f.id),
    });
  };

  const savePlan = async () => {
    if (!form) return;
    setError(null);
    try {
      const isCreate = !plans.some((p) => p.id === form.id);
      await invokeFunction('pk-admin-manage-plans', {
        action: isCreate ? 'create' : 'update',
        plan: {
          ...form,
          durationDays: form.isLifetime || form.durationDays === '' ? null : Number(form.durationDays),
        },
      });
      setNotice(`Plan ${form.id} saved.`);
      setForm(null);
      await load();
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const planAction = async (planId: string, action: 'enable' | 'disable' | 'archive') => {
    if (action === 'archive' && !window.confirm(`Archive ${planId}? Existing memberships are NOT revoked.`)) return;
    setError(null);
    try {
      await invokeFunction('pk-admin-manage-plans', { action, planId });
      setNotice(`Plan ${planId}: ${action}d. Existing memberships were not revoked.`);
      await load();
    } catch (err) {
      setError((err as Error).message);
    }
  };

  const saveFeature = async () => {
    if (!featureForm) return;
    setError(null);
    try {
      const exists = features.some((f) => f.id === featureForm.id);
      await invokeFunction('pk-admin-manage-features', { action: exists ? 'update' : 'create', feature: featureForm });
      setFeatureForm(null);
      await load();
    } catch (err) {
      setError((err as Error).message);
    }
  };

  return (
    <div>
      <div className="page-header">
        <h2>Plans</h2>
        <div className="row">
          <button onClick={() => { setNotice(null); setForm({ ...emptyForm }); }}>New Plan</button>
          <button onClick={() => void load()}>Refresh</button>
        </div>
      </div>
      {error && <div className="error">{error}</div>}
      {notice && <div className="notice">{notice}</div>}

      <section className="card">
        <table>
          <thead>
            <tr><th>Plan</th><th>Duration</th><th>Visibility</th><th>Features</th><th>Actions</th></tr>
          </thead>
          <tbody>
            {plans.map((plan) => (
              <tr key={plan.id}>
                <td>
                  <strong>{plan.name}</strong> <span className="mono muted">({plan.id})</span>
                  <div className="muted small">{plan.short_description}</div>
                </td>
                <td>{plan.is_lifetime ? 'Lifetime' : plan.duration_days ? `${plan.duration_days} days` : 'Default'}</td>
                <td>
                  {plan.is_enabled ? 'Enabled' : 'Disabled'} · {plan.is_public ? 'Public' : 'Hidden'}
                </td>
                <td>{(plan.features ?? []).map((f) => f.id).join(', ') || '—'}</td>
                <td className="actions">
                  <button onClick={() => openEdit(plan)}>Edit</button>
                  {!plan.is_free && (plan.is_enabled
                    ? <button onClick={() => void planAction(plan.id, 'disable')}>Disable</button>
                    : <button onClick={() => void planAction(plan.id, 'enable')}>Enable</button>)}
                  {!plan.is_free && <button className="danger" onClick={() => void planAction(plan.id, 'archive')}>Archive</button>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {form && (
        <section className="card form-card">
          <h3>{plans.some((p) => p.id === form.id) ? `Edit ${form.id}` : 'Create Plan'}</h3>
          <div className="form-grid">
            <label>Identifier<input value={form.id} disabled={plans.some((p) => p.id === form.id)} onChange={(e) => setForm({ ...form, id: e.target.value })} placeholder="plus" /></label>
            <label>Name<input value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></label>
            <label className="wide">Short description<input value={form.shortDescription} onChange={(e) => setForm({ ...form, shortDescription: e.target.value })} /></label>
            <label className="wide">Description<textarea rows={3} value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} /></label>
            <label>SF Symbol<input value={form.icon} onChange={(e) => setForm({ ...form, icon: e.target.value })} /></label>
            <label>Accent color<input value={form.accentColor} onChange={(e) => setForm({ ...form, accentColor: e.target.value })} /></label>
            <label>Secondary color<input value={form.secondaryColor} onChange={(e) => setForm({ ...form, secondaryColor: e.target.value })} /></label>
            <label>Display priority<input type="number" value={form.displayPriority} onChange={(e) => setForm({ ...form, displayPriority: Number(e.target.value) })} /></label>
            <label>Duration (days)<input type="number" value={form.durationDays} disabled={form.isLifetime} onChange={(e) => setForm({ ...form, durationDays: e.target.value })} /></label>
            <div className="checks">
              <label><input type="checkbox" checked={form.isLifetime} onChange={(e) => setForm({ ...form, isLifetime: e.target.checked })} /> Lifetime</label>
              <label><input type="checkbox" checked={form.isPublic} onChange={(e) => setForm({ ...form, isPublic: e.target.checked })} /> Public</label>
              <label><input type="checkbox" checked={form.isEnabled} onChange={(e) => setForm({ ...form, isEnabled: e.target.checked })} /> Enabled</label>
            </div>
            <div className="wide checks">
              {features.map((f) => (
                <label key={f.id}>
                  <input
                    type="checkbox"
                    checked={form.featureIds.includes(f.id)}
                    onChange={(e) => setForm({
                      ...form,
                      featureIds: e.target.checked ? [...form.featureIds, f.id] : form.featureIds.filter((id) => id !== f.id),
                    })}
                  /> {f.name} <span className="mono muted">({f.id})</span>
                </label>
              ))}
            </div>
          </div>
          <div className="row">
            <button className="primary" onClick={() => void savePlan()}>Save Plan</button>
            <button onClick={() => setForm(null)}>Cancel</button>
          </div>
        </section>
      )}

      <section className="card">
        <div className="page-header">
          <h3>Features</h3>
          <button onClick={() => setFeatureForm({ id: '', name: '', description: '', icon: 'sparkles', category: 'general', is_enabled: true })}>New Feature</button>
        </div>
        <table>
          <thead><tr><th>Feature</th><th>Category</th><th>Status</th><th></th></tr></thead>
          <tbody>
            {features.map((f) => (
              <tr key={f.id}>
                <td><strong>{f.name}</strong> <span className="mono muted">({f.id})</span><div className="muted small">{f.description}</div></td>
                <td>{f.category}</td>
                <td>{f.is_enabled ? 'Enabled' : 'Disabled'}</td>
                <td><button onClick={() => setFeatureForm({ id: f.id, name: f.name, description: f.description, icon: f.icon, category: f.category, is_enabled: f.is_enabled })}>Edit</button></td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {featureForm && (
        <section className="card form-card">
          <h3>{features.some((f) => f.id === featureForm.id) ? `Edit ${featureForm.id}` : 'Create Feature'}</h3>
          <div className="form-grid">
            <label>Identifier<input value={featureForm.id} disabled={features.some((f) => f.id === featureForm.id)} onChange={(e) => setFeatureForm({ ...featureForm, id: e.target.value })} /></label>
            <label>Name<input value={featureForm.name} onChange={(e) => setFeatureForm({ ...featureForm, name: e.target.value })} /></label>
            <label className="wide">Description<input value={featureForm.description} onChange={(e) => setFeatureForm({ ...featureForm, description: e.target.value })} /></label>
            <label>Icon<input value={featureForm.icon} onChange={(e) => setFeatureForm({ ...featureForm, icon: e.target.value })} /></label>
            <label>Category<input value={featureForm.category} onChange={(e) => setFeatureForm({ ...featureForm, category: e.target.value })} /></label>
            <div className="checks"><label><input type="checkbox" checked={featureForm.is_enabled} onChange={(e) => setFeatureForm({ ...featureForm, is_enabled: e.target.checked })} /> Enabled</label></div>
          </div>
          <div className="row">
            <button className="primary" onClick={() => void saveFeature()}>Save Feature</button>
            <button onClick={() => setFeatureForm(null)}>Cancel</button>
          </div>
        </section>
      )}
    </div>
  );
}
