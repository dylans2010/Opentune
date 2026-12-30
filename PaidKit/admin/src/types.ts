export interface Feature {
  id: string;
  name: string;
  description: string;
  icon: string;
  category: string;
  is_enabled: boolean;
}

export interface Plan {
  id: string;
  name: string;
  short_description: string;
  description: string;
  icon: string;
  accent_color: string;
  secondary_color: string;
  is_enabled: boolean;
  is_public: boolean;
  display_priority: number;
  duration_days: number | null;
  is_lifetime: boolean;
  is_free: boolean;
  metadata?: Record<string, unknown>;
  features?: Feature[];
}

export interface LicenseKey {
  id: string;
  masked_key: string;
  plan_id: string;
  batch_id: string | null;
  created_at: string;
  redeem_by: string | null;
  duration_days: number | null;
  is_lifetime: boolean;
  max_redemptions: number;
  redemption_count: number;
  allow_repeat_account?: boolean;
  status: string;
  assigned_account: string | null;
  notes: string | null;
  creation_source: string;
  revoked_at: string | null;
  revocation_reason: string | null;
  disabled_at: string | null;
}

export interface Redemption {
  id: string;
  account_id: string;
  plan_id: string;
  entitlement_id?: string | null;
  masked_key?: string;
  redeemed_at: string;
}

export interface Entitlement {
  id: string;
  account_id: string;
  plan_id: string;
  source: string;
  activated_at: string;
  expires_at: string | null;
  is_lifetime: boolean;
  revoked_at: string | null;
  revocation_reason: string | null;
}

export interface AuditLog {
  id: number | string;
  admin_email: string | null;
  action: string;
  target_type: string | null;
  target_id: string | null;
  details: Record<string, unknown>;
  created_at: string;
}

export interface MembershipEvent {
  id: number | string;
  account_id?: string;
  entitlement_id: string | null;
  event_type: string;
  payload: Record<string, unknown>;
  actor: string | null;
  created_at: string;
}

export interface DashboardData {
  ok: boolean;
  stats: {
    total: number;
    available: number;
    redeemed: number;
    revoked: number;
    expired: number;
    disabled: number;
    active_memberships: number;
    distribution: Record<string, number>;
  };
  recent_redemptions: Redemption[];
  recent_activity: AuditLog[];
}
