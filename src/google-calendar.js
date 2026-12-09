import { daysFrom, dueTimeText, dueTimeValue, isClockTime, newId, spaces } from './tasks.js';

const configKey = 'dayline.gcal.v1';
const sessionKey = 'dayline.gcal.session.v1';
const calendarScope = 'https://www.googleapis.com/auth/calendar.events';
const gisScriptUrl = 'https://accounts.google.com/gsi/client';
const calendarApiBase = 'https://www.googleapis.com/calendar/v3/calendars';
const managedFlag = 'daylineManaged';
const managedTaskKey = 'daylineTaskId';
const managedHashKey = 'daylineHash';
const managedSourceKey = 'daylineSource';
const managedDeviceKey = 'daylineDeviceId';
const managedSourceValue = 'dayline-focus';
const fullReconcileIntervalMs = 5 * 60_000;
const retryableStatuses = new Set([429, 500, 502, 503, 504]);
const base32HexAlphabet = '0123456789abcdefghijklmnopqrstuv';

let gisPromise = null;
let accessToken = null;
let tokenExpiresAt = 0;
let inMemoryLock = Promise.resolve();

function restoreSessionToken() {
  try {
    const raw = JSON.parse(sessionStorage.getItem(sessionKey));
    if (typeof raw?.token === 'string' && Number.isFinite(raw?.expiresAt) && Date.now() < raw.expiresAt - 30_000) {
      accessToken = raw.token;
      tokenExpiresAt = raw.expiresAt;
    } else {
      sessionStorage.removeItem(sessionKey);
    }
  } catch {
    // Ignore environments without sessionStorage (e.g. Node tests).
  }
}

function persistSessionToken(token, expiresAt) {
  accessToken = token;
  tokenExpiresAt = expiresAt;
  try {
    if (token && expiresAt) {
      sessionStorage.setItem(sessionKey, JSON.stringify({ token, expiresAt }));
    } else {
      sessionStorage.removeItem(sessionKey);
    }
  } catch {
    // Ignore storage errors.
  }
}

restoreSessionToken();

function sanitizeEventCache(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return {};
  const cache = {};
  for (const [taskId, entry] of Object.entries(raw)) {
    if (
      typeof taskId === 'string' && taskId.length > 0 && taskId.length <= 100
      && typeof entry?.eventId === 'string' && entry.eventId.length > 0
      && typeof entry?.hash === 'string'
      && typeof entry?.date === 'string'
    ) {
      cache[taskId] = {
        eventId: entry.eventId,
        hash: entry.hash,
        date: entry.date,
        summary: typeof entry.summary === 'string' ? entry.summary : '',
      };
    }
  }
  return cache;
}

export function readGcalConfig() {
  try {
    const raw = JSON.parse(localStorage.getItem(configKey));
    let deviceId = typeof raw?.deviceId === 'string' && raw.deviceId.trim() ? raw.deviceId.trim() : '';
    if (!deviceId) {
      deviceId = newId();
      try {
        localStorage.setItem(configKey, JSON.stringify({ ...(raw || {}), deviceId }));
      } catch {
        // Ignore storage errors.
      }
    }
    return {
      clientId: typeof raw?.clientId === 'string' ? raw.clientId.trim() : '',
      calendarId: typeof raw?.calendarId === 'string' && raw.calendarId.trim() ? raw.calendarId.trim() : 'primary',
      deviceId,
      autoSync: raw?.autoSync === true,
      keepCompleted: raw?.keepCompleted === true,
      dirty: raw?.dirty === true,
      lastSyncedAt: Number.isFinite(raw?.lastSyncedAt) ? raw.lastSyncedAt : null,
      lastFullSyncAt: Number.isFinite(raw?.lastFullSyncAt) ? raw.lastFullSyncAt : null,
      lastSummary: typeof raw?.lastSummary === 'string' ? raw.lastSummary : '',
      eventCache: sanitizeEventCache(raw?.eventCache),
    };
  } catch {
    return {
      clientId: '',
      calendarId: 'primary',
      deviceId: 'local-device',
      autoSync: false,
      keepCompleted: false,
      dirty: false,
      lastSyncedAt: null,
      lastFullSyncAt: null,
      lastSummary: '',
      eventCache: {},
    };
  }
}

export function saveGcalConfig(patch) {
  const current = readGcalConfig();
  const calendarChanged = patch.calendarId !== undefined && patch.calendarId !== current.calendarId;
  const next = {
    ...current,
    ...patch,
    ...(calendarChanged ? { eventCache: {}, lastFullSyncAt: null, dirty: Boolean(current.clientId || patch.clientId) } : {}),
  };
  try {
    localStorage.setItem(configKey, JSON.stringify(next));
  } catch {
    // Ignore storage quota errors; runtime config still returns next.
  }
  return next;
}

export function isGcalConnected() {
  if (!accessToken) restoreSessionToken();
  return Boolean(accessToken && Date.now() < tokenExpiresAt - 30_000);
}

export function disconnectGcal() {
  const token = accessToken;
  persistSessionToken(null, 0);
  if (token && globalThis.google?.accounts?.oauth2?.revoke) {
    try {
      globalThis.google.accounts.oauth2.revoke(token, () => {});
    } catch {
      // Best-effort token revocation.
    }
  }
}

/**
 * Strict ownership guard: Dayline may ONLY inspect, update, or delete events
 * that carry Dayline's private extended properties.
 */
export function isDaylineManagedEvent(event) {
  const priv = event?.extendedProperties?.private;
  return Boolean(
    event
    && typeof event.id === 'string'
    && event.id.length > 0
    && priv?.[managedFlag] === 'true'
    && typeof priv?.[managedTaskKey] === 'string'
    && priv[managedTaskKey].length > 0
  );
}

function assertDaylineOwned(event) {
  if (!isDaylineManagedEvent(event)) {
    throw new Error('Refused to modify a calendar event not created by Dayline.');
  }
}

export function taskCalendarDate(task) {
  if (!task) return '';
  return task.due || task.plan || '';
}

function simpleHash(text) {
  let hash = 2166136261;
  for (let i = 0; i < text.length; i += 1) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return (hash >>> 0).toString(36);
}

function toBase32Hex(bytes) {
  let out = '';
  let buffer = 0;
  let bits = 0;
  for (const byte of bytes) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out += base32HexAlphabet[(buffer >>> bits) & 31];
    }
  }
  if (bits > 0) {
    out += base32HexAlphabet[(buffer << (5 - bits)) & 31];
  }
  return out;
}

/**
 * Produces a deterministic, Google Calendar API v3–compliant event ID
 * (base32hex lowercase [0-9a-v], 5–1024 chars) so event creation is idempotent
 * even across retries and dropped mobile connections.
 */
export function daylineEventId(taskId) {
  const bytes = new TextEncoder().encode(String(taskId));
  if (bytes.length <= 64) {
    return `d1${toBase32Hex(bytes)}`;
  }
  const h1 = simpleHash(`a:${taskId}`);
  const h2 = simpleHash(`b:${taskId}`);
  const tail = new TextEncoder().encode(`${h1}:${h2}`);
  return `d1${toBase32Hex(bytes.slice(0, 48))}${toBase32Hex(tail)}`;
}

export function localTimeZone() {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  } catch {
    return 'UTC';
  }
}

function timedRange(date, clockTime, durationMinutes, timeZone = localTimeZone()) {
  const [year, month, day] = date.split('-').map(Number);
  const [hour, minute] = clockTime.split(':').map(Number);
  const duration = Number.isInteger(durationMinutes) && durationMinutes > 0 ? durationMinutes : 30;
  const totalMinutes = hour * 60 + minute + duration;
  const dayOverflow = Math.floor(totalMinutes / 1440);
  const endMins = totalMinutes % 1440;
  const endDate = dayOverflow ? daysFrom(date, dayOverflow) : date;
  const endHour = Math.floor(endMins / 60);
  const endMinute = endMins % 60;
  const endH = String(endHour).padStart(2, '0');
  const endM = String(endMinute).padStart(2, '0');
  const offsetFor = (y, mo, d, h, mi) => {
    const local = new Date(y, mo - 1, d, h, mi, 0);
    const off = -local.getTimezoneOffset();
    const sign = off >= 0 ? '+' : '-';
    const abs = Math.abs(off);
    return `${sign}${String(Math.floor(abs / 60)).padStart(2, '0')}:${String(abs % 60).padStart(2, '0')}`;
  };
  const [ey, emo, ed] = endDate.split('-').map(Number);
  return {
    start: { dateTime: `${date}T${clockTime}:00${offsetFor(year, month, day, hour, minute)}`, timeZone },
    end: { dateTime: `${endDate}T${endH}:${endM}:00${offsetFor(ey, emo, ed, endHour, endMinute)}`, timeZone },
    icsStart: `${date.replace(/-/g, '')}T${clockTime.replace(':', '')}00`,
    icsEnd: `${endDate.replace(/-/g, '')}T${endH}${endM}00`,
  };
}

export function gcalPatchPayload(payload) {
  const timed = Boolean(payload?.start?.dateTime);
  return {
    ...payload,
    start: timed ? { ...payload.start, date: null } : { ...payload.start, dateTime: null, timeZone: null },
    end: timed ? { ...payload.end, date: null } : { ...payload.end, dateTime: null, timeZone: null },
  };
}

export function buildDaylineEvent(task, { deviceId = '', timeZone = localTimeZone() } = {}) {
  const date = taskCalendarDate(task);
  const dueTime = dueTimeValue(task.dueTime);
  const timed = isClockTime(dueTime);
  const donePrefix = task.completedAt ? '✓ ' : '';
  const summary = `${donePrefix}${task.title}`.slice(0, 240);
  const details = [
    `Space: ${spaces[task.space]?.label ?? 'Inbox'}`,
    task.priority && task.priority !== 'normal' ? `Priority: ${task.priority[0].toUpperCase()}${task.priority.slice(1)}` : '',
    task.minutes ? `Estimate: ${task.minutes} min` : '',
    dueTime && !timed ? `Time window: ${dueTimeText(dueTime)}` : '',
    task.plan && task.due && task.plan !== task.due ? `Planned for: ${task.plan}` : '',
    task.due ? `Due: ${task.due}${dueTime ? ` (${dueTimeText(dueTime)})` : ''}` : '',
    task.notes ? `\n${task.notes}` : '',
    task.steps?.length ? `\nSteps:\n${task.steps.map((s) => `${s.done ? '[x]' : '[ ]'} ${s.title}`).join('\n')}` : '',
    '\nSynced by Dayline',
  ].filter(Boolean).join('\n');

  let start;
  let end;
  const duration = timed ? (task.minutes || 30) : 0;
  if (timed) {
    const range = timedRange(date, dueTime, duration, timeZone);
    start = range.start;
    end = range.end;
  } else {
    start = { date };
    end = { date: daysFrom(date, 1) };
  }

  const hashInput = JSON.stringify([summary, details, date, dueTime, duration]);
  const hash = simpleHash(hashInput);

  return {
    summary,
    description: details,
    start,
    end,
    transparency: 'transparent',
    extendedProperties: {
      private: {
        [managedFlag]: 'true',
        [managedTaskKey]: task.id,
        [managedSourceKey]: managedSourceValue,
        [managedHashKey]: hash,
        ...(deviceId ? { [managedDeviceKey]: deviceId } : {}),
      },
    },
  };
}

function isOwnedByCurrentDevice(event, deviceId) {
  const remoteDeviceId = event?.extendedProperties?.private?.[managedDeviceKey];
  if (!remoteDeviceId || !deviceId) return true;
  return remoteDeviceId === deviceId;
}

/**
 * Pure, deterministic full-reconciliation planner.
 * Guarantees:
 * 1. Non-Dayline events are ignored completely and never updated or deleted.
 * 2. Events created by another Dayline device (different daylineDeviceId) are never deleted.
 */
export function computeSyncPlan(tasks, remoteEvents, { keepCompleted = false, deviceId = '' } = {}) {
  const eligibleTasks = new Map();
  for (const task of tasks) {
    if (!task || task.sample) continue;
    if (task.completedAt && !keepCompleted) continue;
    const date = taskCalendarDate(task);
    if (!date) continue;
    eligibleTasks.set(task.id, task);
  }

  const managedByTaskId = new Map();
  const toDelete = [];
  let ignoredNonDayline = 0;
  let ignoredOtherDevice = 0;

  for (const event of remoteEvents) {
    if (!isDaylineManagedEvent(event)) {
      ignoredNonDayline += 1;
      continue;
    }
    const taskId = event.extendedProperties.private[managedTaskKey];
    if (managedByTaskId.has(taskId)) {
      if (isOwnedByCurrentDevice(event, deviceId)) {
        toDelete.push(event);
      } else {
        ignoredOtherDevice += 1;
      }
    } else {
      managedByTaskId.set(taskId, event);
    }
  }

  const toCreate = [];
  const toUpdate = [];
  let unchanged = 0;

  for (const [taskId, task] of eligibleTasks) {
    const payload = buildDaylineEvent(task, { deviceId });
    const existing = managedByTaskId.get(taskId);
    if (!existing) {
      toCreate.push({ taskId, payload });
      continue;
    }
    managedByTaskId.delete(taskId);
    const existingHash = existing.extendedProperties?.private?.[managedHashKey];
    const targetHash = payload.extendedProperties.private[managedHashKey];
    const existingTimed = Boolean(existing.start?.dateTime);
    const targetTimed = Boolean(payload.start?.dateTime);
    const sameTiming = existingTimed === targetTimed && (
      targetTimed
        ? true
        : (existing.start?.date === payload.start?.date && existing.end?.date === payload.end?.date)
    );
    if (existingHash === targetHash && existing.summary === payload.summary && sameTiming) {
      unchanged += 1;
    } else {
      toUpdate.push({ taskId, event: existing, payload });
    }
  }

  for (const orphaned of managedByTaskId.values()) {
    if (isOwnedByCurrentDevice(orphaned, deviceId)) {
      toDelete.push(orphaned);
    } else {
      ignoredOtherDevice += 1;
    }
  }

  return { toCreate, toUpdate, toDelete, unchanged, ignoredNonDayline, ignoredOtherDevice };
}

/**
 * Fast incremental diff against the local verified eventCache (avoids listing all remote events
 * on every 2.5s auto-sync while keeping full reconciliation as periodic/fallback safety net).
 */
export function computeIncrementalPlan(tasks, eventCache, { keepCompleted = false, deviceId = '' } = {}) {
  const eligibleTasks = new Map();
  for (const task of tasks) {
    if (!task || task.sample) continue;
    if (task.completedAt && !keepCompleted) continue;
    const date = taskCalendarDate(task);
    if (!date) continue;
    eligibleTasks.set(task.id, task);
  }

  const remaining = new Map(Object.entries(eventCache || {}));
  const toCreate = [];
  const toUpdate = [];
  const toDelete = [];
  let unchanged = 0;

  for (const [taskId, task] of eligibleTasks) {
    const payload = buildDaylineEvent(task, { deviceId });
    const cached = remaining.get(taskId);
    if (!cached) {
      toCreate.push({ taskId, payload });
      continue;
    }
    remaining.delete(taskId);
    const targetHash = payload.extendedProperties.private[managedHashKey];
    const targetDate = payload.start?.date || payload.start?.dateTime?.slice(0, 10) || '';
    if (cached.hash === targetHash && cached.date === targetDate && cached.summary === payload.summary) {
      unchanged += 1;
    } else {
      toUpdate.push({ taskId, eventId: cached.eventId, payload });
    }
  }

  for (const [taskId, cached] of remaining) {
    toDelete.push({ taskId, eventId: cached.eventId });
  }

  return { toCreate, toUpdate, toDelete, unchanged };
}

function loadGisScript() {
  if (globalThis.google?.accounts?.oauth2) return Promise.resolve();
  if (gisPromise) return gisPromise;
  gisPromise = new Promise((resolve, reject) => {
    const script = document.createElement('script');
    script.src = gisScriptUrl;
    script.async = true;
    script.defer = true;
    script.onload = () => resolve();
    script.onerror = () => {
      gisPromise = null;
      reject(new Error('Could not load Google Sign-In script. Check your internet connection.'));
    };
    document.head.append(script);
  });
  return gisPromise;
}

function gcalEndpoint(path) {
  return new URL(`api/gcal/${path}`, document.baseURI);
}

export async function fetchServerGcalStatus() {
  try {
    const response = await fetch(gcalEndpoint('status'), {
      cache: 'no-store',
      credentials: 'same-origin',
      signal: AbortSignal.timeout(4_000),
    });
    if (response.ok && response.headers.get('Content-Type')?.startsWith('application/json')) {
      return await response.json();
    }
  } catch {
    // Offline or static-only mode; browser-side fallback remains available.
  }
  return null;
}

export async function saveServerGcalConfig(payload) {
  const response = await fetch(gcalEndpoint('config'), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    credentials: 'same-origin',
    cache: 'no-store',
    signal: AbortSignal.timeout(8_000),
    body: JSON.stringify(payload),
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || 'Could not save Google Calendar settings.');
  return data;
}

export async function requestGcalAuthCode(clientId) {
  if (!navigator.onLine) throw new Error('You’re offline. Connect to the internet to link Google Calendar.');
  const trimmed = clientId?.trim();
  if (!trimmed) throw new Error('Enter your Google OAuth Client ID first.');
  await loadGisScript();
  if (!globalThis.google?.accounts?.oauth2?.initCodeClient) {
    throw new Error('Google Sign-In code flow is unavailable.');
  }
  return new Promise((resolve, reject) => {
    const client = globalThis.google.accounts.oauth2.initCodeClient({
      client_id: trimmed,
      scope: calendarScope,
      ux_mode: 'popup',
      callback: (response) => {
        if (response?.error) {
          reject(new Error(response.error_description || 'Google sign-in was cancelled or denied.'));
          return;
        }
        if (!response?.code) {
          reject(new Error('No authorization code returned by Google.'));
          return;
        }
        resolve(response.code);
      },
      error_callback: (error) => {
        reject(new Error(error?.message || 'Could not open Google sign-in popup.'));
      },
    });
    client.requestCode();
  });
}

export async function exchangeServerGcalCode(code) {
  const response = await fetch(gcalEndpoint('exchange'), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    credentials: 'same-origin',
    cache: 'no-store',
    signal: AbortSignal.timeout(25_000),
    body: JSON.stringify({ code }),
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || 'Could not complete Google Calendar connection.');
  return data;
}

export async function triggerServerGcalSync() {
  const response = await fetch(gcalEndpoint('sync'), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    credentials: 'same-origin',
    cache: 'no-store',
    signal: AbortSignal.timeout(25_000),
    body: JSON.stringify({ timeZone: localTimeZone() }),
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || 'Google Calendar sync failed.');
  return data;
}

export async function disconnectServerGcal() {
  const response = await fetch(gcalEndpoint('disconnect'), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    credentials: 'same-origin',
    cache: 'no-store',
    signal: AbortSignal.timeout(10_000),
    body: '{}',
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || 'Could not disconnect Google Calendar.');
  return data;
}

export async function connectGcal(clientId, { prompt = 'consent' } = {}) {
  if (!navigator.onLine) throw new Error('You’re offline. Connect to the internet to link Google Calendar.');
  const trimmed = clientId?.trim();
  if (!trimmed) throw new Error('Enter your Google OAuth Client ID first.');
  await loadGisScript();
  if (!globalThis.google?.accounts?.oauth2) throw new Error('Google Sign-In is unavailable.');

  return new Promise((resolve, reject) => {
    const client = globalThis.google.accounts.oauth2.initTokenClient({
      client_id: trimmed,
      scope: calendarScope,
      callback: (response) => {
        if (response?.error) {
          reject(new Error(response.error_description || 'Google sign-in was cancelled or denied.'));
          return;
        }
        if (!response?.access_token) {
          reject(new Error('No access token returned by Google.'));
          return;
        }
        const expiresIn = Number(response.expires_in) || 3500;
        persistSessionToken(response.access_token, Date.now() + expiresIn * 1000);
        resolve(accessToken);
      },
      error_callback: (error) => {
        reject(new Error(error?.message || 'Could not open Google sign-in popup.'));
      },
    });
    client.requestAccessToken({ prompt });
  });
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function retryDelayMs(attempt, retryAfterHeader) {
  const retryAfter = Number(retryAfterHeader);
  if (Number.isFinite(retryAfter) && retryAfter > 0 && retryAfter <= 15) {
    return retryAfter * 1000;
  }
  const base = Math.min(4_000, 450 * (2 ** attempt));
  return base + Math.floor(Math.random() * 250);
}

class GcalHttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

export async function gcalFetch(url, options = {}, { fetchImpl = fetch, sleepImpl = sleep, maxRetries = 3 } = {}) {
  for (let attempt = 0; attempt <= maxRetries; attempt += 1) {
    let response;
    try {
      response = await fetchImpl(url, {
        ...options,
        headers: {
          Authorization: `Bearer ${accessToken}`,
          ...(options.body ? { 'Content-Type': 'application/json' } : {}),
          ...options.headers,
        },
        signal: options.signal ?? AbortSignal.timeout(15_000),
      });
    } catch (error) {
      if (attempt < maxRetries) {
        await sleepImpl(retryDelayMs(attempt));
        continue;
      }
      throw new Error(error?.name === 'TimeoutError' ? 'Google Calendar timed out. Will retry when online.' : 'Network error reaching Google Calendar.');
    }

    if (response.status === 401) {
      persistSessionToken(null, 0);
      throw new GcalHttpError(401, 'Google session expired. Click Connect to sign in again.');
    }
    if (response.status === 404 && options.method === 'DELETE') return null;

    if (retryableStatuses.has(response.status) && attempt < maxRetries) {
      await sleepImpl(retryDelayMs(attempt, response.headers?.get?.('Retry-After')));
      continue;
    }

    if (!response.ok) {
      const detail = await response.json().catch(() => null);
      const message = detail?.error?.message || `Google Calendar request failed (${response.status}).`;
      throw new GcalHttpError(response.status, message);
    }
    return response.status === 204 ? null : response.json();
  }
  throw new Error('Google Calendar request failed after retries.');
}

async function listDaylineEvents(calendarId, fetchOpts) {
  const events = [];
  let pageToken = '';
  const base = `${calendarApiBase}/${encodeURIComponent(calendarId)}/events`;
  do {
    const url = new URL(base);
    url.searchParams.set('privateExtendedProperty', `${managedFlag}=true`);
    url.searchParams.set('singleEvents', 'false');
    url.searchParams.set('showDeleted', 'false');
    url.searchParams.set('maxResults', '250');
    if (pageToken) url.searchParams.set('pageToken', pageToken);
    const page = await gcalFetch(url.toString(), {}, fetchOpts);
    if (Array.isArray(page?.items)) {
      for (const item of page.items) {
        if (isDaylineManagedEvent(item)) events.push(item);
      }
    }
    pageToken = page?.nextPageToken || '';
  } while (pageToken);
  return events;
}

/**
 * Idempotent create: supplies a deterministic Dayline event ID.
 * If a previous timed-out create or deleted-event tombstone causes 409 Conflict,
 * fetches the event, verifies Dayline ownership, and safely revives/patches it.
 */
export async function createOrReviveDaylineEvent(base, taskId, payload, fetchOpts) {
  const customId = daylineEventId(taskId);
  try {
    return await gcalFetch(base, {
      method: 'POST',
      body: JSON.stringify({ id: customId, ...payload }),
    }, fetchOpts);
  } catch (error) {
    if (!(error instanceof GcalHttpError) || error.status !== 409) throw error;
    const existing = await gcalFetch(`${base}/${encodeURIComponent(customId)}`, {}, fetchOpts);
    if (isDaylineManagedEvent(existing)) {
      return gcalFetch(`${base}/${encodeURIComponent(customId)}`, {
        method: 'PATCH',
        body: JSON.stringify({ ...gcalPatchPayload(payload), status: 'confirmed' }),
      }, fetchOpts);
    }
    // Extremely unlikely ID collision with a non-Dayline event: never touch it; create with server-assigned ID.
    return gcalFetch(base, {
      method: 'POST',
      body: JSON.stringify(payload),
    }, fetchOpts);
  }
}

function cacheEntryFrom(eventId, payload) {
  return {
    eventId,
    hash: payload.extendedProperties.private[managedHashKey],
    date: payload.start?.date || payload.start?.dateTime?.slice(0, 10) || '',
    summary: payload.summary,
  };
}

async function withSyncLock(task) {
  if (globalThis.navigator?.locks?.request) {
    return globalThis.navigator.locks.request('dayline-gcal-sync', task);
  }
  const previous = inMemoryLock;
  let release;
  inMemoryLock = new Promise((resolve) => { release = resolve; });
  await previous;
  try {
    return await task();
  } finally {
    release();
  }
}

function formatSyncSummary(created, updated, removed) {
  const parts = [];
  if (created) parts.push(`${created} added`);
  if (updated) parts.push(`${updated} updated`);
  if (removed) parts.push(`${removed} removed`);
  return parts.length ? parts.join(', ') : 'Already up to date';
}

export async function syncTasksToGoogleCalendar(tasks, { interactive = true, forceFull = false } = {}) {
  if (!navigator.onLine) throw new Error('You’re offline. Changes will sync when you reconnect.');
  const initialConfig = readGcalConfig();
  if (!initialConfig.clientId) throw new Error('Add a Google OAuth Client ID in Google Calendar settings first.');

  if (!isGcalConnected()) {
    if (!interactive) throw new Error('Google session expired. Reconnect to sync changes.');
    await connectGcal(initialConfig.clientId, { prompt: '' });
  }

  return withSyncLock(async () => {
    const config = readGcalConfig();
    const calendarId = config.calendarId || 'primary';
    const base = `${calendarApiBase}/${encodeURIComponent(calendarId)}/events`;
    const deviceId = config.deviceId;
    const cacheWarm = !forceFull
      && Number.isFinite(config.lastFullSyncAt)
      && (Date.now() - config.lastFullSyncAt) < fullReconcileIntervalMs;

    const eventCache = { ...config.eventCache };
    let created = 0;
    let updated = 0;
    let removed = 0;
    let unchanged = 0;
    let ranFull = false;

    const persistProgress = (extra = {}) => saveGcalConfig({ eventCache, ...extra });

    if (cacheWarm) {
      const fastPlan = computeIncrementalPlan(tasks, eventCache, {
        keepCompleted: config.keepCompleted,
        deviceId,
      });
      unchanged = fastPlan.unchanged;

      let needsFullFallback = false;
      for (const { taskId, payload } of fastPlan.toCreate) {
        const res = await createOrReviveDaylineEvent(base, taskId, payload);
        eventCache[taskId] = cacheEntryFrom(res.id, payload);
        created += 1;
        persistProgress();
      }

      for (const { taskId, eventId, payload } of fastPlan.toUpdate) {
        try {
          const existing = await gcalFetch(`${base}/${encodeURIComponent(eventId)}`);
          if (!isDaylineManagedEvent(existing) || existing.status === 'cancelled') {
            needsFullFallback = true;
            break;
          }
          await gcalFetch(`${base}/${encodeURIComponent(eventId)}`, {
            method: 'PATCH',
            body: JSON.stringify(gcalPatchPayload(payload)),
          });
          eventCache[taskId] = cacheEntryFrom(eventId, payload);
          updated += 1;
          persistProgress();
        } catch (error) {
          if (error instanceof GcalHttpError && error.status === 404) {
            needsFullFallback = true;
            break;
          }
          throw error;
        }
      }

      if (!needsFullFallback) {
        for (const { taskId, eventId } of fastPlan.toDelete) {
          try {
            const existing = await gcalFetch(`${base}/${encodeURIComponent(eventId)}`);
            if (isDaylineManagedEvent(existing) && isOwnedByCurrentDevice(existing, deviceId)) {
              await gcalFetch(`${base}/${encodeURIComponent(eventId)}`, { method: 'DELETE' });
              removed += 1;
            }
          } catch (error) {
            if (!(error instanceof GcalHttpError && error.status === 404)) throw error;
          }
          delete eventCache[taskId];
          persistProgress();
        }
      }

      if (!needsFullFallback) {
        const summary = formatSyncSummary(created, updated, removed);
        const saved = persistProgress({ dirty: false, lastSyncedAt: Date.now(), lastSummary: summary });
        return { created, updated, removed, unchanged, summary, config: saved, mode: 'incremental' };
      }
    }

    // Authoritative full reconciliation (server-side filtered to daylineManaged=true + client-side guarded).
    ranFull = true;
    const remoteEvents = await listDaylineEvents(calendarId);
    const plan = computeSyncPlan(tasks, remoteEvents, {
      keepCompleted: config.keepCompleted,
      deviceId,
    });
    unchanged = plan.unchanged;

    const freshCache = {};
    for (const event of remoteEvents) {
      const taskId = event.extendedProperties.private[managedTaskKey];
      if (!isOwnedByCurrentDevice(event, deviceId)) continue;
      if (plan.toDelete.some((d) => d.id === event.id)) continue;
      freshCache[taskId] = {
        eventId: event.id,
        hash: event.extendedProperties.private[managedHashKey] || '',
        date: event.start?.date || event.start?.dateTime?.slice(0, 10) || '',
        summary: event.summary || '',
      };
    }

    for (const { taskId, payload } of plan.toCreate) {
      const res = await createOrReviveDaylineEvent(base, taskId, payload);
      freshCache[taskId] = cacheEntryFrom(res.id, payload);
      created += 1;
      saveGcalConfig({ eventCache: freshCache });
    }

    for (const { taskId, event, payload } of plan.toUpdate) {
      assertDaylineOwned(event);
      await gcalFetch(`${base}/${encodeURIComponent(event.id)}`, {
        method: 'PATCH',
        body: JSON.stringify(gcalPatchPayload(payload)),
      });
      freshCache[taskId] = cacheEntryFrom(event.id, payload);
      updated += 1;
      saveGcalConfig({ eventCache: freshCache });
    }

    for (const event of plan.toDelete) {
      assertDaylineOwned(event);
      await gcalFetch(`${base}/${encodeURIComponent(event.id)}`, { method: 'DELETE' });
      removed += 1;
    }

    const now = Date.now();
    const summary = formatSyncSummary(created, updated, removed);
    const saved = saveGcalConfig({
      eventCache: freshCache,
      dirty: false,
      lastSyncedAt: now,
      lastFullSyncAt: ranFull ? now : config.lastFullSyncAt,
      lastSummary: summary,
    });

    return { created, updated, removed, unchanged, summary, config: saved, mode: 'full' };
  });
}

function escapeIcsText(text) {
  return String(text ?? '')
    .replace(/\\/g, '\\\\')
    .replace(/\r?\n/g, '\\n')
    .replace(/,/g, '\\,')
    .replace(/;/g, '\\;');
}

export function buildCalendarIcs(tasks, { keepCompleted = false } = {}) {
  const stamp = new Date().toISOString().replace(/[-:]/g, '').replace(/\.\d{3}Z$/, 'Z');
  const lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Dayline//Task Calendar//EN',
    'CALSCALE:GREGORIAN',
    'X-WR-CALNAME:Dayline Tasks',
  ];
  for (const task of tasks) {
    if (!task || task.sample) continue;
    if (task.completedAt && !keepCompleted) continue;
    const date = taskCalendarDate(task);
    if (!date) continue;
    const dueTime = dueTimeValue(task.dueTime);
    const event = buildDaylineEvent(task);
    const timed = isClockTime(dueTime);
    const range = timed ? timedRange(date, dueTime, task.minutes || 30) : null;
    lines.push(
      'BEGIN:VEVENT',
      `UID:dayline-${task.id}@dayline.app`,
      `DTSTAMP:${stamp}`,
      timed ? `DTSTART:${range.icsStart}` : `DTSTART;VALUE=DATE:${event.start.date.replace(/-/g, '')}`,
      timed ? `DTEND:${range.icsEnd}` : `DTEND;VALUE=DATE:${event.end.date.replace(/-/g, '')}`,
      `SUMMARY:${escapeIcsText(event.summary)}`,
      `DESCRIPTION:${escapeIcsText(event.description)}`,
      'TRANSP:TRANSPARENT',
      'X-DAYLINE-MANAGED:TRUE',
      'END:VEVENT',
    );
  }
  lines.push('END:VCALENDAR');
  return `${lines.join('\r\n')}\r\n`;
}
