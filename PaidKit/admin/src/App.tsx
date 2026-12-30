import { useEffect, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import { isConfigured, invokeFunction, supabase } from './lib/api';
import AccountsPage from './pages/AccountsPage';
import AuditPage from './pages/AuditPage';
import Dashboard from './pages/Dashboard';
import KeysPage from './pages/KeysPage';
import LicensesPage from './pages/LicensesPage';
import PatreonPage from './pages/PatreonPage';
import PlansPage from './pages/PlansPage';

type Tab = 'dashboard' | 'plans' | 'keys' | 'licenses' | 'accounts' | 'patreon' | 'audit';

const TABS: Array<[Tab, string]> = [
  ['dashboard', 'Dashboard'],
  ['plans', 'Plans'],
  ['keys', 'Generate Keys'],
  ['licenses', 'Licenses'],
  ['accounts', 'Accounts'],
  ['patreon', 'Patreon'],
  ['audit', 'Audit'],
];

export default function App() {
  const [session, setSession] = useState<Session | null>(null);
  const [checking, setChecking] = useState(true);
  const [tab, setTab] = useState<Tab>('dashboard');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [role, setRole] = useState<string | null>(null);

  useEffect(() => {
    if (!isConfigured) { setChecking(false); return; }
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session);
      setChecking(false);
    });
    const { data: listener } = supabase.auth.onAuthStateChange((_event, next) => setSession(next));
    return () => listener.subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (!session) { setRole(null); return; }
    invokeFunction<{ actor_role: string }>('pk-admin-audit', { limit: 1 })
      .then((r) => setRole(r.actor_role ?? 'admin'))
      .catch((err) => setError((err as Error).message));
  }, [session]);

  const signIn = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const { error: authError } = await supabase.auth.signInWithPassword({ email, password });
    if (authError) setError(authError.message);
    setBusy(false);
  };

  if (!isConfigured) {
    return (
      <div className="login-wrap">
        <div className="card login-card">
          <h1>Listenify Admin — Paid Plans</h1>
          <p>Set <code>VITE_SUPABASE_URL</code> and <code>VITE_SUPABASE_ANON_KEY</code> in <code>.env.local</code> (see <code>.env.example</code>), then restart the dev server.</p>
        </div>
      </div>
    );
  }

  if (checking) return <div className="login-wrap"><p>Loading…</p></div>;

  if (!session) {
    return (
      <div className="login-wrap">
        <form className="card login-card" onSubmit={(e) => void signIn(e)}>
          <h1>Listenify Admin — Paid Plans</h1>
          <p className="muted">Private administration console. Sign in with an administrator account.</p>
          {error && <div className="error">{error}</div>}
          <label>Email<input type="email" autoComplete="username" value={email} onChange={(e) => setEmail(e.target.value)} required /></label>
          <label>Password<input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} required /></label>
          <button className="primary" type="submit" disabled={busy}>{busy ? 'Signing in…' : 'Sign In'}</button>
          <p className="muted small">Administrator accounts are created in Supabase Auth and granted access with a row in <code>pk_private.pk_admin_roles</code>. There is no default password.</p>
        </form>
      </div>
    );
  }

  return (
    <div className="app-shell">
      <header className="topbar">
        <div>
          <strong>Listenify Admin</strong> <span className="muted">— Paid Plans</span>
        </div>
        <div className="row">
          {role && <span className="badge">{role}</span>}
          <span className="muted small">{session.user.email}</span>
          <button onClick={() => void supabase.auth.signOut()}>Sign Out</button>
        </div>
      </header>
      <nav className="tabs">
        {TABS.map(([id, label]) => (
          <button key={id} className={tab === id ? 'active' : ''} onClick={() => setTab(id)}>{label}</button>
        ))}
      </nav>
      <main className="content">
        {error && !role && <div className="error">{error}</div>}
        {tab === 'dashboard' && <Dashboard />}
        {tab === 'plans' && <PlansPage />}
        {tab === 'keys' && <KeysPage />}
        {tab === 'licenses' && <LicensesPage />}
        {tab === 'accounts' && <AccountsPage />}
        {tab === 'patreon' && <PatreonPage />}
        {tab === 'audit' && <AuditPage />}
      </main>
    </div>
  );
}
