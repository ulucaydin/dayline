import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  buildCalendarIcs, buildDaylineEvent, computeIncrementalPlan, computeSyncPlan,
  createOrReviveDaylineEvent, daylineEventId, gcalFetch, gcalPatchPayload, isDaylineManagedEvent,
} from '../src/google-calendar.js';
import { dueTimeText, orderTasks, parseCapture } from '../src/tasks.js';
import { intakeProviders, voiceProviders } from '../src/voice-providers.js';
import { parseVoiceTasks } from '../src/voice-tasks.js';
import { resolveMcpUrl } from './dayline-mcp-stdio.mjs';

const today = '2026-12-07'; // Monday

// Shared voice capture contract with the Mac app.
assert.deepEqual(parseVoiceTasks('Call Alex tomorrow. Send report Friday for work.', today, false), [
  { kind: 'create', target: '', fields: { title: 'Call Alex', due: '2026-12-08' } },
  { kind: 'create', target: '', fields: { title: 'Send report', due: '2026-12-11', space: 'work' } },
]);

// Local recovery may return one continuous sentence without model-provided actions.
assert.deepEqual(parseVoiceTasks('Call Alex tomorrow and send the report Friday for work', today, false), [
  { kind: 'create', target: '', fields: { title: 'Call Alex', due: '2026-12-08' } },
  { kind: 'create', target: '', fields: { title: 'Send the report', due: '2026-12-11', space: 'work' } },
]);

const captureCases = [
  ['sign up for the trump account within the next 7 days', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['sign up for the trump account within 7 days', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['sign up for the trump account within next 7 days', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['sign up for the trump account in the next 7 days', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['sign up for the trump account within the next seven days', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['sign up for the trump account within the next week', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['sign up for the trump account within a week', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['sign up for the trump account within the next 2 weeks', { title: 'sign up for the trump account', due: '2026-12-21' }],
  ['sign up for the trump account due within the next 7 days', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['Within the next 7 days: sign up for the trump account', { title: 'sign up for the trump account', due: '2026-12-14' }],
  ['renew passport within the next month', { title: 'renew passport', due: '2027-01-07' }],
  ['renew passport in 2 months', { title: 'renew passport', due: '2027-02-07' }],
  ['Bartley presentation updates by tomorrow evening', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'evening' }],
  ['Bartley presentation updates by tomorrow morning', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'morning' }],
  ['Bartley presentation updates tomorrow afternoon', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'afternoon' }],
  ['Bartley presentation updates by tomorrow in the evening', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'evening' }],
  ['Bartley presentation updates by tomorrow at 5pm', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: '17:00' }],
  ['Bartley presentation updates by tomorrow 9:30 am', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: '09:30' }],
  ['Call Alex at 3pm', { title: 'Call Alex', due: '2026-12-07', dueTime: '15:00' }],
  ['Call Alex by 14:30', { title: 'Call Alex', due: '2026-12-07', dueTime: '14:30' }],
  ['Lunch with Sam tomorrow noon', { title: 'Lunch with Sam', due: '2026-12-08', dueTime: '12:00' }],
  ['Bartley presentation updates by tomorrow evening #work p1 20m', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'evening', space: 'work', priority: 'high', minutes: 20 }],
  ['Bartley presentation updates by Friday morning', { title: 'Bartley presentation updates', due: '2026-12-11', dueTime: 'morning' }],
  ['Bartley presentation updates by end of day Friday', { title: 'Bartley presentation updates', due: '2026-12-11', dueTime: 'eod' }],
  ['Bartley presentation updates by EOD tomorrow', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'eod' }],
  ['Bartley presentation updates first thing tomorrow', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'morning' }],
  ['Bartley presentation updates by EOD', { title: 'Bartley presentation updates', due: '2026-12-07', dueTime: 'eod' }],
  ['Bartley presentation updates this evening', { title: 'Bartley presentation updates', due: '2026-12-07', dueTime: 'evening' }],
  ['Tomorrow morning: Bartley presentation updates', { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'morning' }],
  ['Pay proterty taxes End of January 2027', { title: 'Pay proterty taxes', due: '2027-01-31' }],
  ['Pay property taxes by the end of January 2027', { title: 'Pay property taxes', due: '2027-01-31' }],
  ['Pay property taxes end of Jan 2027 #personal p1 15m', { title: 'Pay property taxes', due: '2027-01-31', space: 'personal', priority: 'high', minutes: 15 }],
  ['Pay property taxes end of January', { title: 'Pay property taxes', due: '2027-01-31' }],
  ['Pay property taxes end of February 2028', { title: 'Pay property taxes', due: '2028-02-29' }],
  ['Pay property taxes end of February 2027', { title: 'Pay property taxes', due: '2027-02-28' }],
  ['Submit my expenses by the end of this week', { title: 'Submit my expenses', due: '2026-12-11' }],
  ['Submit my expenses by end of week', { title: 'Submit my expenses', due: '2026-12-11' }],
  ['Submit my expenses by the end of the week', { title: 'Submit my expenses', due: '2026-12-11' }],
  ['Submit my expenses by EOW #work 15m', { title: 'Submit my expenses', due: '2026-12-11', space: 'work', minutes: 15 }],
  ['Submit my expenses by the end of next week', { title: 'Submit my expenses', due: '2026-12-18' }],
  ['Submit my expenses by the end of the day', { title: 'Submit my expenses', due: '2026-12-07', dueTime: 'eod' }],
  ['End of this week: Submit my expenses', { title: 'Submit my expenses', due: '2026-12-11' }],
  ['Close books by end of this month', { title: 'Close books', due: '2026-12-31' }],
  ['Close books by EOM', { title: 'Close books', due: '2026-12-31' }],
  ['Finalize budget by end of next month', { title: 'Finalize budget', due: '2027-01-31' }],
  ['Renew lease by end of 2027', { title: 'Renew lease', due: '2027-12-31' }],
  ['Ship roadmap by end of Q1 2027', { title: 'Ship roadmap', due: '2027-03-31' }],
  ['Ship roadmap by end of Q1', { title: 'Ship roadmap', due: '2027-03-31' }],
  ['End of January 2027: Pay property taxes', { title: 'Pay property taxes', due: '2027-01-31' }],
  ['Fix the card by next Tuesday. It’s an important item.', { title: 'Fix the car', due: '2026-12-15', priority: 'high' }],
  // Negative checks (no false dates)
  ['Prepare morning standup notes', { title: 'Prepare morning standup notes' }],
  ['Fix night mode contrast', { title: 'Fix night mode contrast' }],
  ['Evening reading list', { title: 'Evening reading list' }],
  ['Fix video aspect ratio 16:9', { title: 'Fix video aspect ratio 16:9' }],
];

for (const [input, expected] of captureCases) {
  assert.deepEqual(parseCapture(input, today), expected, `parseCapture failed on: ${input}`);
}

assert.deepEqual(parseCapture('file taxes within a month', '2026-01-31'), { title: 'file taxes', due: '2026-02-28' });
assert.deepEqual(parseCapture('Submit my expenses by the end of this week', '2026-12-08'), { title: 'Submit my expenses', due: '2026-12-11' });
assert.deepEqual(parseCapture('Submit my expenses by the end of this week', '2026-12-11'), { title: 'Submit my expenses', due: '2026-12-11' });
assert.deepEqual(parseCapture('Submit my expenses by the end of this week', '2026-12-12'), { title: 'Submit my expenses', due: '2026-12-13' });
assert.deepEqual(parseCapture('Submit my expenses by the end of the work week', '2026-12-12'), { title: 'Submit my expenses', due: '2026-12-18' });
assert.deepEqual(parseCapture('Submit my expenses by the end of next week', '2026-12-12'), { title: 'Submit my expenses', due: '2026-12-18' });

// Voice capture and update checks
assert.deepEqual(parseVoiceTasks('sign up for the trump account within the next 7 days', today, false), [
  { kind: 'create', target: '', fields: { title: 'Sign up for the trump account', due: '2026-12-14' } },
]);
assert.deepEqual(parseVoiceTasks('Bartley presentation updates by tomorrow evening', today, false), [
  { kind: 'create', target: '', fields: { title: 'Bartley presentation updates', due: '2026-12-08', dueTime: 'evening' } },
]);
assert.deepEqual(parseVoiceTasks('Move Bartley presentation updates to tomorrow morning', today, false), [
  { kind: 'update', target: 'Bartley presentation updates', fields: { due: '2026-12-08', plan: '2026-12-08', dueTime: 'morning' } },
]);
assert.deepEqual(parseVoiceTasks('Move it to tomorrow at 3pm', today, true), [
  { kind: 'update', target: 'it', fields: { due: '2026-12-08', plan: '2026-12-08', dueTime: '15:00' } },
]);

// Chronological dueTime sorting & formatting checks
assert.equal(dueTimeText('09:30'), '9:30 AM');
assert.equal(dueTimeText('15:00'), '3:00 PM');
assert.equal(dueTimeText('15:00', { compact: true }), '3p');
assert.equal(dueTimeText('morning'), 'Morning');
const sameDayOrdered = orderTasks([
  { id: 'c', title: 'Untimed', due: today, dueTime: '', plan: '', priority: 'normal', minutes: null, createdAt: 1 },
  { id: 'b', title: 'Evening', due: today, dueTime: 'evening', plan: '', priority: 'normal', minutes: null, createdAt: 2 },
  { id: 'a', title: 'Morning', due: today, dueTime: 'morning', plan: '', priority: 'normal', minutes: null, createdAt: 3 },
], { today, sort: 'smart' });
assert.deepEqual(sameDayOrdered.map((t) => t.id), ['a', 'b', 'c']);

// Timed Google Calendar block + midnight rollover + PATCH transition checks
const timedTask = { id: 'timed-1', title: 'Board call', space: 'work', due: '2026-12-08', dueTime: '15:00', plan: '', priority: 'high', minutes: 45, notes: '', steps: [], completedAt: null, sample: false };
const timedEv = buildDaylineEvent(timedTask, { timeZone: 'America/Chicago' });
assert.ok(timedEv.start.dateTime.startsWith('2026-12-08T15:00:00'));
assert.ok(timedEv.end.dateTime.startsWith('2026-12-08T15:45:00'));
assert.equal(timedEv.start.timeZone, 'America/Chicago');
assert.equal(timedEv.start.date, undefined);
const timedPatch = gcalPatchPayload(timedEv);
assert.equal(timedPatch.start.date, null);
assert.equal(timedPatch.end.date, null);

const lateTask = { ...timedTask, id: 'timed-late', dueTime: '23:45', minutes: 30 };
const lateEv = buildDaylineEvent(lateTask, { timeZone: 'America/Chicago' });
assert.ok(lateEv.start.dateTime.startsWith('2026-12-08T23:45:00'));
assert.ok(lateEv.end.dateTime.startsWith('2026-12-09T00:15:00'));

const windowTask = { ...timedTask, id: 'win-1', dueTime: 'morning' };
const windowEv = buildDaylineEvent(windowTask);
assert.equal(windowEv.start.date, '2026-12-08');
assert.equal(windowEv.end.date, '2026-12-09');
assert.ok(windowEv.description.includes('Time window: Morning'));
const windowPatch = gcalPatchPayload(windowEv);
assert.equal(windowPatch.start.dateTime, null);
assert.equal(windowPatch.start.timeZone, null);

const timedIcs = buildCalendarIcs([timedTask, windowTask]);
assert.ok(timedIcs.includes('DTSTART:20261208T150000'));
assert.ok(timedIcs.includes('DTEND:20261208T154500'));
assert.ok(timedIcs.includes('DTSTART;VALUE=DATE:20261208'));
assert.deepEqual(parseVoiceTasks('within the next 7 days', today, true), [
  { kind: 'update', target: '', fields: { due: '2026-12-14' } },
]);
assert.deepEqual(parseVoiceTasks('Pay proterty taxes End of January 2027', today, false), [
  { kind: 'create', target: '', fields: { title: 'Pay proterty taxes', due: '2027-01-31' } },
]);
assert.deepEqual(parseVoiceTasks('Move it to end of January 2027', today, true), [
  { kind: 'update', target: 'it', fields: { due: '2027-01-31', plan: '2027-01-31' } },
]);
assert.deepEqual(parseVoiceTasks('Submit my expenses by the end of this week', '2026-12-08', false), [
  { kind: 'create', target: '', fields: { title: 'Submit my expenses', due: '2026-12-11' } },
]);
assert.deepEqual(parseVoiceTasks('Move expenses to the end of this week', '2026-12-08', false), [
  { kind: 'update', target: 'expenses', fields: { due: '2026-12-11', plan: '2026-12-11' } },
]);

// Google Calendar Dayline-only sync isolation checks
const tasks = [
  { id: 't1', title: 'Board deck', space: 'work', due: '2026-12-10', plan: '', priority: 'high', minutes: 30, notes: 'Q4 metrics', steps: [{ id: 's1', title: 'Draft slides', done: false }], completedAt: null, sample: false },
  { id: 't2', title: 'Book flight', space: 'personal', due: '2026-12-14', plan: '', priority: 'normal', minutes: 10, notes: '', steps: [], completedAt: null, sample: false },
  { id: 't3', title: 'Done task', space: 'work', due: '2026-12-08', plan: '', priority: 'normal', minutes: null, notes: '', steps: [], completedAt: 1700000000000, sample: false },
  { id: 't4', title: 'Undated inbox item', space: 'inbox', due: '', plan: '', priority: 'normal', minutes: null, notes: '', steps: [], completedAt: null, sample: false },
  { id: 't5', title: 'Sample task', space: 'work', due: '2026-12-09', plan: '', priority: 'normal', minutes: null, notes: '', steps: [], completedAt: null, sample: true },
];

const existingT1 = { id: 'gcal-1', ...buildDaylineEvent(tasks[0], { deviceId: 'dev-mac' }) };
const outdatedT2 = { id: 'gcal-2', ...buildDaylineEvent({ ...tasks[1], title: 'Old flight title' }, { deviceId: 'dev-mac' }) };
const orphanedDayline = { id: 'gcal-orphan', ...buildDaylineEvent({ id: 'deleted-task', title: 'Deleted', space: 'work', due: '2026-12-12', plan: '', priority: 'normal', steps: [], completedAt: null }, { deviceId: 'dev-mac' }) };
const otherDeviceDayline = { id: 'gcal-pixel', ...buildDaylineEvent({ id: 'pixel-only-task', title: 'Pixel task', space: 'personal', due: '2026-12-16', plan: '', priority: 'normal', steps: [], completedAt: null }, { deviceId: 'dev-pixel' }) };
const completedDayline = { id: 'gcal-done', ...buildDaylineEvent({ ...tasks[2], completedAt: null }, { deviceId: 'dev-mac' }) };
const nonDaylineMeeting = { id: 'gcal-meeting', summary: '1:1 with VP Eng', start: { dateTime: '2026-12-10T10:00:00Z' }, end: { dateTime: '2026-12-10T10:30:00Z' } };
const nonDaylineAllDay = { id: 'gcal-pto', summary: 'Family holiday', start: { date: '2026-12-14' }, end: { date: '2026-12-15' }, extendedProperties: { private: { otherApp: 'true' } } };
const partialSpoof = { id: 'gcal-spoof', summary: 'Other', extendedProperties: { private: { daylineManaged: 'true' } } };

assert.equal(isDaylineManagedEvent(nonDaylineMeeting), false);
assert.equal(isDaylineManagedEvent(nonDaylineAllDay), false);
assert.equal(isDaylineManagedEvent(partialSpoof), false);
assert.equal(isDaylineManagedEvent(existingT1), true);

const remoteEvents = [existingT1, outdatedT2, orphanedDayline, otherDeviceDayline, completedDayline, nonDaylineMeeting, nonDaylineAllDay, partialSpoof];
const plan = computeSyncPlan(tasks, remoteEvents, { keepCompleted: false, deviceId: 'dev-mac' });
assert.equal(plan.ignoredNonDayline, 3);
assert.equal(plan.ignoredOtherDevice, 1);
assert.equal(plan.unchanged, 1);
assert.equal(plan.toCreate.length, 0);
assert.equal(plan.toUpdate.length, 1);
assert.equal(plan.toUpdate[0].event.id, 'gcal-2');
assert.deepEqual(plan.toDelete.map((e) => e.id).sort(), ['gcal-done', 'gcal-orphan']);

const touchedIds = new Set([...plan.toUpdate.map((u) => u.event.id), ...plan.toDelete.map((d) => d.id)]);
assert.equal(touchedIds.has('gcal-meeting'), false);
assert.equal(touchedIds.has('gcal-pto'), false);
assert.equal(touchedIds.has('gcal-spoof'), false);
assert.equal(touchedIds.has('gcal-pixel'), false);

const planKeep = computeSyncPlan(tasks, remoteEvents, { keepCompleted: true, deviceId: 'dev-mac' });
assert.equal(planKeep.toUpdate.find((u) => u.taskId === 't3')?.payload.summary, '✓ Done task');

// Deterministic base32hex event IDs (Google Calendar v3 requires [0-9a-v]{5,1024})
for (const sampleId of ['t1', '550e8400-e29b-41d4-a716-446655440000', 'x'.repeat(100)]) {
  const eid = daylineEventId(sampleId);
  assert.match(eid, /^[0-9a-v]{5,1024}$/, `Invalid Google Calendar event id: ${eid}`);
  assert.equal(eid, daylineEventId(sampleId));
}

// Fast incremental cache diff
const t1Payload = buildDaylineEvent(tasks[0], { deviceId: 'dev-mac' });
const cache = {
  t1: { eventId: 'gcal-1', hash: t1Payload.extendedProperties.private.daylineHash, date: '2026-12-10', summary: t1Payload.summary },
  t2: { eventId: 'gcal-2', hash: 'stale-hash', date: '2026-12-14', summary: 'Old flight title' },
  deleted: { eventId: 'gcal-orphan', hash: 'abc', date: '2026-12-12', summary: 'Deleted' },
};
const inc = computeIncrementalPlan(tasks, cache, { keepCompleted: false, deviceId: 'dev-mac' });
assert.equal(inc.unchanged, 1);
assert.equal(inc.toCreate.length, 0);
assert.equal(inc.toUpdate.length, 1);
assert.equal(inc.toUpdate[0].eventId, 'gcal-2');
assert.equal(inc.toDelete.length, 1);
assert.equal(inc.toDelete[0].eventId, 'gcal-orphan');

// Retry backoff on 429 & 503
let retryAttempts = 0;
const retryResult = await gcalFetch('https://example.test/events', {}, {
  sleepImpl: async () => {},
  fetchImpl: async () => {
    retryAttempts += 1;
    if (retryAttempts === 1) return { status: 429, ok: false, headers: new Headers({ 'Retry-After': '1' }), json: async () => ({}) };
    if (retryAttempts === 2) return { status: 503, ok: false, headers: new Headers(), json: async () => ({}) };
    return { status: 200, ok: true, headers: new Headers(), json: async () => ({ id: 'ok-1' }) };
  },
});
assert.equal(retryAttempts, 3);
assert.equal(retryResult.id, 'ok-1');

// Idempotent 409 recovery: revives Dayline-owned cancelled event via PATCH
const calls = [];
const revived = await createOrReviveDaylineEvent('https://example.test/events', 't1', t1Payload, {
  sleepImpl: async () => {},
  fetchImpl: async (url, init) => {
    calls.push({ method: init.method || 'GET', url, body: init.body ? JSON.parse(init.body) : null });
    if (init.method === 'POST') return { status: 409, ok: false, headers: new Headers(), json: async () => ({ error: { message: 'Already exists' } }) };
    if (!init.method) return { status: 200, ok: true, headers: new Headers(), json: async () => ({ id: daylineEventId('t1'), status: 'cancelled', ...t1Payload }) };
    return { status: 200, ok: true, headers: new Headers(), json: async () => ({ id: daylineEventId('t1'), status: 'confirmed' }) };
  },
});
assert.equal(revived.status, 'confirmed');
assert.deepEqual(calls.map((c) => c.method), ['POST', 'GET', 'PATCH']);
assert.equal(calls[2].body.status, 'confirmed');

// Idempotent 409 safety: NEVER patches a non-Dayline event; creates with server ID instead
const safeCalls = [];
await createOrReviveDaylineEvent('https://example.test/events', 't2', buildDaylineEvent(tasks[1], { deviceId: 'dev-mac' }), {
  sleepImpl: async () => {},
  fetchImpl: async (url, init) => {
    safeCalls.push({ method: init.method || 'GET', body: init.body ? JSON.parse(init.body) : null });
    if (safeCalls.length === 1) return { status: 409, ok: false, headers: new Headers(), json: async () => ({}) };
    if (safeCalls.length === 2) return { status: 200, ok: true, headers: new Headers(), json: async () => ({ id: daylineEventId('t2'), summary: 'Unrelated meeting' }) };
    return { status: 200, ok: true, headers: new Headers(), json: async () => ({ id: 'server-assigned-id' }) };
  },
});
assert.deepEqual(safeCalls.map((c) => c.method), ['POST', 'GET', 'POST']);
assert.equal(safeCalls[2].body.id, undefined);

const ics = buildCalendarIcs(tasks, { keepCompleted: false });
assert.ok(ics.includes('UID:dayline-t1@dayline.app'));
assert.ok(!ics.includes('UID:dayline-t5@dayline.app'));
assert.ok(ics.includes('TRANSP:TRANSPARENT'));

// Verify all 3 cloud providers (OpenAI, Gemini, Claude Opus) are registered for both voice and intake
for (const provider of ['device', 'openai', 'gemini', 'opus']) {
  assert.ok(Object.hasOwn(voiceProviders, provider), `Missing voice provider: ${provider}`);
  assert.ok(Object.hasOwn(intakeProviders, provider), `Missing intake provider: ${provider}`);
}

// Verify MCP stdio bridge URL resolution priority (CLI > env > .env.deploy.local > localhost)
const tmpEnvFile = path.join(os.tmpdir(), `dayline-mcp-test-${Date.now()}.env`);
fs.writeFileSync(tmpEnvFile, 'DAYLINE_LIVE_URL="https://example.ts.net/dayline/"\n', 'utf8');
try {
  assert.equal(
    resolveMcpUrl({ argv: ['--url', 'https://override.test/mcp'], env: { DAYLINE_MCP_URL: 'https://env.test/mcp' }, envFile: tmpEnvFile }),
    'https://override.test/mcp',
  );
  assert.equal(
    resolveMcpUrl({ argv: [], env: { DAYLINE_MCP_URL: 'https://env.test/mcp' }, envFile: tmpEnvFile }),
    'https://env.test/mcp',
  );
  assert.equal(
    resolveMcpUrl({ argv: [], env: {}, envFile: tmpEnvFile }),
    'https://example.ts.net/dayline/api/mcp',
  );
  assert.equal(
    resolveMcpUrl({ argv: [], env: {}, envFile: path.join(os.tmpdir(), 'does-not-exist-dayline.env') }),
    'http://127.0.0.1:8742/dayline/api/mcp',
  );
} finally {
  fs.unlinkSync(tmpEnvFile);
}

console.log(`Dayline tests passed (${captureCases.length + 17} parser, provider, MCP & Google Calendar reliability checks).`);
