import { createClient, SupabaseClient } from '@supabase/supabase-js';
import {
  AttachmentFile,
  JenjangType,
  NotificationItem,
  ReportItem,
  ReportStatus,
  ReportStudentIncident,
  StudentGender,
  StudentIncidentHistoryRecord,
  StudentRecord,
  USER_ROLES,
  UserProfile,
  UserRole,
} from '../types/report';
import {
  formatDateTime,
  formatReportTicketNumber,
  normalizeJenjangEntry,
  validateJenjangEntries,
  buildReportSummariesFromEntries,
  canDeleteReport,
  isImageAttachmentFile,
  MAX_CHECKLIST_EVIDENCE_PHOTOS,
  normalizeTextWhitespace,
  normalizeStudentGender,
  normalizeJenjangType,
  normalizeStudentIncidentCategory,
  normalizeStudentIdentityKey,
  getReportInvolvedStudents,
} from '../utils/formatters';

export const EXPECTED_SUPABASE_PROJECT_REF = 'ghpxnwlqpgbglpjgxeus';
export const EXPECTED_SUPABASE_URL = `https://${EXPECTED_SUPABASE_PROJECT_REF}.supabase.co`;

const STORAGE_URL_KEY = 'sibahar_supabase_url';
const STORAGE_ANON_KEY = 'sibahar_supabase_key';
const SINGLETON_AUTH_STORAGE_KEY = 'sibahar-supabase-auth';

// Karakter tidak terlihat (zero-width, BOM, non-breaking space, control chars) yang sering terbawa saat copy-paste
const INVISIBLE_UNICODE_REGEX =
  /[\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF\u00AD\u00A0\u0000-\u001F\u007F-\u009F]/g;

export const stripInvisibleChars = (val: string): string => {
  return val.replace(INVISIBLE_UNICODE_REGEX, '');
};

// Membersihkan string kredensial dari karakter tersembunyi, spasi, dan tanda kutip yang tidak disengaja
export const cleanCredentialString = (val: string | null | undefined): string => {
  if (!val || typeof val !== 'string') return '';
  return stripInvisibleChars(val)
    .trim()
    .replace(/^["'“”‘’\s]+|["'“”‘’\s]+$/g, '')
    .trim();
};

export const normalizeSupabaseUrl = (urlString: string | null | undefined): string => {
  const cleaned = cleanCredentialString(urlString);
  if (!cleaned) return '';
  return cleaned.replace(/\/+$/, '');
};

export const isPublishableApiKey = (keyString: string | null | undefined): boolean => {
  return cleanCredentialString(keyString).startsWith('sb_publishable_');
};

export const getEnvSupabaseUrl = (): string => {
  return normalizeSupabaseUrl(import.meta.env.VITE_SUPABASE_URL);
};

// Membaca dan memvalidasi kandidat API Key dari Environment Variables (prioritas sb_publishable_, lalu anon key JWT)
export const getEnvSupabaseKey = (): string => {
  const candidates = [
    cleanCredentialString(import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY),
    cleanCredentialString(import.meta.env.VITE_SUPABASE_ANON_KEY),
  ];

  for (const candidate of candidates) {
    if (candidate && validateSupabaseKeyDetail(candidate).valid) {
      return candidate;
    }
  }

  return '';
};

export interface UrlValidationResult {
  valid: boolean;
  normalizedUrl: string;
  hostname?: string;
  projectRef?: string;
  error?: string;
}

// Validasi format URL Supabase menggunakan parser standar URL, HTTPS, hostname, dan Project Reference resmi
export const validateSupabaseUrlDetail = (urlString: string | null | undefined): UrlValidationResult => {
  const normalized = normalizeSupabaseUrl(urlString);
  if (!normalized) {
    return { valid: false, normalizedUrl: '', error: 'URL Supabase belum diisi.' };
  }

  const lowerNormalized = normalized.toLowerCase();
  if (
    normalized.includes('<') ||
    normalized.includes('>') ||
    normalized.includes('[') ||
    normalized.includes(']') ||
    lowerNormalized.includes('your-project') ||
    lowerNormalized.includes('example.com') ||
    lowerNormalized.includes('xyzcompany')
  ) {
    return {
      valid: false,
      normalizedUrl: normalized,
      error: `URL Supabase masih berupa teks contoh. Gunakan ${EXPECTED_SUPABASE_URL}`,
    };
  }

  if (/[^\x20-\x7E]/.test(normalized)) {
    return {
      valid: false,
      normalizedUrl: normalized,
      error: `URL Supabase mengandung karakter non-ASCII / homoglyph tersembunyi. Ketik ulang secara bersih: ${EXPECTED_SUPABASE_URL}`,
    };
  }

  let urlObj: URL;
  try {
    urlObj = new URL(normalized);
  } catch {
    return {
      valid: false,
      normalizedUrl: normalized,
      error: `Format URL Supabase rusak/malformed. Gunakan ${EXPECTED_SUPABASE_URL}.`,
    };
  }

  if (urlObj.protocol !== 'https:') {
    return {
      valid: false,
      normalizedUrl: normalized,
      error: `Protokol URL Supabase wajib HTTPS (ditemukan ${urlObj.protocol}). Gunakan ${EXPECTED_SUPABASE_URL}`,
    };
  }

  if (urlObj.username || urlObj.password || urlObj.port) {
    return {
      valid: false,
      normalizedUrl: normalized,
      error: `URL Supabase tidak boleh mengandung kredensial atau port khusus. Gunakan ${EXPECTED_SUPABASE_URL}`,
    };
  }

  const hostname = urlObj.hostname.toLowerCase();
  if (hostname.startsWith('xn--') || hostname.includes('.xn--')) {
    return {
      valid: false,
      normalizedUrl: normalized,
      hostname,
      error: `Hostname URL mengandung karakter IDN/homoglyph (${hostname}). Gunakan ${EXPECTED_SUPABASE_URL}.`,
    };
  }

  if (!hostname.endsWith('.supabase.co')) {
    return {
      valid: false,
      normalizedUrl: normalized,
      hostname,
      error: `Hostname URL tidak valid (${hostname}). Harus berakhiran .supabase.co (${EXPECTED_SUPABASE_URL}).`,
    };
  }

  const projectRef = hostname.slice(0, -'.supabase.co'.length);
  const expectedHost = `${EXPECTED_SUPABASE_PROJECT_REF}.supabase.co`;
  if (projectRef !== EXPECTED_SUPABASE_PROJECT_REF || hostname !== expectedHost) {
    return {
      valid: false,
      normalizedUrl: normalized,
      hostname,
      projectRef,
      error: `Project Reference URL tidak sesuai (${hostname}). Aplikasi SIBAHAR harus terhubung ke ${EXPECTED_SUPABASE_URL}.`,
    };
  }

  if ((urlObj.pathname && urlObj.pathname !== '/') || urlObj.search || urlObj.hash) {
    return {
      valid: false,
      normalizedUrl: normalized,
      hostname,
      projectRef,
      error: `URL Supabase tidak boleh menyertakan path tambahan atau query (${urlObj.pathname}). Gunakan ${EXPECTED_SUPABASE_URL}.`,
    };
  }

  return {
    valid: true,
    normalizedUrl: urlObj.origin,
    hostname,
    projectRef,
  };
};

export const isValidSupabaseUrl = (urlString: string | null | undefined): boolean => {
  return validateSupabaseUrlDetail(urlString).valid;
};

export interface KeyValidationResult {
  valid: boolean;
  error?: string;
}

// Validasi Anon Key (JWT) atau Publishable Key (sb_publishable_), dan blokir Secret / Service Role Key
export const validateSupabaseKeyDetail = (keyString: string | null | undefined): KeyValidationResult => {
  const cleaned = cleanCredentialString(keyString);
  if (!cleaned) {
    return { valid: false, error: 'Anon Key / Publishable Key Supabase belum diisi.' };
  }

  const lower = cleaned.toLowerCase();
  if (
    /\s/.test(cleaned) ||
    cleaned.includes('<') ||
    cleaned.includes('>') ||
    cleaned.includes('[') ||
    cleaned.includes(']') ||
    lower.includes('your-anon-key') ||
    lower.includes('your-anon-publishable-key') ||
    lower.includes('your-publishable-key') ||
    lower.includes('placeholder') ||
    lower.includes('changeme') ||
    cleaned.length < 25
  ) {
    return {
      valid: false,
      error: 'Format Anon / Publishable Key Supabase tidak valid atau masih berupa placeholder.',
    };
  }

  // Blokir secret key / service_role key di frontend
  if (cleaned.startsWith('sb_secret_')) {
    return {
      valid: false,
      error: 'Dilarang menggunakan Secret / Service Role Key di frontend. Gunakan Anon Key atau Publishable Key (sb_publishable_...).',
    };
  }

  // Format baru sb_publishable_ bukan JWT, sehingga tidak boleh diparse sebagai JWT
  if (cleaned.startsWith('sb_publishable_')) {
    return { valid: true };
  }

  // Format JWT lama (eyJ...): wajib 3 segmen valid & role bukan service_role
  if (cleaned.startsWith('eyJ')) {
    const jwtParts = cleaned.split('.');
    if (jwtParts.length !== 3 || jwtParts.some((part) => !part)) {
      return {
        valid: false,
        error: 'Format JWT Anon Key Supabase tidak lengkap atau rusak.',
      };
    }

    try {
      const base64 = jwtParts[1].replace(/-/g, '+').replace(/_/g, '/');
      const jsonPayload = JSON.parse(atob(base64));
      if (!jsonPayload || typeof jsonPayload !== 'object') {
        return { valid: false, error: 'Payload JWT Anon Key Supabase tidak valid.' };
      }
      if (jsonPayload.role === 'service_role') {
        return {
          valid: false,
          error: 'Dilarang menggunakan JWT service_role key di frontend. Gunakan anon key atau publishable key.',
        };
      }
      if (jsonPayload.ref && jsonPayload.ref !== EXPECTED_SUPABASE_PROJECT_REF) {
        return {
          valid: false,
          error: `API Key bukan berasal dari project Supabase ${EXPECTED_SUPABASE_PROJECT_REF}.`,
        };
      }
      return { valid: true };
    } catch {
      return {
        valid: false,
        error: 'Payload JWT Anon Key Supabase tidak dapat didekode.',
      };
    }
  }

  return {
    valid: false,
    error: 'Format API Key tidak dikenali. Gunakan Anon Key (eyJ...) atau Publishable Key (sb_publishable_...).',
  };
};

// Validasi Anon / Publishable Key Supabase
export const isValidSupabaseKey = (keyString: string | null | undefined): boolean => {
  return validateSupabaseKeyDetail(keyString).valid;
};

export interface SupabaseConfigResult {
  url: string;
  key: string;
  isConfigured: boolean;
  source: 'env' | 'localStorage' | 'mixed' | 'none';
  hasEnvConfig: boolean;
  envUrl: string;
  hasEnvKey: boolean;
  apiKeyPresent: boolean;
  apiKeyFormatValid: boolean;
  envError?: string;
  localConflictWarning?: string;
}

// Environment Variables hasil build Vite adalah sumber utama untuk produksi.
// Jika URL/Key Env tersedia tetapi invalid, JANGAN diam-diam beralih ke localStorage.
// localStorage hanya dipakai saat Env belum diatur (pengembangan lokal / pengujian manual).
export const getSupabaseConfig = (): SupabaseConfigResult => {
  const envUrlRaw = getEnvSupabaseUrl();
  const envAnonRaw = cleanCredentialString(import.meta.env.VITE_SUPABASE_ANON_KEY);
  const envPubRaw = cleanCredentialString(import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY);
  const envKeyRaw = getEnvSupabaseKey();
  const hasAnyEnvKeyRaw = Boolean(envAnonRaw || envPubRaw);
  const hasAnyEnvUrlRaw = Boolean(envUrlRaw);
  const hasEnvConfig = hasAnyEnvUrlRaw || hasAnyEnvKeyRaw;

  const envUrlCheck = validateSupabaseUrlDetail(envUrlRaw);
  const envKeyCheck = validateSupabaseKeyDetail(envKeyRaw);

  let localUrl = '';
  let localKey = '';
  let localConflictWarning: string | undefined;

  try {
    localUrl = normalizeSupabaseUrl(localStorage.getItem(STORAGE_URL_KEY));
    localKey = cleanCredentialString(localStorage.getItem(STORAGE_ANON_KEY));
  } catch {
    // Abaikan error localStorage pada mode browser terbatas
  }

  // Audit & bersihkan konfigurasi localStorage lama/usang/konflik secara aman (jangan sentuh data laporan)
  if (localUrl) {
    const localUrlCheck = validateSupabaseUrlDetail(localUrl);
    if (!localUrlCheck.valid) {
      try {
        localStorage.removeItem(STORAGE_URL_KEY);
      } catch {}
      localUrl = '';
      localConflictWarning =
        'Konfigurasi URL Supabase lama/tidak valid di penyimpanan browser telah dibersihkan secara aman.';
    } else if (hasEnvConfig && envUrlCheck.valid && localUrlCheck.normalizedUrl !== envUrlCheck.normalizedUrl) {
      try {
        localStorage.removeItem(STORAGE_URL_KEY);
      } catch {}
      localUrl = '';
      localConflictWarning =
        'Konfigurasi URL di penyimpanan browser berbeda dengan Environment Variables produksi dan telah diabaikan/dibersihkan.';
    } else if (hasEnvConfig) {
      localUrl = localUrlCheck.normalizedUrl;
      if (!localConflictWarning && envUrlCheck.valid) {
        try {
          localStorage.removeItem(STORAGE_URL_KEY);
        } catch {}
      }
    } else {
      localUrl = localUrlCheck.normalizedUrl;
    }
  }

  if (localKey) {
    const localKeyCheck = validateSupabaseKeyDetail(localKey);
    if (!localKeyCheck.valid) {
      try {
        localStorage.removeItem(STORAGE_ANON_KEY);
      } catch {}
      localKey = '';
      localConflictWarning =
        localConflictWarning ||
        'API Key Supabase usang/tidak valid di penyimpanan browser telah dibersihkan secara aman.';
    } else if (hasEnvConfig && envKeyCheck.valid && localKey !== envKeyRaw) {
      try {
        localStorage.removeItem(STORAGE_ANON_KEY);
      } catch {}
      localKey = '';
      localConflictWarning =
        'API Key di penyimpanan browser berbeda dengan Environment Variables produksi dan telah diabaikan/dibersihkan.';
    } else if (hasEnvConfig && envKeyCheck.valid) {
      try {
        localStorage.removeItem(STORAGE_ANON_KEY);
      } catch {}
    }
  }

  let envError: string | undefined;
  if (hasAnyEnvUrlRaw && !envUrlCheck.valid) {
    envError = `VITE_SUPABASE_URL: ${envUrlCheck.error}`;
  } else if (!hasAnyEnvUrlRaw && hasAnyEnvKeyRaw) {
    envError = `VITE_SUPABASE_URL belum tersedia di Environment Variables Vercel. Wajib diatur ke ${EXPECTED_SUPABASE_URL}.`;
  } else if (hasAnyEnvUrlRaw && envUrlCheck.valid && !hasAnyEnvKeyRaw) {
    envError =
      'API Key Supabase (VITE_SUPABASE_PUBLISHABLE_KEY / VITE_SUPABASE_ANON_KEY) belum tersedia di Environment Variables Vercel.';
  } else if (hasAnyEnvKeyRaw && !envKeyCheck.valid) {
    const failedCandidate = envPubRaw || envAnonRaw;
    const failedCheck = validateSupabaseKeyDetail(failedCandidate);
    envError = `VITE_SUPABASE_PUBLISHABLE_KEY / ANON_KEY: ${failedCheck.error}`;
  }

  // Jika Vercel/Vite Environment Variables terpasang (valid ataupun bermasalah),
  // JANGAN diam-diam beralih ke localStorage agar produksi selalu transparan dan konsisten.
  if (hasEnvConfig) {
    const validUrl = envUrlCheck.valid ? envUrlCheck.normalizedUrl : '';
    const validKey = envKeyCheck.valid ? envKeyRaw : '';
    return {
      url: validUrl,
      key: validKey,
      isConfigured: Boolean(validUrl && validKey),
      source: 'env',
      hasEnvConfig: true,
      envUrl: envUrlRaw,
      hasEnvKey: envKeyCheck.valid,
      apiKeyPresent: hasAnyEnvKeyRaw,
      apiKeyFormatValid: envKeyCheck.valid,
      envError,
      localConflictWarning,
    };
  }

  // Fallback lokal (hanya jika Env Vite benar-benar kosong, mis. mode dev / pengujian manual)
  const hasLocalConfig = Boolean(localUrl && localKey);
  return {
    url: hasLocalConfig ? localUrl : localUrl || '',
    key: hasLocalConfig ? localKey : localKey || '',
    isConfigured: hasLocalConfig,
    source: hasLocalConfig || localUrl || localKey ? 'localStorage' : 'none',
    hasEnvConfig: false,
    envUrl: '',
    hasEnvKey: false,
    apiKeyPresent: Boolean(localKey),
    apiKeyFormatValid: Boolean(localKey && validateSupabaseKeyDetail(localKey).valid),
    envError,
    localConflictWarning,
  };
};

export type SupabaseConnectionState =
  | 'connected'
  | 'auth_required'
  | 'needs_schema'
  | 'permission_error'
  | 'auth_error'
  | 'network_error'
  | 'not_configured'
  | 'unknown_error';

export type AuthSessionDiagnosticStatus =
  | 'authenticated'
  | 'unauthenticated'
  | 'expired'
  | 'invalid';

export type DatabaseAccessDiagnosticStatus =
  | 'accessible'
  | 'requires_auth_session'
  | 'needs_schema'
  | 'permission_error'
  | 'auth_error'
  | 'unavailable';

export interface SupabaseDiagnosticDetails {
  message?: string | null;
  code?: string | null;
  details?: string | null;
  hint?: string | null;
  httpStatus?: number | null;
  sbErrorCode?: string | null;
}

export interface SupabaseConnectionStatus {
  isConfigured: boolean;
  connected: boolean;
  state: SupabaseConnectionState;
  gatewayConnected: boolean;
  gatewayReachable: boolean;
  apiKeyValid: boolean;
  apiKeyAccepted: boolean;
  apiKeyPresent?: boolean;
  apiKeyFormatValid?: boolean;
  isUserAuthenticated: boolean;
  authSessionStatus: AuthSessionDiagnosticStatus;
  requiresAuthSession: boolean;
  databaseAccessStatus: DatabaseAccessDiagnosticStatus;
  databaseAccessible: boolean;
  httpStatus: number | null;
  errorCode: string | null;
  gatewayHttpStatus: number | null;
  databaseHttpStatus: number | null;
  gatewayErrorCode: string | null;
  databaseErrorCode: string | null;
  failedStage: 'config' | 'gateway' | 'auth' | 'database' | null;
  diagnosticDetails?: SupabaseDiagnosticDetails | null;
  message: string;
  testedAt: string;
  tablesCreated: boolean;
  url?: string;
  source?: SupabaseConfigResult['source'];
  localConflictWarning?: string;
}

// Pembungkus fetch aman untuk SDK @supabase/supabase-js v2.119.0:
// Mencegah sb_publishable_ terkirim sebagai Authorization: Bearer saat belum ada sesi JWT pengguna,
// sambil menjaga Authorization: Bearer <user_jwt> milik sesi aktif dan perilaku JWT anon key lama.
const createPublishableSafeFetch = (apiKey: string): typeof fetch => {
  const isPublishable = isPublishableApiKey(apiKey);
  return (input: RequestInfo | URL, init?: RequestInit) => {
    const headers = new Headers(
      init?.headers ?? (input instanceof Request ? input.headers : undefined)
    );

    if (!headers.has('apikey')) {
      headers.set('apikey', apiKey);
    }

    if (isPublishable) {
      const authHeader = headers.get('Authorization');
      if (authHeader) {
        const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
        if (bearerMatch && bearerMatch[1].trim() === apiKey) {
          headers.delete('Authorization');
        }
      }
    }

    return globalThis.fetch(input, {
      ...init,
      headers,
    });
  };
};

// Pembentuk header REST manual yang aman untuk sb_publishable_ maupun JWT anon key
export const buildSupabaseRestHeaders = (
  apiKey: string,
  accessToken?: string | null
): Record<string, string> => {
  const headers: Record<string, string> = {
    apikey: apiKey,
    Accept: 'application/json',
  };

  const cleanedToken = cleanCredentialString(accessToken);
  if (cleanedToken && cleanedToken !== apiKey) {
    headers.Authorization = `Bearer ${cleanedToken}`;
  } else if (!isPublishableApiKey(apiKey)) {
    headers.Authorization = `Bearer ${apiKey}`;
  }

  return headers;
};

// Satu-satunya instance Supabase Client (Singleton) di seluruh browser context
let singletonClient: SupabaseClient | null = null;
let singletonCacheKey = '';

export const getSupabaseClient = (): SupabaseClient | null => {
  const { url, key, isConfigured } = getSupabaseConfig();
  if (!isConfigured || !url || !key) {
    return null;
  }

  const cacheKey = `${url}::${key}`;
  if (singletonClient && singletonCacheKey === cacheKey) {
    return singletonClient;
  }

  if (singletonClient) {
    try {
      singletonClient.removeAllChannels();
    } catch {}
  }

  try {
    // SATU-SATUNYA pemanggilan createClient() di sisi frontend untuk mencegah Multiple GoTrueClient
    singletonClient = createClient(url, key, {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true,
        storageKey: SINGLETON_AUTH_STORAGE_KEY,
      },
      global: {
        fetch: createPublishableSafeFetch(key),
      },
    });
    singletonCacheKey = cacheKey;
    return singletonClient;
  } catch (err: any) {
    console.warn('Gagal menginisialisasi Supabase Client:', err?.message || err);
    singletonClient = null;
    singletonCacheKey = '';
    return null;
  }
};

export interface RestErrorInput {
  message?: string | null;
  code?: string | null;
  details?: string | null;
  hint?: string | null;
  sbErrorCode?: string | null;
  status?: number | null;
  stage?: 'gateway' | 'auth' | 'database';
  gatewayConnected?: boolean;
  gatewayHttpStatus?: number | null;
  gatewayErrorCode?: string | null;
  apiKeyValid?: boolean;
  hasAuthSession?: boolean;
}

function sanitizeDiagnosticText(val: unknown): string | null {
  if (typeof val !== 'string') return null;
  const trimmed = val.trim();
  if (!trimmed) return null;
  // Jangan pernah menyimpan token/key ke objek diagnostik
  return trimmed
    .replace(/sb_(publishable|secret)_[A-Za-z0-9_-]+/gi, '[REDACTED_API_KEY]')
    .replace(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, '[REDACTED_JWT]');
}

export function interpretRestError(
  errorObj: RestErrorInput | null,
  url: string,
  source: SupabaseConfigResult['source'],
  testedAt = new Date().toISOString()
): SupabaseConnectionStatus {
  if (!errorObj) {
    return {
      isConfigured: true,
      connected: true,
      state: 'connected',
      gatewayConnected: true,
      gatewayReachable: true,
      apiKeyValid: true,
      apiKeyAccepted: true,
      isUserAuthenticated: true,
      authSessionStatus: 'authenticated',
      requiresAuthSession: false,
      databaseAccessStatus: 'accessible',
      databaseAccessible: true,
      httpStatus: 200,
      errorCode: null,
      gatewayHttpStatus: 200,
      databaseHttpStatus: 200,
      gatewayErrorCode: null,
      databaseErrorCode: null,
      failedStage: null,
      diagnosticDetails: {
        message: 'Gateway Auth Health, API Key, sesi autentikasi, dan akses SELECT profil sendiri merespons HTTP 200.',
        code: null,
        details: null,
        hint: null,
        httpStatus: 200,
        sbErrorCode: null,
      },
      message: 'Gateway, API Key, sesi autentikasi pengguna, dan akses profil Supabase berhasil.',
      testedAt,
      tablesCreated: true,
      url,
      source,
    };
  }

  const msg = sanitizeDiagnosticText(errorObj.message) || '';
  const details = sanitizeDiagnosticText(errorObj.details);
  const hint = sanitizeDiagnosticText(errorObj.hint);
  const sbErrorCode = sanitizeDiagnosticText(errorObj.sbErrorCode);
  const rawCode = sanitizeDiagnosticText(errorObj.code);
  const lower = `${msg} ${details || ''} ${hint || ''}`.toLowerCase();
  const code = sbErrorCode || rawCode || null;
  const codeUpper = (code || '').toUpperCase();
  const rawCodeUpper = (rawCode || '').toUpperCase();
  const sbUpper = (sbErrorCode || '').toUpperCase();
  const status = typeof errorObj.status === 'number' ? errorObj.status : null;
  const stage = errorObj.stage || 'database';
  const hasAuthSession = Boolean(errorObj.hasAuthSession);

  const gatewayHttpStatus =
    stage === 'gateway' ? status : errorObj.gatewayHttpStatus ?? (errorObj.gatewayConnected ? 200 : null);
  const databaseHttpStatus = stage === 'database' ? status : null;
  const gatewayErrorCode =
    stage === 'gateway' ? code || (status ? `HTTP_${status}` : 'GATEWAY_ERROR') : errorObj.gatewayErrorCode ?? null;

  const diagnosticDetails: SupabaseDiagnosticDetails = {
    message: msg || null,
    code: rawCode,
    details,
    hint,
    httpStatus: status,
    sbErrorCode,
  };

  const isNetworkFailure =
    lower.includes('failed to fetch') ||
    lower.includes('networkerror') ||
    lower.includes('err_name_not_resolved') ||
    lower.includes('load failed') ||
    lower.includes('network request failed') ||
    lower.includes('timeout') ||
    lower.includes('aborted') ||
    status === 502 ||
    status === 503 ||
    status === 504;

  if (isNetworkFailure) {
    const errCode = code || (status ? `HTTP_${status}` : 'NETWORK_ERROR');
    return {
      isConfigured: true,
      connected: false,
      state: 'network_error',
      gatewayConnected: false,
      gatewayReachable: false,
      apiKeyValid: false,
      apiKeyAccepted: false,
      isUserAuthenticated: hasAuthSession,
      authSessionStatus: hasAuthSession ? 'authenticated' : 'unauthenticated',
      requiresAuthSession: !hasAuthSession,
      databaseAccessStatus: 'unavailable',
      databaseAccessible: false,
      httpStatus: status,
      errorCode: errCode,
      gatewayHttpStatus,
      databaseHttpStatus,
      gatewayErrorCode: stage === 'gateway' ? errCode : gatewayErrorCode,
      databaseErrorCode: stage === 'database' ? errCode : null,
      failedStage: stage,
      diagnosticDetails,
      message: `Periksa jaringan, DNS, atau ketersediaan server Supabase (${url}).`,
      testedAt,
      tablesCreated: false,
      url,
      source,
    };
  }

  const isInvalidApiKey =
    sbUpper === 'UNAUTHORIZED_INVALID_API_KEY' ||
    sbUpper === 'UNAUTHORIZED_MISSING_API_KEY' ||
    rawCodeUpper === 'UNAUTHORIZED_INVALID_API_KEY' ||
    rawCodeUpper === 'UNAUTHORIZED_MISSING_API_KEY' ||
    lower.includes('invalid api key') ||
    lower.includes('no api key found') ||
    lower.includes('missing api key');

  const isInvalidJwt =
    rawCodeUpper === 'PGRST301' ||
    sbUpper === 'PGRST301' ||
    lower.includes('jwserror') ||
    lower.includes('invalid jwt') ||
    lower.includes('jwt expired') ||
    lower.includes('expected 3 parts in jwt');

  const isMissingCredentials =
    sbUpper === 'UNAUTHORIZED_MISSING_API_KEY' ||
    lower.includes('no api key found') ||
    lower.includes('missing credentials') ||
    lower.includes('missing authorization');

  const isPermissionOrRlsError =
    rawCodeUpper === '42501' ||
    sbUpper === '42501' ||
    lower.includes('permission denied') ||
    lower.includes('row-level security') ||
    lower.includes('insufficient privilege') ||
    lower.includes('grant the required privileges');

  // 0. Jika Stage 1 lulus (Gateway & API Key valid) tetapi pemeriksaan tabel dijalankan tanpa sesi login
  // lalu menghasilkan 401 atau 42501: jangan anggap sebagai kegagalan koneksi Supabase!
  if (
    stage === 'database' &&
    errorObj.apiKeyValid === true &&
    !hasAuthSession &&
    !isInvalidApiKey &&
    (status === 401 || status === 403 || isPermissionOrRlsError || isInvalidJwt)
  ) {
    return {
      isConfigured: true,
      connected: false,
      state: 'auth_required',
      gatewayConnected: true,
      gatewayReachable: true,
      apiKeyValid: true,
      apiKeyAccepted: true,
      isUserAuthenticated: false,
      authSessionStatus: 'unauthenticated',
      requiresAuthSession: true,
      databaseAccessStatus: 'requires_auth_session',
      databaseAccessible: false,
      httpStatus: gatewayHttpStatus ?? 200,
      errorCode: null,
      gatewayHttpStatus: gatewayHttpStatus ?? 200,
      databaseHttpStatus: null,
      gatewayErrorCode: null,
      databaseErrorCode: null,
      failedStage: null,
      diagnosticDetails: {
        message: 'Gateway dan API Key aktif. Pemeriksaan akses tabel profiles membutuhkan sesi autentikasi pengguna.',
        code: null,
        details: null,
        hint: null,
        httpStatus: gatewayHttpStatus ?? 200,
        sbErrorCode: null,
      },
      message:
        'Gateway Supabase dan API Key aktif. Pemeriksaan akses tabel profiles membutuhkan sesi autentikasi pengguna (silakan login terlebih dahulu).',
      testedAt,
      tablesCreated: true,
      url,
      source,
    };
  }

  // 1. Cek skema / tabel belum tersedia (khusus tahap database)
  const isMissingTableError =
    stage === 'database' &&
    (rawCodeUpper === '42P01' ||
      rawCodeUpper === 'PGRST205' ||
      (status === 404 &&
        (lower.includes('could not find the table') ||
          lower.includes('does not exist') ||
          lower.includes('relation') ||
          lower.includes('schema cache') ||
          lower.includes('profiles'))));

  if (isMissingTableError) {
    const errCode = rawCode || sbErrorCode || 'PGRST205';
    return {
      isConfigured: true,
      connected: false,
      state: 'needs_schema',
      gatewayConnected: true,
      gatewayReachable: true,
      apiKeyValid: true,
      apiKeyAccepted: true,
      isUserAuthenticated: hasAuthSession,
      authSessionStatus: hasAuthSession ? 'authenticated' : 'unauthenticated',
      requiresAuthSession: !hasAuthSession,
      databaseAccessStatus: 'needs_schema',
      databaseAccessible: false,
      httpStatus: status ?? 404,
      errorCode: errCode,
      gatewayHttpStatus,
      databaseHttpStatus: status ?? 404,
      gatewayErrorCode: null,
      databaseErrorCode: errCode,
      failedStage: 'database',
      diagnosticDetails,
      message: 'Gateway dan API Key berhasil, tetapi tabel profiles belum ditemukan.',
      testedAt,
      tablesCreated: false,
      url,
      source,
    };
  }

  // 2. Endpoint tidak sesuai (404 tanpa indikasi tabel belum ada)
  if (status === 404) {
    const errCode = code || 'ENDPOINT_NOT_FOUND';
    return {
      isConfigured: true,
      connected: false,
      state: 'unknown_error',
      gatewayConnected: errorObj.gatewayConnected ?? (stage === 'database'),
      gatewayReachable: errorObj.gatewayConnected ?? (stage === 'database'),
      apiKeyValid: errorObj.apiKeyValid ?? false,
      apiKeyAccepted: errorObj.apiKeyValid ?? false,
      isUserAuthenticated: hasAuthSession,
      authSessionStatus: hasAuthSession ? 'authenticated' : 'unauthenticated',
      requiresAuthSession: !hasAuthSession,
      databaseAccessStatus: 'unavailable',
      databaseAccessible: false,
      httpStatus: 404,
      errorCode: errCode,
      gatewayHttpStatus,
      databaseHttpStatus,
      gatewayErrorCode: stage === 'gateway' ? errCode : null,
      databaseErrorCode: stage === 'database' ? errCode : null,
      failedStage: stage,
      diagnosticDetails,
      message:
        stage === 'gateway'
          ? 'Endpoint pemeriksaan Auth Health (/auth/v1/health) tidak ditemukan (HTTP 404).'
          : 'Endpoint REST tabel profiles tidak ditemukan atau belum terekspos (HTTP 404).',
      testedAt,
      tablesCreated: false,
      url,
      source,
    };
  }

  // 3. Cek penolakan izin database / RLS (42501 atau 403 saat sesi sudah terautentikasi)
  if (
    isPermissionOrRlsError ||
    (stage === 'database' && status === 403 && !isInvalidApiKey) ||
    (stage === 'gateway' && status === 403 && !isInvalidApiKey && !lower.includes('unauthorized'))
  ) {
    const errCode = rawCode || sbErrorCode || (status ? `HTTP_${status}` : '42501');
    return {
      isConfigured: true,
      connected: false,
      state: 'permission_error',
      gatewayConnected: errorObj.gatewayConnected ?? true,
      gatewayReachable: errorObj.gatewayConnected ?? true,
      apiKeyValid: errorObj.apiKeyValid ?? true,
      apiKeyAccepted: errorObj.apiKeyValid ?? true,
      isUserAuthenticated: hasAuthSession,
      authSessionStatus: hasAuthSession ? 'authenticated' : 'unauthenticated',
      requiresAuthSession: !hasAuthSession,
      databaseAccessStatus: 'permission_error',
      databaseAccessible: false,
      httpStatus: status ?? 403,
      errorCode: errCode,
      gatewayHttpStatus,
      databaseHttpStatus: stage === 'database' ? status ?? 403 : null,
      gatewayErrorCode: stage === 'gateway' ? errCode : null,
      databaseErrorCode: stage === 'database' ? errCode : null,
      failedStage: stage,
      diagnosticDetails,
      message: hasAuthSession
        ? 'Gateway, API Key, dan sesi login aktif, tetapi akses SELECT ke profil Anda dibatasi oleh izin database atau kebijakan RLS.'
        : 'API Key diterima, tetapi akses tabel profiles dibatasi untuk peran anonim.',
      testedAt,
      tablesCreated: true,
      url,
      source,
    };
  }

  // 4. Penolakan autentikasi / API Key / JWT (401, PGRST301, atau 403 Invalid API Key)
  if (
    isInvalidApiKey ||
    isInvalidJwt ||
    isMissingCredentials ||
    status === 401 ||
    (status === 403 && isInvalidApiKey) ||
    lower.includes('unauthorized')
  ) {
    const errCode = sbErrorCode || rawCode || (status ? `HTTP_${status}` : 'AUTH_ERROR');
    const stage1AlreadyAcceptedKey = stage === 'database' && errorObj.apiKeyValid === true && !isInvalidApiKey;
    const gatewayUp = errorObj.gatewayConnected ?? Boolean(status);
    const isExpired = lower.includes('expired');

    let friendlyMessage = 'Periksa API Key atau token autentikasi. Server Supabase menolak kredensial yang digunakan.';
    if (isInvalidApiKey) {
      friendlyMessage = isMissingCredentials
        ? 'Header apikey tidak ditemukan pada request Supabase.'
        : 'API Key ditolak oleh gateway Supabase (Invalid API Key). Periksa kecocokan VITE_SUPABASE_PUBLISHABLE_KEY.';
    } else if (stage1AlreadyAcceptedKey) {
      friendlyMessage = isExpired
        ? 'Gateway & API Key aktif, tetapi sesi login pengguna sudah kedaluwarsa. Silakan login ulang.'
        : 'Gateway & API Key aktif, tetapi token sesi pengguna ditolak (PGRST301 / HTTP 401). Silakan login ulang ke akun Supabase Anda.';
    } else if (isInvalidJwt) {
      friendlyMessage = 'Token JWT ditolak oleh PostgREST (Invalid JWT / PGRST301). Periksa sesi autentikasi pengguna.';
    }

    return {
      isConfigured: true,
      connected: false,
      state: 'auth_error',
      gatewayConnected: gatewayUp,
      gatewayReachable: gatewayUp,
      apiKeyValid: stage1AlreadyAcceptedKey,
      apiKeyAccepted: stage1AlreadyAcceptedKey,
      isUserAuthenticated: false,
      authSessionStatus: stage1AlreadyAcceptedKey ? (isExpired ? 'expired' : 'invalid') : 'unauthenticated',
      requiresAuthSession: stage1AlreadyAcceptedKey,
      databaseAccessStatus: 'auth_error',
      databaseAccessible: false,
      httpStatus: status ?? 401,
      errorCode: errCode,
      gatewayHttpStatus,
      databaseHttpStatus: stage === 'database' ? status ?? 401 : null,
      gatewayErrorCode: stage === 'gateway' ? errCode : null,
      databaseErrorCode: stage === 'database' ? errCode : null,
      failedStage: stage1AlreadyAcceptedKey ? 'auth' : stage,
      diagnosticDetails,
      message: friendlyMessage,
      testedAt,
      tablesCreated: stage1AlreadyAcceptedKey,
      url,
      source,
    };
  }

  // 5. Kesalahan lain yang tidak termasuk kategori di atas (mis. 500)
  const fallbackErrCode = code || (status ? `HTTP_${status}` : 'UNKNOWN_ERROR');
  return {
    isConfigured: true,
    connected: false,
    state: 'unknown_error',
    gatewayConnected: errorObj.gatewayConnected ?? Boolean(status),
    gatewayReachable: errorObj.gatewayConnected ?? Boolean(status),
    apiKeyValid: errorObj.apiKeyValid ?? false,
    apiKeyAccepted: errorObj.apiKeyValid ?? false,
    isUserAuthenticated: hasAuthSession,
    authSessionStatus: hasAuthSession ? 'authenticated' : 'unauthenticated',
    requiresAuthSession: !hasAuthSession,
    databaseAccessStatus: 'unavailable',
    databaseAccessible: false,
    httpStatus: status,
    errorCode: fallbackErrCode,
    gatewayHttpStatus,
    databaseHttpStatus: stage === 'database' ? status : null,
    gatewayErrorCode: stage === 'gateway' ? fallbackErrCode : null,
    databaseErrorCode: stage === 'database' ? fallbackErrCode : null,
    failedStage: stage,
    diagnosticDetails,
    message: msg || 'Terjadi kesalahan koneksi yang tidak dapat diklasifikasikan. Periksa informasi diagnostik.',
    testedAt,
    tablesCreated: false,
    url,
    source,
  };
}

async function parseSafeErrorBody(response: Response): Promise<{
  message?: string | null;
  code?: string | null;
  details?: string | null;
  hint?: string | null;
  sbErrorCode?: string | null;
}> {
  const sbErrorCode = sanitizeDiagnosticText(
    response.headers.get('sb-error-code') || response.headers.get('x-sb-error-code')
  );

  try {
    const text = await response.text();
    if (!text) return { sbErrorCode };
    try {
      const parsed = JSON.parse(text);
      return {
        message: sanitizeDiagnosticText(
          parsed?.message || parsed?.error_description || parsed?.error || response.statusText
        ),
        code: sanitizeDiagnosticText(parsed?.code ? String(parsed.code) : parsed?.error_code ? String(parsed.error_code) : null),
        details: sanitizeDiagnosticText(parsed?.details),
        hint: sanitizeDiagnosticText(parsed?.hint),
        sbErrorCode,
      };
    } catch {
      return {
        message: sanitizeDiagnosticText(text.slice(0, 220)),
        sbErrorCode,
      };
    }
  } catch {
    return { sbErrorCode };
  }
}

// Menguji koneksi nyata ke Supabase secara bertahap dan terpisah:
// Tahap 1: GET /auth/v1/health (menguji Gateway & Publishable/Anon Key via header apikey, tanpa Bearer)
// Tahap 2: Pemeriksaan Sesi Autentikasi Pengguna via getSession()
// Tahap 3: Jika sesi pengguna aktif, uji GET /rest/v1/profiles?id=eq.<user_id>&select=id,role,is_active&limit=1
//          mengirimkan Authorization: Bearer <user_access_token>. Jika belum login, jangan menganggap
//          tidak adanya akses anonim ke profiles sebagai kegagalan koneksi!
export const testSupabaseConnection = async (
  customUrl?: string,
  customKey?: string
): Promise<SupabaseConnectionStatus> => {
  const testedAt = new Date().toISOString();
  const cfg = getSupabaseConfig();
  const rawCustomUrl = normalizeSupabaseUrl(customUrl);
  const rawCustomKey = cleanCredentialString(customKey);

  const hasCustomInput = customUrl !== undefined || customKey !== undefined;
  const envUrlRaw = getEnvSupabaseUrl();
  const envKeyRaw = getEnvSupabaseKey();

  const customMatchesEnvUrl = !rawCustomUrl ? !envUrlRaw : Boolean(envUrlRaw && rawCustomUrl === envUrlRaw);
  const customMatchesEnvKey = !rawCustomKey ? !envKeyRaw : Boolean(envKeyRaw && rawCustomKey === envKeyRaw);
  const isTestingEnvConfig =
    !hasCustomInput || (cfg.hasEnvConfig && customMatchesEnvUrl && customMatchesEnvKey);

  const targetUrl = isTestingEnvConfig ? (cfg.url || cfg.envUrl) : rawCustomUrl;
  const targetKey = isTestingEnvConfig ? cfg.key : rawCustomKey;

  let effectiveSource: SupabaseConfigResult['source'] = cfg.source;
  if (hasCustomInput && !isTestingEnvConfig) {
    if (cfg.hasEnvConfig && (customMatchesEnvUrl || customMatchesEnvKey)) {
      effectiveSource = 'mixed';
    } else {
      effectiveSource = 'localStorage';
    }
  } else if (isTestingEnvConfig && cfg.hasEnvConfig) {
    effectiveSource = 'env';
  }

  const keyCheck = validateSupabaseKeyDetail(targetKey);
  const apiKeyPresent = Boolean(targetKey) || (isTestingEnvConfig && cfg.apiKeyPresent);
  const apiKeyFormatValid = Boolean(targetKey && keyCheck.valid);

  // 1. Jika Env error sudah terdeteksi dan admin menguji konfigurasi Env
  if (isTestingEnvConfig && cfg.hasEnvConfig && cfg.envError) {
    const isUrlIssue = !validateSupabaseUrlDetail(cfg.envUrl).valid;
    const errCode = isUrlIssue ? 'INVALID_URL' : apiKeyPresent ? 'INVALID_KEY_FORMAT' : 'MISSING_API_KEY';
    return {
      isConfigured: Boolean(cfg.url && cfg.key),
      connected: false,
      state: isUrlIssue ? 'network_error' : 'auth_error',
      gatewayConnected: false,
      gatewayReachable: false,
      apiKeyValid: false,
      apiKeyAccepted: false,
      apiKeyPresent,
      apiKeyFormatValid,
      isUserAuthenticated: false,
      authSessionStatus: 'unauthenticated',
      requiresAuthSession: false,
      databaseAccessStatus: 'unavailable',
      databaseAccessible: false,
      httpStatus: null,
      errorCode: errCode,
      gatewayHttpStatus: null,
      databaseHttpStatus: null,
      gatewayErrorCode: null,
      databaseErrorCode: null,
      failedStage: 'config',
      diagnosticDetails: {
        message: cfg.envError,
        code: errCode,
        details: null,
        hint: null,
        httpStatus: null,
        sbErrorCode: null,
      },
      message: cfg.envError,
      testedAt,
      tablesCreated: false,
      url: cfg.envUrl || undefined,
      source: 'env',
      localConflictWarning: cfg.localConflictWarning,
    };
  }

  if (!targetUrl && !targetKey) {
    const msg =
      cfg.envError ||
      'Belum terkonfigurasi: VITE_SUPABASE_URL dan VITE_SUPABASE_PUBLISHABLE_KEY / VITE_SUPABASE_ANON_KEY belum tersedia.';
    return {
      isConfigured: false,
      connected: false,
      state: 'not_configured',
      gatewayConnected: false,
      gatewayReachable: false,
      apiKeyValid: false,
      apiKeyAccepted: false,
      apiKeyPresent: false,
      apiKeyFormatValid: false,
      isUserAuthenticated: false,
      authSessionStatus: 'unauthenticated',
      requiresAuthSession: false,
      databaseAccessStatus: 'unavailable',
      databaseAccessible: false,
      httpStatus: null,
      errorCode: 'NOT_CONFIGURED',
      gatewayHttpStatus: null,
      databaseHttpStatus: null,
      gatewayErrorCode: null,
      databaseErrorCode: null,
      failedStage: 'config',
      diagnosticDetails: {
        message: msg,
        code: 'NOT_CONFIGURED',
        details: null,
        hint: null,
        httpStatus: null,
        sbErrorCode: null,
      },
      message: msg,
      testedAt,
      tablesCreated: false,
      source: effectiveSource,
      localConflictWarning: cfg.localConflictWarning,
    };
  }

  const urlCheck = validateSupabaseUrlDetail(targetUrl);
  if (!urlCheck.valid) {
    const msg = urlCheck.error || 'Format URL Supabase tidak valid.';
    return {
      isConfigured: Boolean(targetUrl && targetKey),
      connected: false,
      state: 'network_error',
      gatewayConnected: false,
      gatewayReachable: false,
      apiKeyValid: false,
      apiKeyAccepted: false,
      apiKeyPresent,
      apiKeyFormatValid,
      isUserAuthenticated: false,
      authSessionStatus: 'unauthenticated',
      requiresAuthSession: false,
      databaseAccessStatus: 'unavailable',
      databaseAccessible: false,
      httpStatus: null,
      errorCode: 'INVALID_URL',
      gatewayHttpStatus: null,
      databaseHttpStatus: null,
      gatewayErrorCode: null,
      databaseErrorCode: null,
      failedStage: 'config',
      diagnosticDetails: {
        message: msg,
        code: 'INVALID_URL',
        details: null,
        hint: null,
        httpStatus: null,
        sbErrorCode: null,
      },
      message: msg,
      testedAt,
      tablesCreated: false,
      url: targetUrl || undefined,
      source: effectiveSource,
      localConflictWarning: cfg.localConflictWarning,
    };
  }

  if (!targetKey) {
    const msg =
      cfg.envError ||
      'API Key Supabase (VITE_SUPABASE_PUBLISHABLE_KEY / VITE_SUPABASE_ANON_KEY) belum tersedia.';
    return {
      isConfigured: false,
      connected: false,
      state: 'auth_error',
      gatewayConnected: false,
      gatewayReachable: false,
      apiKeyValid: false,
      apiKeyAccepted: false,
      apiKeyPresent: false,
      apiKeyFormatValid: false,
      isUserAuthenticated: false,
      authSessionStatus: 'unauthenticated',
      requiresAuthSession: false,
      databaseAccessStatus: 'unavailable',
      databaseAccessible: false,
      httpStatus: null,
      errorCode: 'MISSING_API_KEY',
      gatewayHttpStatus: null,
      databaseHttpStatus: null,
      gatewayErrorCode: null,
      databaseErrorCode: null,
      failedStage: 'config',
      diagnosticDetails: {
        message: msg,
        code: 'MISSING_API_KEY',
        details: null,
        hint: null,
        httpStatus: null,
        sbErrorCode: null,
      },
      message: msg,
      testedAt,
      tablesCreated: false,
      url: urlCheck.normalizedUrl,
      source: effectiveSource,
      localConflictWarning: cfg.localConflictWarning,
    };
  }

  if (!keyCheck.valid) {
    const msg = keyCheck.error || 'Format API Key Supabase tidak valid.';
    return {
      isConfigured: true,
      connected: false,
      state: 'auth_error',
      gatewayConnected: false,
      gatewayReachable: false,
      apiKeyValid: false,
      apiKeyAccepted: false,
      apiKeyPresent: true,
      apiKeyFormatValid: false,
      isUserAuthenticated: false,
      authSessionStatus: 'unauthenticated',
      requiresAuthSession: false,
      databaseAccessStatus: 'unavailable',
      databaseAccessible: false,
      httpStatus: null,
      errorCode: 'INVALID_KEY_FORMAT',
      gatewayHttpStatus: null,
      databaseHttpStatus: null,
      gatewayErrorCode: null,
      databaseErrorCode: null,
      failedStage: 'config',
      diagnosticDetails: {
        message: msg,
        code: 'INVALID_KEY_FORMAT',
        details: null,
        hint: null,
        httpStatus: null,
        sbErrorCode: null,
      },
      message: msg,
      testedAt,
      tablesCreated: false,
      url: urlCheck.normalizedUrl,
      source: effectiveSource,
      localConflictWarning: cfg.localConflictWarning,
    };
  }

  const matchesActiveConfig =
    cfg.isConfigured &&
    urlCheck.normalizedUrl === cfg.url &&
    targetKey === cfg.key;

  const resolvedSource =
    isTestingEnvConfig && cfg.hasEnvConfig ? 'env' : matchesActiveConfig ? cfg.source : effectiveSource;

  let currentStage: 'gateway' | 'auth' | 'database' = 'gateway';
  let gatewayHttpStatus: number | null = null;
  let gatewayOk = false;
  let hasActiveSession = false;

  try {
    // =========================================================================
    // TAHAP 1: Pengujian Gateway & API Key menggunakan /auth/v1/health
    // Catatan: Endpoint /rest/v1/ (OpenAPI root) tidak kompatibel dengan sb_publishable_.
    // =========================================================================
    const gatewayHeaders = buildSupabaseRestHeaders(targetKey);
    const gatewayResponse = await globalThis.fetch(`${urlCheck.normalizedUrl}/auth/v1/health`, {
      method: 'GET',
      headers: gatewayHeaders,
    });

    gatewayHttpStatus = gatewayResponse.status;

    if (!gatewayResponse.ok) {
      const gatewayBody = await parseSafeErrorBody(gatewayResponse);
      return {
        ...interpretRestError(
          {
            message: gatewayBody.message || gatewayResponse.statusText || `HTTP ${gatewayResponse.status}`,
            code: gatewayBody.code,
            details: gatewayBody.details,
            hint: gatewayBody.hint,
            sbErrorCode: gatewayBody.sbErrorCode,
            status: gatewayResponse.status,
            stage: 'gateway',
            gatewayConnected: gatewayResponse.status < 502,
            gatewayHttpStatus: gatewayResponse.status,
            apiKeyValid: false,
            hasAuthSession: false,
          },
          urlCheck.normalizedUrl,
          resolvedSource,
          testedAt
        ),
        apiKeyPresent: true,
        apiKeyFormatValid: true,
        localConflictWarning: cfg.localConflictWarning,
      };
    }

    gatewayOk = true;
    currentStage = 'auth';

    // =========================================================================
    // TAHAP 2: Pemeriksaan Sesi Autentikasi Pengguna Supabase
    // Tabel profiles diamankan (anon tidak memiliki GRANT SELECT); query profiles
    // HANYA dijalankan apabila terdapat sesi pengguna aktif dengan Bearer access token.
    // =========================================================================
    let activeSessionToken: string | null = null;
    let activeUserId: string | null = null;

    const client = getSupabaseClient();
    if (client && (!hasCustomInput || urlCheck.normalizedUrl === (cfg.url || EXPECTED_SUPABASE_URL))) {
      try {
        const { data: sessionData } = await client.auth.getSession();
        let currentSession = sessionData?.session || null;

        // Jika token hampir/sudah kedaluwarsa dan ada refresh token, coba perbarui sesi sekali
        if (currentSession?.expires_at && currentSession.expires_at * 1000 <= Date.now() + 10_000) {
          try {
            const { data: refreshedData } = await client.auth.refreshSession();
            if (refreshedData?.session?.access_token) {
              currentSession = refreshedData.session;
            }
          } catch {}
        }

        activeSessionToken = currentSession?.access_token || null;
        activeUserId = currentSession?.user?.id || null;
      } catch {
        activeSessionToken = null;
        activeUserId = null;
      }
    }

    // Jika pengguna belum login ke Supabase Auth, hentikan di sini dengan status informatif (BUKAN error koneksi!)
    if (!activeSessionToken || !activeUserId) {
      return {
        isConfigured: true,
        connected: false,
        state: 'auth_required',
        gatewayConnected: true,
        gatewayReachable: true,
        apiKeyValid: true,
        apiKeyAccepted: true,
        apiKeyPresent: true,
        apiKeyFormatValid: true,
        isUserAuthenticated: false,
        authSessionStatus: 'unauthenticated',
        requiresAuthSession: true,
        databaseAccessStatus: 'requires_auth_session',
        databaseAccessible: false,
        httpStatus: gatewayHttpStatus,
        errorCode: null,
        gatewayHttpStatus,
        databaseHttpStatus: null,
        gatewayErrorCode: null,
        databaseErrorCode: null,
        failedStage: null,
        diagnosticDetails: {
          message:
            'Gateway Auth Health dan API Key aktif. Pemeriksaan akses tabel profiles membutuhkan sesi autentikasi pengguna.',
          code: null,
          details: null,
          hint: null,
          httpStatus: gatewayHttpStatus,
          sbErrorCode: null,
        },
        message:
          'Gateway Supabase dan API Key aktif (HTTP 200). Pemeriksaan akses tabel profiles membutuhkan sesi login pengguna Supabase.',
        testedAt,
        tablesCreated: true,
        url: urlCheck.normalizedUrl,
        source: resolvedSource,
        localConflictWarning: cfg.localConflictWarning,
      };
    }

    hasActiveSession = true;
    currentStage = 'database';

    // =========================================================================
    // TAHAP 3: Pengujian Akses SELECT Profil Sendiri Sesuai RLS
    // Endpoint: /rest/v1/profiles?id=eq.<auth.uid()>&select=id,role,is_active&limit=1
    // Header: apikey: [PUBLISHABLE KEY] + Authorization: Bearer [USER ACCESS TOKEN]
    // =========================================================================
    const queryUrl = `${urlCheck.normalizedUrl}/rest/v1/profiles?id=eq.${encodeURIComponent(
      activeUserId
    )}&select=id,role,is_active&limit=1`;

    let dbResponse = await globalThis.fetch(queryUrl, {
      method: 'GET',
      headers: buildSupabaseRestHeaders(targetKey, activeSessionToken),
    });

    // Jika token baru saja expired di server, coba refresh sekali lalu ulangi
    if (dbResponse.status === 401 && client) {
      try {
        const { data: refreshedData } = await client.auth.refreshSession();
        const refreshedToken = refreshedData?.session?.access_token || null;
        if (refreshedToken && refreshedToken !== activeSessionToken) {
          activeSessionToken = refreshedToken;
          dbResponse = await globalThis.fetch(queryUrl, {
            method: 'GET',
            headers: buildSupabaseRestHeaders(targetKey, activeSessionToken),
          });
        }
      } catch {}
    }

    if (dbResponse.ok) {
      const rows = await dbResponse.json().catch(() => null);
      const hasOwnRow = Array.isArray(rows) ? rows.length > 0 : Boolean(rows);
      const baseSuccess = interpretRestError(null, urlCheck.normalizedUrl, resolvedSource, testedAt);
      return {
        ...baseSuccess,
        gatewayHttpStatus,
        databaseHttpStatus: dbResponse.status,
        apiKeyPresent: true,
        apiKeyFormatValid: true,
        message: hasOwnRow
          ? 'Gateway, API Key, sesi autentikasi pengguna, dan akses SELECT profil sendiri berhasil (HTTP 200).'
          : 'Gateway, API Key, sesi autentikasi, dan izin SELECT tabel profiles berhasil (HTTP 200), namun baris profil untuk akun ini belum ditemukan.',
        localConflictWarning: cfg.localConflictWarning,
      };
    }

    const dbBody = await parseSafeErrorBody(dbResponse);
    return {
      ...interpretRestError(
        {
          message: dbBody.message || dbResponse.statusText || `HTTP ${dbResponse.status}`,
          code: dbBody.code,
          details: dbBody.details,
          hint: dbBody.hint,
          sbErrorCode: dbBody.sbErrorCode,
          status: dbResponse.status,
          stage: 'database',
          gatewayConnected: true,
          gatewayHttpStatus,
          gatewayErrorCode: null,
          apiKeyValid: true,
          hasAuthSession: true,
        },
        urlCheck.normalizedUrl,
        resolvedSource,
        testedAt
      ),
      apiKeyPresent: true,
      apiKeyFormatValid: true,
      localConflictWarning: cfg.localConflictWarning,
    };
  } catch (err: any) {
    return {
      ...interpretRestError(
        {
          message: err?.message || 'Failed to fetch',
          code: 'NETWORK_ERROR',
          status: null,
          stage: currentStage,
          gatewayConnected: gatewayOk,
          gatewayHttpStatus,
          apiKeyValid: gatewayOk,
          hasAuthSession: hasActiveSession,
        },
        urlCheck.normalizedUrl,
        resolvedSource,
        testedAt
      ),
      apiKeyPresent: true,
      apiKeyFormatValid: true,
      localConflictWarning: cfg.localConflictWarning,
    };
  }
};

export const REPORT_ATTACHMENTS_BUCKET = 'report-attachments';

export interface UploadAttachmentResult {
  confirmed: boolean;
  storagePath: string;
  url: string;
  previewUrl?: string;
  error?: string;
}

export function getStorageAttachmentPublicUrl(_storagePath?: string): string {
  // Dinonaktifkan untuk kompatibilitas Supabase Private Storage:
  // Foto dengan storagePath wajib menggunakan Signed URL (createSignedAttachmentUrl).
  return '';
}

export async function createSignedAttachmentUrl(
  storagePath: string,
  expiresInSeconds = 900
): Promise<string> {
  const cleanedPath = String(storagePath || '').trim().replace(/^\/+/, '');
  if (!cleanedPath) return '';

  const client = getSupabaseClient();
  if (!client) return '';

  try {
    const { data, error } = await client.storage
      .from(REPORT_ATTACHMENTS_BUCKET)
      .createSignedUrl(cleanedPath, expiresInSeconds);
    if (error || !data?.signedUrl) {
      return '';
    }
    return data.signedUrl;
  } catch {
    return '';
  }
}

export async function resolveAttachmentDisplayUrls(
  attachments: AttachmentFile[],
  expiresInSeconds = 900
): Promise<Record<string, string>> {
  const uniquePaths = Array.from(
    new Set(
      (attachments || [])
        .map((att) => String(att?.storagePath || '').trim())
        .filter(Boolean)
    )
  );
  if (uniquePaths.length === 0) return {};

  const resolved: Record<string, string> = {};
  await Promise.all(
    uniquePaths.map(async (storagePath) => {
      const signed = await createSignedAttachmentUrl(storagePath, expiresInSeconds);
      if (signed) {
        resolved[storagePath] = signed;
      }
    })
  );
  return resolved;
}

export function collectReportRequiredPhotoStoragePaths(
  report: Pick<ReportItem, 'entries' | 'attachments'>
): string[] {
  const paths = new Set<string>();

  if (Array.isArray(report?.attachments)) {
    for (const att of report.attachments) {
      const cleaned = String(att?.storagePath || '').trim();
      if (cleaned && isImageAttachmentFile(att)) {
        paths.add(cleaned);
      }
    }
  }

  if (Array.isArray(report?.entries)) {
    for (const entry of report.entries) {
      if (entry?.mode !== 'checklist' || !Array.isArray(entry?.checklistAnswers)) {
        continue;
      }
      for (const ans of entry.checklistAnswers) {
        if (ans?.answer !== 'ya' || !Array.isArray(ans?.attachments)) {
          continue;
        }
        for (const att of ans.attachments.slice(0, MAX_CHECKLIST_EVIDENCE_PHOTOS)) {
          const cleaned = String(att?.storagePath || '').trim();
          if (cleaned && isImageAttachmentFile(att)) {
            paths.add(cleaned);
          }
        }
      }
    }
  }

  return Array.from(paths);
}

export interface ResolveReportStorageUrlsResult {
  urls: Record<string, string>;
  requiredPhotoPaths: string[];
  failedPhotoPaths: string[];
  allRequiredPhotosResolved: boolean;
  resolvedAt: number;
}

export async function resolveReportStorageUrlsDetailed(
  report: Pick<ReportItem, 'entries' | 'attachments'>,
  expiresInSeconds = 900
): Promise<ResolveReportStorageUrlsResult> {
  const collected: AttachmentFile[] = [];
  if (Array.isArray(report?.attachments)) {
    collected.push(...report.attachments);
  }
  if (Array.isArray(report?.entries)) {
    for (const entry of report.entries) {
      if (Array.isArray(entry?.checklistAnswers)) {
        for (const ans of entry.checklistAnswers) {
          if (Array.isArray(ans?.attachments)) {
            collected.push(...ans.attachments);
          }
        }
      }
    }
  }

  const urls = await resolveAttachmentDisplayUrls(collected, expiresInSeconds);
  const requiredPhotoPaths = collectReportRequiredPhotoStoragePaths(report);
  const failedPhotoPaths = requiredPhotoPaths.filter((path) => !urls[path]);

  return {
    urls,
    requiredPhotoPaths,
    failedPhotoPaths,
    allRequiredPhotosResolved: failedPhotoPaths.length === 0,
    resolvedAt: Date.now(),
  };
}

export async function resolveReportStorageUrls(
  report: Pick<ReportItem, 'entries' | 'attachments'>,
  expiresInSeconds = 900
): Promise<Record<string, string>> {
  const result = await resolveReportStorageUrlsDetailed(report, expiresInSeconds);
  return result.urls;
}

// Helper: Unggah file terkompresi ke Supabase Storage (Bucket: report-attachments)
export async function uploadAttachmentToStorage(
  file: File,
  reportId: string
): Promise<UploadAttachmentResult> {
  const client = getSupabaseClient();
  if (!client) {
    return {
      confirmed: false,
      storagePath: '',
      url: '',
      error: 'Supabase belum terhubung atau belum dikonfigurasi.',
    };
  }

  try {
    if (typeof client.auth?.getSession === 'function') {
      const { data: sessionData, error: sessionErr } = await client.auth.getSession();
      if (sessionErr || !sessionData?.session?.access_token) {
        return {
          confirmed: false,
          storagePath: '',
          url: '',
          error: 'Sesi autentikasi Supabase tidak aktif. Silakan login ulang.',
        };
      }
    }

    const cleanFolder = String(reportId || 'pending')
      .replace(/[^a-zA-Z0-9._-]/g, '_')
      .slice(0, 64);
    const cleanFileName = String(file.name || 'eviden.jpg')
      .replace(/[^a-zA-Z0-9._-]/g, '_')
      .slice(0, 80);
    const uniqueSuffix = Math.random().toString(36).substring(2, 8);
    const filePath = `reports/${cleanFolder}/${Date.now()}_${uniqueSuffix}_${cleanFileName}`;

    const { data: uploadData, error: uploadError } = await client.storage
      .from(REPORT_ATTACHMENTS_BUCKET)
      .upload(filePath, file, {
        cacheControl: '3600',
        contentType: file.type || 'image/jpeg',
        upsert: false,
      });

    if (uploadError || !uploadData?.path) {
      const reason =
        uploadError?.message || 'Supabase Storage tidak mengonfirmasi keberhasilan upload file.';
      console.warn('Gagal upload ke Supabase Storage:', reason);
      return { confirmed: false, storagePath: '', url: '', error: reason };
    }

    const confirmedPath = String(uploadData.path);
    const signedUrl = await createSignedAttachmentUrl(confirmedPath, 3600);

    return {
      confirmed: true,
      storagePath: confirmedPath,
      url: signedUrl,
      previewUrl: signedUrl,
    };
  } catch (err: any) {
    return {
      confirmed: false,
      storagePath: '',
      url: '',
      error: err?.message || 'Error saat upload file ke Supabase Storage',
    };
  }
}

// Konversi format DB Supabase ke ReportItem di UI
export const mapDbReportToReportItem = (row: any): ReportItem => {
  let parsedEntriesRaw: any[] = [];
  if (Array.isArray(row?.entries)) {
    parsedEntriesRaw = row.entries;
  } else if (typeof row?.entries === 'string' && row.entries.trim().startsWith('[')) {
    try {
      const parsed = JSON.parse(row.entries);
      if (Array.isArray(parsed)) parsedEntriesRaw = parsed;
    } catch {}
  }

  const normalizedEntries = parsedEntriesRaw.map((entry, idx) =>
    normalizeJenjangEntry(entry, idx)
  );

  const derivedJenjang =
    (typeof row?.jenjang === 'string' && row.jenjang.trim()) ||
    normalizedEntries
      .map((e) => e.jenjang)
      .filter(Boolean)
      .join(', ');

  const rowCustomCategory =
    typeof row?.custom_category === 'string' && row.custom_category.trim()
      ? row.custom_category.trim()
      : undefined;

  const primaryCustomCategory =
    normalizedEntries.length > 0 && normalizedEntries[0].category === 'lainnya_manual'
      ? normalizedEntries[0].customCategory || rowCustomCategory
      : row?.category === 'lainnya_manual'
      ? rowCustomCategory
      : undefined;

  return {
    id: row.id,
    userId: row.user_id,
    userRole: row.user_role as UserRole,
    title: row.title,
    jenjang: derivedJenjang || '',
    category: row.category,
    customCategory: primaryCustomCategory,
    priority: row.priority,
    location: row.location || '',
    incidentDate: row.incident_date,
    ...(typeof row?.shift === 'string' && row.shift.trim() ? { shift: row.shift.trim() } : {}),
    createdAt: row.created_at,
    description: row.description,
    entries: normalizedEntries,
    status: row.status,
    reporterName: row.reporter_name,
    reporterEmail: row.reporter_email || '',
    reporterDept: row.reporter_dept || '',
    reporterNip: row.reporter_nip || '',
    picName: row.pic_name,
    picRole: row.pic_role,
    picNip: row.pic_nip,
    assignedTo: row.assigned_to,
    attachments: Array.isArray(row.attachments) ? row.attachments : [],
    logs: Array.isArray(row.logs) ? row.logs : [],
    reporterSignature: row.reporter_signature || '',
  };
};

// Konversi ReportItem ke format tabel `reports` Supabase
export const mapReportItemToDbRow = (item: ReportItem, userId: string, userRole: UserRole) => {
  const hasEntries = Array.isArray(item.entries) && item.entries.length > 0;
  const computedJenjang =
    (item.jenjang && item.jenjang.trim()) ||
    (hasEntries
      ? item.entries!
          .map((e) => e.jenjang)
          .filter(Boolean)
          .join(', ')
      : null);

  const computedCustomCategory =
    item.category === 'lainnya_manual'
      ? String(
          item.customCategory ||
            (hasEntries && item.entries![0]?.category === 'lainnya_manual'
              ? item.entries![0]?.customCategory
              : '') ||
            ''
        ).trim() || null
      : null;

  return {
    id: item.id,
    user_id: userId,
    user_role: userRole,
    title: item.title,
    jenjang: computedJenjang || null,
    category: item.category,
    custom_category: computedCustomCategory,
    priority: item.priority,
    description: item.description,
    incident_date: item.incidentDate,
    ...(item.shift && item.shift.trim() ? { shift: item.shift.trim() } : {}),
    location: item.location || '',
    status: item.status,
    reporter_name: item.reporterName,
    reporter_email: item.reporterEmail || '',
    reporter_dept: item.reporterDept || '',
    reporter_nip: item.reporterNip || '',
    pic_name: item.picName || '',
    pic_role: item.picRole || '',
    pic_nip: item.picNip || '',
    assigned_to: item.assignedTo || '',
    attachments: item.attachments || [],
    logs: item.logs || [],
    entries: hasEntries ? item.entries : [],
    reporter_signature: item.reporterSignature || null,
    updated_at: new Date().toISOString(),
  };
};

// Helper nonaktif (kompatibilitas): pencatatan audit laporan kini dilakukan langsung oleh trigger database
// public.audit_report_lifecycle() pada public.reports, sedangkan aksi admin dicatat via service_role / RPC tepercaya.
export async function logAuditEvent(_params: {
  userId?: string;
  userRole?: string;
  userName?: string;
  userEmail?: string;
  action: string;
  entityType?: string;
  resourceType?: string;
  entityId?: string;
  resourceId?: string;
  details?: any;
}): Promise<void> {
  return;
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const normalizeReportUserRole = (role?: string | null): UserRole => {
  const raw = String(role || 'guru').trim().toLowerCase();
  if (raw === 'keamanan') return 'tenaga_keamanan';
  if (
    raw === 'admin' ||
    raw === 'wali_asrama' ||
    raw === 'wali_asuh' ||
    raw === 'guru' ||
    raw === 'tenaga_keamanan' ||
    raw === 'kepala_sekolah'
  ) {
    return raw;
  }
  return 'guru';
};

// Pembentuk ID primer laporan yang unik secara global (UUID v4) agar tidak pernah bentrok antar pengguna
export const generateUniqueReportId = (prefix?: 'draft'): string => {
  let uuid = '';
  try {
    if (typeof globalThis.crypto?.randomUUID === 'function') {
      uuid = globalThis.crypto.randomUUID();
    } else if (typeof globalThis.crypto?.getRandomValues === 'function') {
      const bytes = new Uint8Array(16);
      globalThis.crypto.getRandomValues(bytes);
      bytes[6] = (bytes[6] & 0x0f) | 0x40;
      bytes[8] = (bytes[8] & 0x3f) | 0x80;
      const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
      uuid = `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
    }
  } catch {}

  if (!uuid) {
    const rand = () => Math.floor((1 + Math.random()) * 0x10000).toString(16).substring(1);
    uuid = `${rand()}${rand()}-${rand()}-4${rand().slice(1)}-8${rand().slice(1)}-${rand()}${rand()}${rand()}`;
  }

  return prefix === 'draft' ? `draft-${uuid}` : uuid;
};

export const mapDbNotificationToNotificationItem = (row: any): NotificationItem => {
  const recipientRole = row?.recipient_role
    ? normalizeReportUserRole(row.recipient_role)
    : undefined;
  return {
    id: String(row?.id || ''),
    title: row?.title || 'Pemberitahuan SIBAHAR',
    message: row?.message || '',
    time: row?.created_at ? formatDateTime(String(row.created_at)) : 'Baru saja',
    read: Boolean(row?.is_read ?? row?.read ?? false),
    type: row?.report_id ? 'new_report' : row?.type || 'system',
    reportId: row?.report_id ? String(row.report_id) : undefined,
    recipientId: row?.recipient_id ? String(row.recipient_id) : undefined,
    recipientRole,
  };
};

export const isNotificationVisibleToUser = (
  notif: NotificationItem,
  currentUserId?: string,
  currentRole?: UserRole
): boolean => {
  if (notif.recipientId) {
    return Boolean(currentUserId && notif.recipientId === currentUserId);
  }
  if (notif.recipientRole) {
    return Boolean(
      currentRole &&
        normalizeReportUserRole(notif.recipientRole) === normalizeReportUserRole(currentRole)
    );
  }
  return true;
};

export async function fetchNotificationsFromSupabase(
  client: any,
  currentUserId?: string,
  currentRole?: UserRole
): Promise<{ notifications: NotificationItem[]; error?: string }> {
  if (!client) {
    return { notifications: [], error: 'Klien Supabase tidak tersedia.' };
  }

  try {
    const { data, error } = await client
      .from('notifications')
      .select('*')
      .order('created_at', { ascending: false })
      .limit(50);

    if (error) {
      return { notifications: [], error: error.message || 'Gagal memuat notifikasi.' };
    }

    const mapped = (Array.isArray(data) ? data : [])
      .map(mapDbNotificationToNotificationItem)
      .filter((n) => n.id && isNotificationVisibleToUser(n, currentUserId, currentRole));

    return { notifications: mapped };
  } catch (err: any) {
    return {
      notifications: [],
      error: err?.message || 'Gagal memuat notifikasi dari Supabase.',
    };
  }
}

export async function markNotificationsReadInSupabase(
  client: any,
  notificationIds: string[]
): Promise<{ success: boolean; error?: string }> {
  if (!client) {
    return { success: false, error: 'Klien Supabase tidak tersedia.' };
  }

  const validDbIds = notificationIds.filter((id) => UUID_PATTERN.test(String(id)));
  if (validDbIds.length === 0) {
    return { success: true };
  }

  try {
    const { error } = await client
      .from('notifications')
      .update({ is_read: true })
      .in('id', validDbIds);

    if (error) {
      return { success: false, error: error.message };
    }
    return { success: true };
  } catch (err: any) {
    return { success: false, error: err?.message || 'Gagal memperbarui status notifikasi.' };
  }
}

export interface SubmitReportResult {
  success: boolean;
  report?: ReportItem;
  error?: string;
  warning?: string;
}

const formatSupabaseReportError = (
  err: { message?: string; code?: string; details?: string; hint?: string } | null | undefined,
  fallbackAction: string
): string => {
  if (!err) return `Gagal ${fallbackAction}.`;
  const code = String(err.code || '').toUpperCase();
  const msg = String(err.message || '');
  const lower = msg.toLowerCase();

  if (
    code === '42501' ||
    lower.includes('row-level security') ||
    lower.includes('permission denied')
  ) {
    return `Akses ditolak oleh kebijakan keamanan database (RLS/izin peran) saat ${fallbackAction}. Pastikan akun Anda aktif dan login dengan sesi yang valid.`;
  }
  if (code === '23505' || lower.includes('duplicate key')) {
    return `Terjadi bentrokan ID laporan di database (duplicate key). Silakan kirim ulang laporan.`;
  }
  if (
    (code === 'PGRST204' ||
      code === '42703' ||
      lower.includes('schema cache') ||
      (lower.includes('column') && lower.includes('does not exist'))) &&
    lower.includes('shift')
  ) {
    return 'Kolom "shift" belum tersedia di tabel public.reports Supabase. Jalankan migrasi SQL supabase/migrations/20261127_shift_and_jabatan_tim_piket.sql di Supabase SQL Editor lalu coba kembali.';
  }
  if (lower.includes('failed to fetch') || lower.includes('network')) {
    return `Koneksi ke server Supabase terputus saat ${fallbackAction}. Periksa jaringan internet Anda dan coba lagi.`;
  }
  return msg || `Gagal ${fallbackAction} ke database Supabase.`;
};

export async function submitReportToSupabase(
  client: any,
  newReportData: Omit<ReportItem, 'id' | 'createdAt' | 'logs'>,
  currentUser: UserProfile
): Promise<SubmitReportResult> {
  if (!client) {
    return {
      success: false,
      error: 'Koneksi Supabase belum tersedia. Laporan tidak dapat dikirim sebelum terhubung ke database.',
    };
  }

  if (!currentUser?.id || !UUID_PATTERN.test(currentUser.id)) {
    return {
      success: false,
      error: 'Sesi pengguna Supabase tidak valid. Silakan login ulang sebelum mengirim laporan.',
    };
  }

  try {
    if (typeof client.auth?.getSession === 'function') {
      const { data: sessionData, error: sessionErr } = await client.auth.getSession();
      if (sessionErr || !sessionData?.session?.access_token) {
        return {
          success: false,
          error: 'Sesi autentikasi Supabase telah berakhir. Silakan login ulang.',
        };
      }
    }
  } catch {
    return {
      success: false,
      error: 'Gagal memverifikasi sesi autentikasi Supabase sebelum menyimpan laporan.',
    };
  }

  const cleanedShift = typeof newReportData?.shift === 'string' ? newReportData.shift.trim() : '';
  if (!cleanedShift) {
    return {
      success: false,
      error: 'Shift wajib dipilih sebelum mengirim laporan.',
    };
  }

  const now = new Date();
  const reportId = generateUniqueReportId();
  const normalizedRole = normalizeReportUserRole(currentUser.roleKey);
  const timeFormatted =
    now.toLocaleDateString('id-ID', {
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }) +
    ' ' +
    now.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit' });

  let preparedReportData = { ...newReportData };
  if (Array.isArray(newReportData.entries) && newReportData.entries.length > 0) {
    const entryValidation = validateJenjangEntries(newReportData.entries);
    if (!entryValidation.valid) {
      return {
        success: false,
        error:
          entryValidation.firstErrorMessage ||
          'Isian entri jenjang atau checklist laporan belum lengkap.',
      };
    }

    const summary = buildReportSummariesFromEntries(newReportData.entries);
    preparedReportData = {
      ...preparedReportData,
      jenjang: summary.jenjang,
      category: summary.category,
      customCategory: summary.customCategory,
      priority: summary.priority,
      description: summary.description,
      entries: summary.normalizedEntries,
    };
  }

  const newReport: ReportItem = {
    ...preparedReportData,
    id: reportId,
    userId: currentUser.id,
    userRole: normalizedRole,
    createdAt: now.toISOString(),
    logs: [
      {
        id: `log-${generateUniqueReportId().slice(0, 8)}`,
        timestamp: timeFormatted,
        actor: currentUser.name,
        action: 'Laporan Dibuat',
        note: `Laporan berhasil diajukan oleh ${currentUser.name} (${USER_ROLES[normalizedRole]?.label || currentUser.role}) ke antrean sistem SIBAHAR.`,
      },
    ],
  };

  const precheckError = await precheckReportStudentsBeforeSave(
    client,
    preparedReportData.entries || [],
    []
  );
  if (precheckError) {
    return {
      success: false,
      error: precheckError,
    };
  }

  try {
    const dbPayload = mapReportItemToDbRow(newReport, currentUser.id, normalizedRole);
    const { data, error } = await client
      .from('reports')
      .insert(dbPayload)
      .select('*')
      .single();

    if (error || !data) {
      return {
        success: false,
        error: formatSupabaseReportError(error, 'menyimpan laporan'),
      };
    }

    const savedReport = mapDbReportToReportItem(data);
    const syncResult = await syncReportStudentsInSupabase(client, savedReport);

    if (!syncResult.success) {
      return {
        success: false,
        report: savedReport,
        error:
          syncResult.error ||
          syncResult.warning ||
          'Laporan utama tersimpan, tetapi sinkronisasi keterlibatan siswa gagal. Silakan periksa kembali siswa terkait dan simpan ulang.',
      };
    }

    return {
      success: true,
      report: savedReport,
      ...(syncResult.warning ? { warning: syncResult.warning } : {}),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseReportError(err, 'menyimpan laporan'),
    };
  }
}

export interface FetchNotificationReportResult {
  success: boolean;
  report?: ReportItem;
  fromDatabase?: boolean;
  error?: string;
}

export async function resolveReportForNotification(
  client: any,
  localReports: ReportItem[],
  reportId: string
): Promise<FetchNotificationReportResult> {
  const cleanedId = String(reportId || '').trim();
  if (!cleanedId) {
    return {
      success: false,
      error: 'Notifikasi ini tidak memiliki ID laporan yang valid.',
    };
  }

  const localMatch = localReports.find((r) => r.id === cleanedId);
  if (localMatch) {
    return {
      success: true,
      report: localMatch,
      fromDatabase: false,
    };
  }

  if (!client) {
    return {
      success: false,
      error: 'Koneksi Supabase tidak tersedia untuk mengambil detail laporan.',
    };
  }

  try {
    const { data, error } = await client
      .from('reports')
      .select('*')
      .eq('id', cleanedId)
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseReportError(error, `membuka laporan (${cleanedId})`),
      };
    }

    if (!data) {
      return {
        success: false,
        error: `Laporan dengan ID ${cleanedId} tidak ditemukan di database atau Anda tidak memiliki hak akses untuk melihatnya.`,
      };
    }

    return {
      success: true,
      report: mapDbReportToReportItem(data),
      fromDatabase: true,
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseReportError(err, `membuka laporan (${cleanedId})`),
    };
  }
}

async function ensureActiveSupabaseSession(client: any): Promise<string | null> {
  if (!client) {
    return 'Koneksi Supabase belum tersedia. Perubahan tidak dapat disimpan ke database.';
  }
  try {
    if (typeof client.auth?.getSession === 'function') {
      const { data: sessionData, error: sessionErr } = await client.auth.getSession();
      if (sessionErr || !sessionData?.session?.access_token) {
        return 'Sesi autentikasi Supabase telah berakhir. Silakan login ulang sebelum menyimpan perubahan.';
      }
    }
  } catch {
    return 'Gagal memverifikasi sesi autentikasi Supabase sebelum menyimpan perubahan.';
  }
  return null;
}

export async function updateReportInSupabase(
  client: any,
  updatedReport: ReportItem,
  actorUser?: UserProfile
): Promise<SubmitReportResult> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  const reportId = String(updatedReport?.id || '').trim();
  if (!reportId) {
    return { success: false, error: 'ID laporan tidak valid untuk diperbarui.' };
  }

  const effectiveUserId = String(updatedReport.userId || actorUser?.id || '').trim();
  if (!effectiveUserId || !UUID_PATTERN.test(effectiveUserId)) {
    return {
      success: false,
      error: 'Pemilik laporan pada sesi Supabase tidak valid. Silakan muat ulang atau login ulang.',
    };
  }

  const effectiveRole = normalizeReportUserRole(updatedReport.userRole || actorUser?.roleKey);

  let preparedReport: ReportItem = { ...updatedReport };
  if (Array.isArray(updatedReport.entries) && updatedReport.entries.length > 0) {
    const validation = validateJenjangEntries(updatedReport.entries);
    if (!validation.valid) {
      return {
        success: false,
        error:
          validation.firstErrorMessage ||
          'Isian entri jenjang atau checklist laporan belum lengkap.',
      };
    }

    const summary = buildReportSummariesFromEntries(updatedReport.entries);
    preparedReport = {
      ...preparedReport,
      jenjang: summary.jenjang,
      category: summary.category,
      customCategory: summary.customCategory,
      priority: summary.priority,
      description: summary.description,
      entries: summary.normalizedEntries,
    };
  } else {
    preparedReport = {
      ...preparedReport,
      customCategory:
        preparedReport.category === 'lainnya_manual'
          ? String(preparedReport.customCategory || '').trim() || undefined
          : undefined,
    };
  }

  if (Array.isArray(preparedReport.entries) && preparedReport.entries.length > 0) {
    const existingKeys = await fetchExistingReportStudentKeys(client, reportId);
    const precheckError = await precheckReportStudentsBeforeSave(
      client,
      preparedReport.entries,
      existingKeys
    );
    if (precheckError) {
      return {
        success: false,
        error: precheckError,
      };
    }
  }

  try {
    const dbPayload = mapReportItemToDbRow(preparedReport, effectiveUserId, effectiveRole);
    const { data, error } = await client
      .from('reports')
      .update(dbPayload)
      .eq('id', reportId)
      .select('*')
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseReportError(error, 'memperbarui laporan'),
      };
    }

    if (!data) {
      return {
        success: false,
        error:
          'Perubahan laporan tidak dikonfirmasi oleh database Supabase (data tidak ditemukan atau akses ditolak).',
      };
    }

    const savedReport = mapDbReportToReportItem(data);
    const syncResult = await syncReportStudentsInSupabase(client, savedReport);

    if (!syncResult.success) {
      return {
        success: false,
        report: savedReport,
        error:
          syncResult.error ||
          syncResult.warning ||
          'Perubahan laporan utama tersimpan, tetapi sinkronisasi keterlibatan siswa gagal. Silakan periksa kembali siswa terkait dan simpan ulang.',
      };
    }

    return {
      success: true,
      report: savedReport,
      ...(syncResult.warning ? { warning: syncResult.warning } : {}),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseReportError(err, 'memperbarui laporan'),
    };
  }
}

export async function updateReportStatusInSupabase(
  client: any,
  currentReport: ReportItem,
  newStatus: ReportStatus,
  currentUser: UserProfile,
  note?: string
): Promise<SubmitReportResult> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  const reportId = String(currentReport?.id || '').trim();
  if (!reportId) {
    return { success: false, error: 'ID laporan tidak valid untuk pembaruan status.' };
  }

  const now = new Date();
  const timeFormatted =
    now.toLocaleDateString('id-ID', {
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }) +
    ' ' +
    now.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit' });

  let actionLabel = 'Pembaruan Status';
  if (newStatus === 'diproses') actionLabel = 'Sedang Ditangani';
  if (newStatus === 'selesai') actionLabel = 'Kasus Selesai / Teratasi';
  if (newStatus === 'ditolak') actionLabel = 'Laporan Ditolak / Dibatalkan';

  const existingLogs = Array.isArray(currentReport.logs) ? currentReport.logs : [];
  const nextLogs = [
    ...existingLogs,
    {
      id: `log-${generateUniqueReportId().slice(0, 8)}`,
      timestamp: timeFormatted,
      actor: currentUser?.name || 'Petugas',
      action: actionLabel,
      note: note?.trim() || undefined,
    },
  ];

  try {
    const { data, error } = await client
      .from('reports')
      .update({
        status: newStatus,
        logs: nextLogs,
        updated_at: now.toISOString(),
      })
      .eq('id', reportId)
      .select('*')
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseReportError(error, 'memperbarui status laporan'),
      };
    }

    if (!data) {
      return {
        success: false,
        error:
          'Pembaruan status laporan tidak dikonfirmasi oleh database Supabase (data tidak ditemukan atau akses ditolak).',
      };
    }

    return {
      success: true,
      report: mapDbReportToReportItem(data),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseReportError(err, 'memperbarui status laporan'),
    };
  }
}

export async function addReportNoteInSupabase(
  client: any,
  currentReport: ReportItem,
  note: string,
  currentUser: UserProfile
): Promise<SubmitReportResult> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  const reportId = String(currentReport?.id || '').trim();
  const trimmedNote = String(note || '').trim();
  if (!reportId) {
    return { success: false, error: 'ID laporan tidak valid.' };
  }
  if (!trimmedNote) {
    return { success: false, error: 'Catatan tindak lanjut tidak boleh kosong.' };
  }

  const now = new Date();
  const timeFormatted =
    now.toLocaleDateString('id-ID', {
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }) +
    ' ' +
    now.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit' });

  const existingLogs = Array.isArray(currentReport.logs) ? currentReport.logs : [];
  const nextLogs = [
    ...existingLogs,
    {
      id: `log-${generateUniqueReportId().slice(0, 8)}`,
      timestamp: timeFormatted,
      actor: currentUser?.name || 'Petugas',
      action: 'Catatan Tindak Lanjut',
      note: trimmedNote,
    },
  ];

  try {
    const { data, error } = await client
      .from('reports')
      .update({
        logs: nextLogs,
        updated_at: now.toISOString(),
      })
      .eq('id', reportId)
      .select('*')
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseReportError(error, 'menambahkan catatan laporan'),
      };
    }

    if (!data) {
      return {
        success: false,
        error:
          'Penambahan catatan tidak dikonfirmasi oleh database Supabase (data tidak ditemukan atau akses ditolak).',
      };
    }

    return {
      success: true,
      report: mapDbReportToReportItem(data),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseReportError(err, 'menambahkan catatan laporan'),
    };
  }
}

export interface DeleteReportResult {
  success: boolean;
  deletedId?: string;
  error?: string;
}

export interface DeleteReportsBulkResult {
  success: boolean;
  deletedIds: string[];
  error?: string;
}

export async function deleteReportInSupabase(
  client: any,
  targetReport: Pick<ReportItem, 'id' | 'status' | 'userId'>,
  currentUser: UserProfile
): Promise<DeleteReportResult> {
  const permission = canDeleteReport(targetReport, currentUser);
  if (!permission.allowed) {
    return {
      success: false,
      error:
        permission.reason ||
        'Anda tidak memiliki izin untuk menghapus laporan ini.',
    };
  }

  const reportId = String(targetReport?.id || '').trim();
  if (!reportId) {
    return {
      success: false,
      error: 'ID laporan tidak valid untuk dihapus.',
    };
  }

  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  try {
    const { data, error } = await client
      .from('reports')
      .delete()
      .eq('id', reportId)
      .select('id')
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseReportError(error, 'menghapus laporan'),
      };
    }

    if (!data?.id) {
      return {
        success: false,
        error:
          'Penghapusan laporan ditolak oleh kebijakan database atau laporan sudah tidak tersedia.',
      };
    }

    return {
      success: true,
      deletedId: String(data.id),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseReportError(err, 'menghapus laporan'),
    };
  }
}

export async function deleteReportsInSupabase(
  client: any,
  candidateReports: Array<Pick<ReportItem, 'id' | 'status' | 'userId'>>,
  currentUser: UserProfile
): Promise<DeleteReportsBulkResult> {
  const eligible = (candidateReports || []).filter(
    (r) => canDeleteReport(r, currentUser).allowed
  );

  if (eligible.length === 0) {
    return {
      success: false,
      deletedIds: [],
      error:
        'Tidak ada laporan yang memenuhi syarat penghapusan (hanya laporan milik Anda yang berstatus Selesai yang boleh dihapus).',
    };
  }

  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, deletedIds: [], error: sessionErr };
  }

  const eligibleIds = eligible.map((r) => r.id).filter(Boolean);

  try {
    const { data, error } = await client
      .from('reports')
      .delete()
      .in('id', eligibleIds)
      .select('id');

    if (error) {
      return {
        success: false,
        deletedIds: [],
        error: formatSupabaseReportError(error, 'menghapus kumpulan laporan'),
      };
    }

    const deletedIds = Array.isArray(data)
      ? data.map((row: any) => String(row?.id || '')).filter(Boolean)
      : [];

    if (deletedIds.length === 0) {
      return {
        success: false,
        deletedIds: [],
        error:
          'Tidak ada laporan yang berhasil dihapus dari database Supabase (akses ditolak oleh kebijakan RLS atau data tidak ditemukan).',
      };
    }

    return {
      success: true,
      deletedIds,
    };
  } catch (err: any) {
    return {
      success: false,
      deletedIds: [],
      error: formatSupabaseReportError(err, 'menghapus kumpulan laporan'),
    };
  }
}

// =========================================================================
// MANAJEMEN DATA SISWA & RIWAYAT KEJADIAN SISWA (RELASIONAL)
// =========================================================================

const isMissingStudentTableError = (err: any): boolean => {
  const code = String(err?.code || '').toUpperCase();
  const msg = String(err?.message || '').toLowerCase();
  return (
    code === '42P01' ||
    code === 'PGRST205' ||
    msg.includes('could not find the table') ||
    (msg.includes('relation') && msg.includes('does not exist'))
  );
};

const formatSupabaseStudentError = (
  err: { message?: string; code?: string; details?: string } | null | undefined,
  fallbackAction: string
): string => {
  if (!err) return `Gagal ${fallbackAction}.`;
  if (isMissingStudentTableError(err)) {
    return 'Tabel public.students atau public.report_students belum tersedia di Supabase. Jalankan migrasi SQL supabase/migrations/20261203_students_and_report_students.sql di Supabase SQL Editor lalu coba kembali.';
  }
  const code = String(err.code || '').toUpperCase();
  const msg = String(err.message || '');
  const lower = msg.toLowerCase();

  if (
    code === '42501' ||
    lower.includes('row-level security') ||
    lower.includes('permission denied')
  ) {
    return `Akses ditolak oleh kebijakan keamanan database (RLS) saat ${fallbackAction}. Pastikan Anda login dengan hak akses yang sesuai.`;
  }
  if (code === '23505' || lower.includes('duplicate key') || lower.includes('idx_students_unique_identity')) {
    return 'Siswa dengan kombinasi Nama Lengkap, Jenis Kelamin, Jenjang, dan Kelas yang sama sudah terdaftar di database.';
  }
  if (code === '23503' || lower.includes('foreign key')) {
    return 'Referensi relasi database menolak operasi ini. Pastikan migrasi SQL terbaru SIBAHAR sudah diterapkan di Supabase.';
  }
  if (lower.includes('failed to fetch') || lower.includes('network')) {
    return `Koneksi ke server Supabase terputus saat ${fallbackAction}.`;
  }
  return msg || `Gagal ${fallbackAction} ke database Supabase.`;
};

export interface StudentMutationPayload {
  fullName: string;
  gender: StudentGender;
  jenjang: JenjangType;
  kelas: string;
  isActive?: boolean;
}

export interface StudentOperationResult {
  success: boolean;
  student?: StudentRecord;
  error?: string;
}

export interface BulkStudentImportResult {
  success: boolean;
  insertedStudents: StudentRecord[];
  failedRows: Array<{ index: number; fullName: string; reason: string }>;
  error?: string;
}

export const mapDbStudentToStudentRecord = (row: any): StudentRecord => {
  const gender = normalizeStudentGender(row?.gender) || 'Laki-laki';
  const jenjang = normalizeJenjangType(row?.jenjang) || 'SRD';
  return {
    id: String(row?.id || ''),
    fullName: normalizeTextWhitespace(String(row?.full_name || row?.fullName || '')),
    gender,
    jenjang,
    kelas: normalizeTextWhitespace(String(row?.kelas || '')),
    isActive: row?.is_active !== false,
    createdAt: row?.created_at ? String(row.created_at) : new Date().toISOString(),
    updatedAt: row?.updated_at ? String(row.updated_at) : new Date().toISOString(),
  };
};

export async function fetchStudentsFromSupabase(
  client: any
): Promise<{ students: StudentRecord[]; tableMissing?: boolean; error?: string }> {
  if (!client) {
    return { students: [], error: 'Klien Supabase tidak tersedia.' };
  }

  try {
    const { data, error } = await client
      .from('students')
      .select('*')
      .order('jenjang', { ascending: true })
      .order('kelas', { ascending: true })
      .order('full_name', { ascending: true });

    if (error) {
      if (isMissingStudentTableError(error)) {
        return {
          students: [],
          tableMissing: true,
          error: formatSupabaseStudentError(error, 'memuat data siswa'),
        };
      }
      return {
        students: [],
        error: formatSupabaseStudentError(error, 'memuat data siswa'),
      };
    }

    const students = (Array.isArray(data) ? data : [])
      .map(mapDbStudentToStudentRecord)
      .filter((s) => Boolean(s.id && s.fullName));

    return { students };
  } catch (err: any) {
    return {
      students: [],
      error: formatSupabaseStudentError(err, 'memuat data siswa'),
    };
  }
}

export async function createStudentInSupabase(
  client: any,
  payload: StudentMutationPayload,
  actorUserId?: string
): Promise<StudentOperationResult> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  const fullName = normalizeTextWhitespace(payload.fullName);
  const gender = normalizeStudentGender(payload.gender);
  const jenjang = normalizeJenjangType(payload.jenjang);
  const kelas = normalizeTextWhitespace(payload.kelas);

  if (!fullName || !gender || !jenjang || !kelas) {
    return {
      success: false,
      error: 'Nama Lengkap, Jenis Kelamin, Jenjang, dan Kelas wajib diisi.',
    };
  }

  try {
    const { data, error } = await client
      .from('students')
      .insert({
        full_name: fullName,
        gender,
        jenjang,
        kelas,
        is_active: payload.isActive !== false,
        created_by: actorUserId && UUID_PATTERN.test(actorUserId) ? actorUserId : null,
        updated_by: actorUserId && UUID_PATTERN.test(actorUserId) ? actorUserId : null,
        updated_at: new Date().toISOString(),
      })
      .select('*')
      .single();

    if (error || !data) {
      return {
        success: false,
        error: formatSupabaseStudentError(error, 'menambahkan data siswa'),
      };
    }

    return {
      success: true,
      student: mapDbStudentToStudentRecord(data),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseStudentError(err, 'menambahkan data siswa'),
    };
  }
}

export async function updateStudentInSupabase(
  client: any,
  studentId: string,
  payload: StudentMutationPayload,
  actorUserId?: string
): Promise<StudentOperationResult> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  const cleanedId = String(studentId || '').trim();
  if (!cleanedId || !UUID_PATTERN.test(cleanedId)) {
    return { success: false, error: 'ID siswa tidak valid.' };
  }

  const fullName = normalizeTextWhitespace(payload.fullName);
  const gender = normalizeStudentGender(payload.gender);
  const jenjang = normalizeJenjangType(payload.jenjang);
  const kelas = normalizeTextWhitespace(payload.kelas);

  if (!fullName || !gender || !jenjang || !kelas) {
    return {
      success: false,
      error: 'Nama Lengkap, Jenis Kelamin, Jenjang, dan Kelas wajib diisi.',
    };
  }

  try {
    const updateBody: Record<string, any> = {
      full_name: fullName,
      gender,
      jenjang,
      kelas,
      updated_by: actorUserId && UUID_PATTERN.test(actorUserId) ? actorUserId : null,
      updated_at: new Date().toISOString(),
    };
    if (typeof payload.isActive === 'boolean') {
      updateBody.is_active = payload.isActive;
    }

    const { data, error } = await client
      .from('students')
      .update(updateBody)
      .eq('id', cleanedId)
      .select('*')
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseStudentError(error, 'memperbarui data siswa'),
      };
    }

    if (!data) {
      return {
        success: false,
        error: 'Perubahan data siswa tidak dikonfirmasi oleh database (akses ditolak atau data tidak ditemukan).',
      };
    }

    return {
      success: true,
      student: mapDbStudentToStudentRecord(data),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseStudentError(err, 'memperbarui data siswa'),
    };
  }
}

export async function toggleStudentStatusInSupabase(
  client: any,
  studentId: string,
  isActive: boolean,
  actorUserId?: string
): Promise<StudentOperationResult> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  const cleanedId = String(studentId || '').trim();
  if (!cleanedId || !UUID_PATTERN.test(cleanedId)) {
    return { success: false, error: 'ID siswa tidak valid.' };
  }

  try {
    const { data, error } = await client
      .from('students')
      .update({
        is_active: Boolean(isActive),
        updated_by: actorUserId && UUID_PATTERN.test(actorUserId) ? actorUserId : null,
        updated_at: new Date().toISOString(),
      })
      .eq('id', cleanedId)
      .select('*')
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseStudentError(error, 'mengubah status aktif siswa'),
      };
    }

    if (!data) {
      return {
        success: false,
        error: 'Status siswa gagal diperbarui (data tidak ditemukan atau akses ditolak).',
      };
    }

    return {
      success: true,
      student: mapDbStudentToStudentRecord(data),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseStudentError(err, 'mengubah status aktif siswa'),
    };
  }
}

export async function deleteStudentInSupabase(
  client: any,
  studentId: string
): Promise<{ success: boolean; deletedId?: string; error?: string }> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, error: sessionErr };
  }

  const cleanedId = String(studentId || '').trim();
  if (!cleanedId || !UUID_PATTERN.test(cleanedId)) {
    return { success: false, error: 'ID siswa tidak valid.' };
  }

  try {
    const { data, error } = await client
      .from('students')
      .delete()
      .eq('id', cleanedId)
      .select('id')
      .maybeSingle();

    if (error) {
      return {
        success: false,
        error: formatSupabaseStudentError(error, 'menghapus permanen data siswa'),
      };
    }

    if (!data) {
      return {
        success: false,
        error:
          'Penghapusan permanen siswa tidak dikonfirmasi oleh database (akses ditolak atau data siswa tidak ditemukan).',
      };
    }

    return {
      success: true,
      deletedId: String(data.id || cleanedId),
    };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseStudentError(err, 'menghapus permanen data siswa'),
    };
  }
}

export async function bulkImportStudentsToSupabase(
  client: any,
  rows: Array<{ fullName: string; gender: StudentGender; jenjang: JenjangType; kelas: string }>,
  actorUserId?: string
): Promise<BulkStudentImportResult> {
  const sessionErr = await ensureActiveSupabaseSession(client);
  if (sessionErr) {
    return { success: false, insertedStudents: [], failedRows: [], error: sessionErr };
  }

  if (!Array.isArray(rows) || rows.length === 0) {
    return {
      success: false,
      insertedStudents: [],
      failedRows: [],
      error: 'Tidak ada baris siswa valid yang dipilih untuk disimpan.',
    };
  }

  const actorUuid = actorUserId && UUID_PATTERN.test(actorUserId) ? actorUserId : null;
  const nowIso = new Date().toISOString();

  // Deduplikasi tambahan sebelum insert
  const seenKeys = new Set<string>();
  const dbRows: Array<{
    full_name: string;
    gender: StudentGender;
    jenjang: JenjangType;
    kelas: string;
    is_active: boolean;
    created_by: string | null;
    updated_by: string | null;
    updated_at: string;
  }> = [];

  for (const row of rows) {
    const key = normalizeStudentIdentityKey(row);
    if (seenKeys.has(key)) continue;
    seenKeys.add(key);
    dbRows.push({
      full_name: normalizeTextWhitespace(row.fullName),
      gender: row.gender,
      jenjang: row.jenjang,
      kelas: normalizeTextWhitespace(row.kelas),
      is_active: true,
      created_by: actorUuid,
      updated_by: actorUuid,
      updated_at: nowIso,
    });
  }

  try {
    const { data, error } = await client
      .from('students')
      .insert(dbRows)
      .select('*');

    if (!error && Array.isArray(data)) {
      return {
        success: true,
        insertedStudents: data.map(mapDbStudentToStudentRecord),
        failedRows: [],
      };
    }

    // Jika batch insert ditolak (misal 1 duplikat di database), fallback ke insert per baris agar yang valid tetap masuk
    if (error && !isMissingStudentTableError(error) && String(error.code || '') !== '42501') {
      const insertedStudents: StudentRecord[] = [];
      const failedRows: Array<{ index: number; fullName: string; reason: string }> = [];

      for (let i = 0; i < dbRows.length; i++) {
        const singleRow = dbRows[i];
        const singleRes = await client
          .from('students')
          .insert(singleRow)
          .select('*')
          .single();

        if (singleRes.error || !singleRes.data) {
          failedRows.push({
            index: i,
            fullName: singleRow.full_name,
            reason: formatSupabaseStudentError(singleRes.error, 'menyimpan baris siswa'),
          });
        } else {
          insertedStudents.push(mapDbStudentToStudentRecord(singleRes.data));
        }
      }

      return {
        success: insertedStudents.length > 0,
        insertedStudents,
        failedRows,
        ...(insertedStudents.length === 0 && failedRows[0]
          ? { error: failedRows[0].reason }
          : {}),
      };
    }

    return {
      success: false,
      insertedStudents: [],
      failedRows: [],
      error: formatSupabaseStudentError(error, 'mengimpor data siswa'),
    };
  } catch (err: any) {
    return {
      success: false,
      insertedStudents: [],
      failedRows: [],
      error: formatSupabaseStudentError(err, 'mengimpor data siswa'),
    };
  }
}

export const mapDbReportStudentToHistoryRecord = (
  row: any
): StudentIncidentHistoryRecord => {
  const category = normalizeStudentIncidentCategory(row?.incident_category) || 'Lainnya';
  const jenjang = normalizeJenjangType(row?.jenjang) || 'SRD';
  const gender = normalizeStudentGender(row?.student_gender_snapshot) || 'Laki-laki';
  const parsedQIdx = Number(row?.question_index);
  const questionIndex = Number.isFinite(parsedQIdx) && parsedQIdx > 0 ? parsedQIdx : undefined;
  const questionEntryId =
    typeof row?.question_entry_id === 'string' && row.question_entry_id.trim()
      ? row.question_entry_id.trim()
      : undefined;
  return {
    id: String(row?.id || ''),
    reportId: String(row?.report_id || ''),
    reportNumberSnapshot:
      typeof row?.report_number_snapshot === 'string' && row.report_number_snapshot.trim()
        ? row.report_number_snapshot.trim()
        : undefined,
    reportTitleSnapshot:
      typeof row?.report_title_snapshot === 'string' && row.report_title_snapshot.trim()
        ? row.report_title_snapshot.trim()
        : undefined,
    reportStatusSnapshot:
      typeof row?.report_status_snapshot === 'string' && row.report_status_snapshot.trim()
        ? row.report_status_snapshot.trim()
        : undefined,
    entryId: String(row?.entry_id || ''),
    ...(questionIndex ? { questionIndex } : {}),
    ...(questionEntryId ? { questionEntryId } : {}),
    studentId: String(row?.student_id || ''),
    studentName: normalizeTextWhitespace(String(row?.student_name_snapshot || '')),
    gender,
    jenjang,
    kelas: normalizeTextWhitespace(String(row?.kelas_snapshot || '')),
    incidentCategory: category,
    customCategory:
      category === 'Lainnya' && typeof row?.custom_category === 'string'
        ? normalizeTextWhitespace(row.custom_category)
        : undefined,
    description: String(row?.incident_description || '').trim(),
    followUp:
      typeof row?.follow_up === 'string' && row.follow_up.trim()
        ? row.follow_up.trim()
        : undefined,
    incidentDate: String(row?.incident_date || '').trim(),
    shift: typeof row?.shift === 'string' && row.shift.trim() ? row.shift.trim() : undefined,
    reporterId: String(row?.reporter_id || ''),
    reporterName: String(row?.reporter_name || '').trim() || 'Petugas',
    createdAt: row?.created_at ? String(row.created_at) : new Date().toISOString(),
  };
};

export async function fetchReportStudentIncidentsFromSupabase(
  client: any
): Promise<{ incidents: StudentIncidentHistoryRecord[]; tableMissing?: boolean; error?: string }> {
  if (!client) {
    return { incidents: [], error: 'Klien Supabase tidak tersedia.' };
  }

  try {
    const { data, error } = await client
      .from('report_students')
      .select('*')
      .order('incident_date', { ascending: false })
      .order('created_at', { ascending: false });

    if (error) {
      if (isMissingStudentTableError(error)) {
        return {
          incidents: [],
          tableMissing: true,
          error: formatSupabaseStudentError(error, 'memuat riwayat kejadian siswa'),
        };
      }
      return {
        incidents: [],
        error: formatSupabaseStudentError(error, 'memuat riwayat kejadian siswa'),
      };
    }

    const incidents = (Array.isArray(data) ? data : [])
      .map(mapDbReportStudentToHistoryRecord)
      .filter((item) => Boolean(item.id && item.reportId && item.studentId));

    return { incidents };
  } catch (err: any) {
    return {
      incidents: [],
      error: formatSupabaseStudentError(err, 'memuat riwayat kejadian siswa'),
    };
  }
}

function isMissingQuestionIndexColumnError(error: any): boolean {
  if (!error) return false;
  const code = String(error?.code || '');
  const msg = String(error?.message || '').toLowerCase();
  return (
    code === '42703' ||
    code === 'PGRST204' ||
    msg.includes('question_index') ||
    msg.includes('question_entry_id')
  );
}

function isMissingFollowUpColumnError(error: any): boolean {
  if (!error) return false;
  const code = String(error?.code || '');
  const msg = String(error?.message || '').toLowerCase();
  return (code === '42703' || code === 'PGRST204') && msg.includes('follow_up');
}

function isMissingSyncReportStudentsRpcError(error: any): boolean {
  if (!error) return false;
  const code = String(error?.code || '').toUpperCase();
  const msg = String(error?.message || '').toLowerCase();
  return (
    code === 'PGRST202' ||
    code === '42883' ||
    (msg.includes('sync_report_students_for_report') &&
      (msg.includes('could not find') || msg.includes('does not exist')))
  );
}

export function buildReportStudentLinkKey(
  entryId: string,
  studentId: string,
  questionIndex?: number | null,
  supportsQuestionIndex = true
): string {
  const cleanEntry = String(entryId || '').trim();
  const cleanStudent = String(studentId || '').trim();
  if (!supportsQuestionIndex) {
    return `${cleanEntry}::${cleanStudent}`;
  }
  const parsed = Number(questionIndex);
  const qIdx = Number.isFinite(parsed) && parsed > 0 ? Math.trunc(parsed) : 0;
  return `${cleanEntry}::q${qIdx}::${cleanStudent}`;
}

export async function fetchExistingReportStudentKeys(
  client: any,
  reportId: string
): Promise<string[]> {
  if (!client || !reportId) return [];
  try {
    const probe = await client
      .from('report_students')
      .select('entry_id, student_id, question_index')
      .eq('report_id', reportId);

    if (!probe.error && Array.isArray(probe.data)) {
      return probe.data.map((row: any) =>
        buildReportStudentLinkKey(row.entry_id, row.student_id, row.question_index, true)
      );
    }

    if (probe.error && isMissingQuestionIndexColumnError(probe.error)) {
      const { data, error } = await client
        .from('report_students')
        .select('entry_id, student_id')
        .eq('report_id', reportId);

      if (error || !Array.isArray(data)) return [];
      return data.map((row: any) =>
        buildReportStudentLinkKey(row.entry_id, row.student_id, 0, false)
      );
    }

    return [];
  } catch {
    return [];
  }
}

export async function precheckReportStudentsBeforeSave(
  client: any,
  entries: ReportItem['entries'],
  existingKeys: string[]
): Promise<string | null> {
  const involved = getReportInvolvedStudents({ entries });
  if (involved.length === 0) return null;

  // Pastikan semua studentId berbentuk UUID valid (memastikan dipilih dari master siswa)
  const invalidIdItem = involved.find((row) => !UUID_PATTERN.test(row.item.studentId));
  if (invalidIdItem) {
    return `Siswa "${invalidIdItem.item.studentName || 'Tanpa Nama'}" harus dipilih dari daftar master siswa aktif SIBAHAR.`;
  }

  try {
    const tableCheck = await client.from('report_students').select('id').limit(0);
    if (tableCheck.error) {
      return formatSupabaseStudentError(tableCheck.error, 'memeriksa tabel riwayat siswa');
    }

    const existingSet = new Set(existingKeys);
    const hasPerQuestionKeys = existingKeys.some((k) => k.includes('::q'));
    const resolveLinkKey = (row: (typeof involved)[number]) =>
      buildReportStudentLinkKey(
        row.entryId,
        row.item.studentId,
        row.questionIndex,
        hasPerQuestionKeys
      );

    const targetKeySet = new Set(involved.map(resolveLinkKey));
    const promotedKeys = new Set<string>();

    if (hasPerQuestionKeys) {
      const newQnByEntryStudent = new Map<string, string[]>();
      for (const row of involved) {
        const qIdx =
          Number.isFinite(Number(row.questionIndex)) && Number(row.questionIndex) > 0
            ? Math.trunc(Number(row.questionIndex))
            : 0;
        if (qIdx <= 0) continue;
        const linkKey = resolveLinkKey(row);
        if (existingSet.has(linkKey)) continue;
        const pairKey = `${row.entryId}::${row.item.studentId}`;
        const list = newQnByEntryStudent.get(pairKey) || [];
        list.push(linkKey);
        newQnByEntryStudent.set(pairKey, list);
      }

      for (const [pairKey, targetLinks] of newQnByEntryStudent.entries()) {
        if (targetLinks.length !== 1) continue;
        const [entryId, studentId] = pairKey.split('::');
        const q0Key = buildReportStudentLinkKey(entryId, studentId, 0, true);
        if (existingSet.has(q0Key) && !targetKeySet.has(q0Key)) {
          promotedKeys.add(targetLinks[0]);
        }
      }
    }

    const newlyLinkedIds = Array.from(
      new Set(
        involved
          .filter((row) => {
            const key = resolveLinkKey(row);
            return !existingSet.has(key) && !promotedKeys.has(key);
          })
          .map((row) => row.item.studentId)
      )
    );

    if (newlyLinkedIds.length === 0) {
      return null;
    }

    const { data: studentRows, error: studentErr } = await client
      .from('students')
      .select('id, full_name, jenjang, is_active')
      .in('id', newlyLinkedIds);

    if (studentErr) {
      return formatSupabaseStudentError(studentErr, 'memverifikasi status aktif siswa');
    }

    const rowMap = new Map<string, any>();
    (Array.isArray(studentRows) ? studentRows : []).forEach((row: any) => {
      rowMap.set(String(row.id), row);
    });

    for (const row of involved) {
      const linkKey = resolveLinkKey(row);
      if (existingSet.has(linkKey) || promotedKeys.has(linkKey)) continue;

      const dbStudent = rowMap.get(row.item.studentId);
      if (!dbStudent) {
        return `Siswa "${row.item.studentName}" tidak ditemukan atau tidak lagi dapat diakses di database.`;
      }
      if (dbStudent.is_active === false) {
        return `Siswa "${dbStudent.full_name || row.item.studentName}" berstatus Tidak Aktif dan tidak dapat ditambahkan pada laporan baru.`;
      }
      if (String(dbStudent.jenjang || '').toUpperCase() !== row.entryJenjang) {
        return `Jenjang siswa "${dbStudent.full_name || row.item.studentName}" (${dbStudent.jenjang}) tidak sesuai dengan jenjang entri (${row.entryJenjang}).`;
      }
    }

    return null;
  } catch (err: any) {
    return formatSupabaseStudentError(err, 'memverifikasi data siswa terlibat');
  }
}

export async function syncReportStudentsInSupabase(
  client: any,
  report: ReportItem
): Promise<{ success: boolean; error?: string; warning?: string }> {
  if (!client || !report?.id) {
    return {
      success: false,
      error: 'Koneksi Supabase atau ID laporan tidak tersedia untuk menyinkronkan siswa.',
    };
  }

  const involved = getReportInvolvedStudents({ entries: report.entries });
  const rpcItems: Array<Record<string, any>> = [];
  const rpcSeenKeys = new Set<string>();

  for (const row of involved) {
    const st: ReportStudentIncident = row.item;
    if (!st.studentId || !st.incidentCategory) continue;
    const qIdx =
      Number.isFinite(Number(row.questionIndex)) && Number(row.questionIndex) > 0
        ? Math.trunc(Number(row.questionIndex))
        : 0;
    const key = buildReportStudentLinkKey(row.entryId, st.studentId, qIdx, true);
    if (rpcSeenKeys.has(key)) continue;
    rpcSeenKeys.add(key);

    rpcItems.push({
      entry_id: row.entryId,
      question_index: qIdx,
      student_id: st.studentId,
      jenjang: row.entryJenjang,
      incident_category: st.incidentCategory,
      custom_category:
        st.incidentCategory === 'Lainnya'
          ? normalizeTextWhitespace(st.customCategory || '') || null
          : null,
      incident_description: String(st.description || '').trim(),
      follow_up: String(st.followUp || '').trim() || null,
    });
  }

  try {
    if (typeof client.rpc === 'function') {
      const { data: rpcData, error: rpcErr } = await client.rpc(
        'sync_report_students_for_report',
        {
          p_report_id: report.id,
          p_items: rpcItems,
        }
      );

      if (!rpcErr) {
        if (rpcData && rpcData.success === false) {
          return {
            success: false,
            error:
              String(rpcData.error || '').trim() ||
              'Gagal menyinkronkan keterlibatan siswa di database.',
          };
        }
        return { success: true };
      }

      if (!isMissingSyncReportStudentsRpcError(rpcErr)) {
        if (isMissingStudentTableError(rpcErr) && rpcItems.length === 0) {
          return { success: true };
        }
        return {
          success: false,
          error: formatSupabaseStudentError(rpcErr, 'menyinkronkan keterlibatan siswa'),
        };
      }
    }

    // Fallback khusus bila DB belum menjalankan migrasi 20261212 (RPC sync_report_students_for_report belum ada)
    let supportsQuestionIndex = true;
    let existingRows: any[] = [];

    const probeRes = await client
      .from('report_students')
      .select('id, entry_id, student_id, question_index')
      .eq('report_id', report.id);

    if (probeRes.error) {
      if (isMissingQuestionIndexColumnError(probeRes.error)) {
        supportsQuestionIndex = false;
      } else {
        if (isMissingStudentTableError(probeRes.error) && involved.length === 0) {
          return { success: true };
        }
        return {
          success: false,
          error: formatSupabaseStudentError(probeRes.error, 'menyinkronkan data siswa laporan'),
        };
      }
    } else {
      existingRows = Array.isArray(probeRes.data) ? probeRes.data : [];
    }

    if (!supportsQuestionIndex) {
      const fallbackRes = await client
        .from('report_students')
        .select('id, entry_id, student_id')
        .eq('report_id', report.id);
      if (fallbackRes.error) {
        if (isMissingStudentTableError(fallbackRes.error) && involved.length === 0) {
          return { success: true };
        }
        return {
          success: false,
          error: formatSupabaseStudentError(
            fallbackRes.error,
            'menyinkronkan data siswa laporan'
          ),
        };
      }
      existingRows = Array.isArray(fallbackRes.data) ? fallbackRes.data : [];
    }

    const existingMap = new Map<
      string,
      { id: string; entry_id: string; student_id: string; question_index: number }
    >();
    existingRows.forEach((row: any) => {
      const qIdx = supportsQuestionIndex ? Number(row.question_index) || 0 : 0;
      const key = buildReportStudentLinkKey(
        row.entry_id,
        row.student_id,
        qIdx,
        supportsQuestionIndex
      );
      existingMap.set(key, {
        id: String(row.id),
        entry_id: String(row.entry_id),
        student_id: String(row.student_id),
        question_index: qIdx,
      });
    });

    const toUpdate: Array<{ id: string; payload: Record<string, any> }> = [];
    const toInsert: Array<Record<string, any>> = [];
    const seenKeys = new Set<string>();
    const unmigratedConflictNames: string[] = [];

    for (const row of involved) {
      const st: ReportStudentIncident = row.item;
      if (!st.studentId || !st.incidentCategory) continue;

      const qIdx =
        Number.isFinite(Number(row.questionIndex)) && Number(row.questionIndex) > 0
          ? Math.trunc(Number(row.questionIndex))
          : 0;
      const key = buildReportStudentLinkKey(
        row.entryId,
        st.studentId,
        qIdx,
        supportsQuestionIndex
      );

      if (seenKeys.has(key)) {
        if (!supportsQuestionIndex && st.studentName) {
          unmigratedConflictNames.push(`${st.studentName} (Pertanyaan No. ${qIdx || '-'})`);
        }
        continue;
      }
      seenKeys.add(key);

      const baseRow: Record<string, any> = {
        report_id: report.id,
        report_number_snapshot: formatReportTicketNumber(report) || null,
        report_title_snapshot: report.title || null,
        report_status_snapshot: report.status || 'menunggu',
        entry_id: row.entryId,
        ...(supportsQuestionIndex
          ? {
              question_index: qIdx,
              question_entry_id: qIdx > 0 ? `${row.entryId}::q${qIdx}` : null,
            }
          : {}),
        student_id: st.studentId,
        jenjang: row.entryJenjang,
        student_name_snapshot: normalizeTextWhitespace(st.studentName),
        student_gender_snapshot: st.gender,
        kelas_snapshot: normalizeTextWhitespace(st.kelas),
        incident_category: st.incidentCategory,
        custom_category:
          st.incidentCategory === 'Lainnya'
            ? normalizeTextWhitespace(st.customCategory || '') || null
            : null,
        incident_description: String(st.description || '').trim(),
        follow_up: String(st.followUp || '').trim() || null,
        incident_date: report.incidentDate,
        shift: report.shift || null,
        reporter_id: report.userId,
        reporter_name: report.reporterName || 'Petugas',
        updated_at: new Date().toISOString(),
      };

      const existing = existingMap.get(key);
      if (existing) {
        toUpdate.push({
          id: existing.id,
          payload: {
            report_number_snapshot: baseRow.report_number_snapshot,
            report_title_snapshot: baseRow.report_title_snapshot,
            report_status_snapshot: baseRow.report_status_snapshot,
            incident_category: baseRow.incident_category,
            custom_category: baseRow.custom_category,
            incident_description: baseRow.incident_description,
            follow_up: baseRow.follow_up,
            incident_date: baseRow.incident_date,
            shift: baseRow.shift,
            reporter_name: baseRow.reporter_name,
            updated_at: baseRow.updated_at,
          },
        });
      } else {
        toInsert.push(baseRow);
      }
    }

    const obsoleteRowsCount = existingRows.filter((row: any) => {
      const qIdx = supportsQuestionIndex ? Number(row.question_index) || 0 : 0;
      const key = buildReportStudentLinkKey(
        row.entry_id,
        row.student_id,
        qIdx,
        supportsQuestionIndex
      );
      return !seenKeys.has(key);
    }).length;

    if (obsoleteRowsCount > 0) {
      return {
        success: false,
        error:
          'Fungsi sinkronisasi database (sync_report_students_for_report) belum diterapkan di Supabase. Jalankan migrasi SQL terbaru agar penghapusan atau perubahan keterlibatan siswa dapat tersinkron penuh tanpa menyisakan data lama.',
      };
    }

    let supportsFollowUpColumn = true;

    for (const item of toUpdate) {
      const payloadToSend = supportsFollowUpColumn
        ? item.payload
        : (({ follow_up: _ignored, ...rest }) => rest)(item.payload);
      let { error: updErr } = await client
        .from('report_students')
        .update(payloadToSend)
        .eq('id', item.id);
      if (updErr && supportsFollowUpColumn && isMissingFollowUpColumnError(updErr)) {
        supportsFollowUpColumn = false;
        const { follow_up: _ignored, ...rest } = item.payload;
        const retryRes = await client
          .from('report_students')
          .update(rest)
          .eq('id', item.id);
        updErr = retryRes.error;
      }
      if (updErr) {
        return {
          success: false,
          error: formatSupabaseStudentError(updErr, 'memperbarui detail kejadian siswa'),
        };
      }
    }

    if (toInsert.length > 0) {
      const rowsToInsert = supportsFollowUpColumn
        ? toInsert
        : toInsert.map(({ follow_up: _ignored, ...rest }) => rest);
      let { error: insErr } = await client
        .from('report_students')
        .insert(rowsToInsert);
      if (insErr && supportsFollowUpColumn && isMissingFollowUpColumnError(insErr)) {
        supportsFollowUpColumn = false;
        const strippedRows = toInsert.map(({ follow_up: _ignored, ...rest }) => rest);
        const retryRes = await client
          .from('report_students')
          .insert(strippedRows);
        insErr = retryRes.error;
      }
      if (insErr) {
        return {
          success: false,
          error: formatSupabaseStudentError(insErr, 'menyimpan keterkaitan siswa baru'),
        };
      }
    }

    if (unmigratedConflictNames.length > 0) {
      return {
        success: true,
        warning: `Sebagian keterlibatan pada pertanyaan berbeda (${unmigratedConflictNames.join(', ')}) belum dapat dipisahkan di tabel report_students karena kolom question_index belum diterapkan di Supabase. Rincian per pertanyaan tetap tersimpan terpisah pada laporan utama; terapkan usulan migrasi SQL agar setiap pertanyaan tersimpan sebagai baris riwayat independen.`,
      };
    }

    return { success: true };
  } catch (err: any) {
    return {
      success: false,
      error: formatSupabaseStudentError(err, 'menyinkronkan data siswa laporan'),
    };
  }
}



