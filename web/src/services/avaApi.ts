/**
 * Typed REST client for the AVA FastAPI gateway (`app/main.py`).
 * Gracefully degrades to offline/demo state when the backend is unreachable.
 */

const TOKEN_STORAGE_KEY = 'ava_auth_token';

export interface HealthResult {
  online: boolean;
  latencyMs: number | null;
  status?: string;
}

export interface BackendDeviceSummary {
  entity_id: string;
  domain: string;
  state: string;
  friendly_name?: string;
  attributes?: Record<string, unknown>;
}

export interface ControlDevicePayload {
  floor?: number;
  domain: string;
  service: string;
  entity_id: string;
  service_data?: Record<string, unknown>;
}

export const getStoredToken = (): string | null => {
  try {
    return window.localStorage.getItem(TOKEN_STORAGE_KEY);
  } catch {
    return null;
  }
};

export const setStoredToken = (token: string): void => {
  try {
    window.localStorage.setItem(TOKEN_STORAGE_KEY, token);
  } catch {
    // Ignore storage quota / privacy mode errors
  }
};

export const clearStoredToken = (): void => {
  try {
    window.localStorage.removeItem(TOKEN_STORAGE_KEY);
  } catch {
    // Ignore
  }
};

const authHeaders = (): HeadersInit => {
  const token = getStoredToken();
  return token ? { Authorization: `Bearer ${token}` } : {};
};

export async function checkHealth(timeoutMs = 2200): Promise<HealthResult> {
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), timeoutMs);
  const started = performance.now();
  try {
    const resp = await fetch('/api/health', {
      method: 'GET',
      signal: controller.signal,
      headers: { Accept: 'application/json' },
    });
    const latencyMs = Math.round(performance.now() - started);
    if (!resp.ok) return { online: false, latencyMs };
    const data = (await resp.json().catch(() => ({}))) as { status?: string };
    return { online: true, latencyMs, status: data.status ?? 'ok' };
  } catch {
    return { online: false, latencyMs: null };
  } finally {
    window.clearTimeout(timer);
  }
}

export async function login(
  username: string,
  password: string
): Promise<{ ok: boolean; token?: string; detail?: string }> {
  try {
    const resp = await fetch('/api/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ username, password }),
    });
    const data = (await resp.json().catch(() => ({}))) as {
      token?: string;
      access_token?: string;
      detail?: string;
    };
    const token = data.token ?? data.access_token;
    if (resp.ok && token) {
      setStoredToken(token);
      return { ok: true, token };
    }
    return { ok: false, detail: data.detail ?? 'ورود ناموفق بود.' };
  } catch {
    return { ok: false, detail: 'ارتباط با سرور آوا برقرار نشد.' };
  }
}

export async function fetchFloorDevices(
  floor?: number
): Promise<{ ok: boolean; devices: BackendDeviceSummary[]; detail?: string }> {
  try {
    const qs = floor !== undefined ? `?floor=${encodeURIComponent(floor)}` : '';
    const resp = await fetch(`/api/devices${qs}`, {
      method: 'GET',
      headers: { Accept: 'application/json', ...authHeaders() },
    });
    if (!resp.ok) {
      return { ok: false, devices: [], detail: `HTTP ${resp.status}` };
    }
    const data = (await resp.json()) as { devices?: BackendDeviceSummary[] };
    return { ok: true, devices: data.devices ?? [] };
  } catch {
    return { ok: false, devices: [], detail: 'ارتباط با سرور برقرار نشد.' };
  }
}

export async function controlFloorDevice(
  payload: ControlDevicePayload
): Promise<{ ok: boolean; detail?: string }> {
  try {
    const resp = await fetch('/api/devices/control', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...authHeaders() },
      body: JSON.stringify(payload),
    });
    if (!resp.ok) {
      const err = (await resp.json().catch(() => ({}))) as { detail?: string };
      return { ok: false, detail: err.detail ?? `HTTP ${resp.status}` };
    }
    return { ok: true };
  } catch {
    return { ok: false, detail: 'ارتباط با سرور برقرار نشد.' };
  }
}
