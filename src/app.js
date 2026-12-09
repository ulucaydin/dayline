import '@fontsource-variable/dm-sans/wght.css';
import './icons.css';
import './style.css';
import { getCaptureAvailability, updateCaptureKey } from './capture-api.js';
import { createVoiceControls } from './dictation.js';
import { intakeProviders, recordingMinuteOptions, voiceProviders } from './voice-providers.js';
import {
  daysFrom, initialState, isClockTime, isToday, isWorkspaceChange, localDate, makeBackup, makeTask, mergeTasks,
  newId, normalizeTask, orderTasks, parseBackup, parseCapture, readState, sampleTasks, saveState,
} from './tasks.js';
import { isVoiceReference, matchVoiceTasks, parseVoiceTasks } from './voice-tasks.js';
import { applyTaskSync, newSyncState, trackTaskChanges } from './task-sync-state.js';
import { startTaskSync, syncMessages } from './task-sync.js';
import {
  buildCalendarIcs, connectGcal, disconnectGcal, disconnectServerGcal, exchangeServerGcalCode,
  fetchServerGcalStatus, isGcalConnected, localTimeZone, readGcalConfig, requestGcalAuthCode, saveGcalConfig,
  saveServerGcalConfig, syncTasksToGoogleCalendar, triggerServerGcalSync,
} from './google-calendar.js';
import {
  calendarPage, collectionPage, focusContent, gcalDialogContent, icon, installContent, moreContent, navigation,
  pageHeading, pages, quickCapturePreview, searchResults, settingsContent, taskDialogContent, taskFormValues, todayPage, voiceResults,
} from './views.js';

const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
const main = $('#page-content');
const toast = $('#toast');
const editor = $('#editor');
const search = $('#search');
const focus = $('#focus');
const settings = $('#settings');
const gcalDialog = $('#gcal');
const mobileMore = $('#mobile-more');
const install = $('#install');
const local = initialState();
const rendered = new WeakMap();
const dialogReturn = new WeakMap();

const withTaskSync = (workspace) => workspace.sync ? workspace : { ...workspace, sync: newSyncState(workspace.tasks) };
let state = withTaskSync(local.state);
let canSave = state === local.state ? local.saved : saveState(state);
let today = localDate();
let calendarDate = today;
let calendarMonth = today.slice(0, 7);
let gcalConfig = readGcalConfig();
let gcalServer = null;
let gcalSyncing = false;
let gcalResyncQueued = false;
let gcalError = '';
let gcalAutoTimer;
let gcalStatusPollTimer;
let view = readView();
let sort = 'smart';
let activeSpace = 'all';
let suggestionId = null;
let expanded = false;
let upcomingExpanded = false;
let installPrompt;
let undoAction;
let toastTimeout;
let finishedSession;
let requestedViewFocus = false;
let reopenSearch = false;
let openedTaskId;
let savedTaskFields;
let focusTaskKey;
let queueSync;
let syncStatus = import.meta.env.PROD ? 'connecting' : 'local';
let captureAvailability;
let savingCaptureKey = false;
let latestVoiceChanges = [];
let voiceChoice;
let lastVoiceTask;
const voice = createVoiceControls(() => ({
  provider: captureAvailability?.providers?.[state.voiceProvider] === false ? 'device' : state.voiceProvider,
  intakeProvider: captureAvailability?.providers?.[state.intakeProvider] === false ? 'device' : state.intakeProvider,
  recordingSeconds: state.recordingMinutes * 60,
  date: today,
}), finishVoice);

const isStandalone = () => matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
const shortcut = /Mac|iPhone|iPad/.test(navigator.platform) ? '⌘ K' : 'Ctrl K';
$('#search-shortcut').textContent = shortcut;
if (isStandalone()) $('#sidebar-install')?.setAttribute('hidden', '');

function readView() {
  const hash = location.hash.slice(1);
  return Object.hasOwn(pages, hash) ? hash : 'today';
}

function getTask(id, tasks = state.tasks) {
  return tasks.find((task) => task.id === id);
}

function markUp(element, html) {
  if (rendered.get(element) === html) return;
  element.innerHTML = html;
  rendered.set(element, html);
}

function focusKey(element) {
  if (!element || element === document.body) return '';
  if (element.id) return `#${CSS.escape(element.id)}`;
  if (element.matches('summary') && element.getAttribute('aria-label')) {
    return `summary[aria-label="${CSS.escape(element.getAttribute('aria-label'))}"]`;
  }
  if (element.dataset.action) {
    const attrs = Object.entries(element.dataset)
      .filter(([key]) => ['action', 'id', 'value'].includes(key))
      .map(([key, value]) => `[data-${key}="${CSS.escape(value)}"]`).join('');
    return `${element.localName}${attrs}`;
  }
  if (element.matches('a[href]')) return `a[href="${CSS.escape(element.getAttribute('href'))}"]`;
  return '';
}

function visibleElement(selector) {
  return selector ? $$(selector).find((element) => element.getClientRects().length > 0) : null;
}

function openDialog(dialog, content) {
  voice.cancel();
  const previous = $('dialog[open]');
  const trigger = previous ? dialogReturn.get(previous) : focusKey(document.activeElement);
  if (previous && previous !== dialog) previous.close();
  if (content !== undefined) dialog.innerHTML = content;
  dialogReturn.set(dialog, trigger);
  if (!dialog.open) dialog.showModal();
}

function closeDialog() {
  $('dialog[open]')?.close();
}

function paintQuickCapturePreview() {
  const input = $('#quick-capture-input', main);
  const preview = $('#quick-capture-preview', main);
  if (!input || !preview) return;
  const hasText = Boolean(input.value.trim());
  const submit = $('#quick-capture-submit', main);
  const kbd = $('.capture-kbd', main);
  if (submit) submit.hidden = !hasText;
  if (kbd) kbd.hidden = hasText;
  markUp(preview, quickCapturePreview(input.value, { today, view, activeSpace, selectedDate: calendarDate }));
}

function shiftMonth(ym, delta) {
  const [y, m] = ym.split('-').map(Number);
  return localDate(new Date(y, m - 1 + delta, 1, 12)).slice(0, 7);
}

function activeGcalConfig() {
  if (gcalServer?.available) {
    return {
      clientId: gcalServer.clientId || gcalConfig.clientId,
      calendarId: gcalServer.calendarId || gcalConfig.calendarId || 'primary',
      autoSync: gcalServer.clientId ? gcalServer.autoSync : true,
      keepCompleted: gcalServer.clientId ? gcalServer.keepCompleted : gcalConfig.keepCompleted,
      lastSyncedAt: gcalServer.lastSyncedAt,
      lastSummary: gcalServer.lastSummary,
    };
  }
  return gcalConfig;
}

function gcalRuntime() {
  if (gcalServer?.available) {
    return {
      serverMode: true,
      configured: Boolean(gcalServer.configured),
      hasSecret: Boolean(gcalServer.hasSecret),
      connected: Boolean(gcalServer.connected),
      syncing: gcalSyncing,
      dirty: false,
      autoSync: Boolean(gcalServer.autoSync),
      error: gcalError || gcalServer.lastError || '',
      lastSyncedAt: gcalServer.lastSyncedAt,
      lastSummary: gcalServer.lastSummary,
    };
  }
  return {
    serverMode: false,
    configured: Boolean(gcalConfig.clientId),
    hasSecret: false,
    connected: isGcalConnected(),
    syncing: gcalSyncing,
    dirty: gcalConfig.dirty,
    autoSync: gcalConfig.autoSync,
    error: gcalError,
    lastSyncedAt: gcalConfig.lastSyncedAt,
    lastSummary: gcalConfig.lastSummary,
  };
}

function paintGcalAlert() {
  const runtime = gcalRuntime();
  const needsAttention = !runtime.syncing && (
    Boolean(runtime.error)
    || (runtime.configured && !runtime.connected && (runtime.dirty || runtime.serverMode))
  );
  const desktopBtn = $('.gcal-alert-pill');
  const mobileBtn = $('.mobile-gcal-alert');
  if (desktopBtn) {
    desktopBtn.hidden = !needsAttention;
    const text = $('.gcal-alert-text', desktopBtn);
    if (text) text.textContent = runtime.error ? 'Calendar error' : 'Reconnect Calendar';
  }
  if (mobileBtn) mobileBtn.hidden = !needsAttention;
}

async function refreshGcalServerStatus() {
  const status = await fetchServerGcalStatus();
  if (status?.available) {
    gcalServer = status;
    if (!status.lastError) gcalError = '';
    paintGcalAlert();
    paintGcalDialog();
    if (view === 'calendar') renderWorkspace();
  }
  return status;
}

function paintGcalDialog() {
  if (!gcalDialog.open) return;
  gcalDialog.innerHTML = gcalDialogContent(activeGcalConfig(), gcalRuntime(), location.origin);
}

async function openGcalDialog() {
  gcalConfig = readGcalConfig();
  openDialog(gcalDialog, gcalDialogContent(activeGcalConfig(), gcalRuntime(), location.origin));
  await refreshGcalServerStatus();
}

async function saveGcalForm(form, { silent = false } = {}) {
  const data = new FormData(form);
  const clientId = String(data.get('clientId') ?? '').trim();
  const clientSecret = String(data.get('clientSecret') ?? '').trim();
  const calendarId = String(data.get('calendarId') ?? '').trim() || 'primary';
  const autoSync = data.get('autoSync') === 'on';
  const keepCompleted = data.get('keepCompleted') === 'on';

  if (gcalServer?.available) {
    gcalSyncing = true;
    gcalError = '';
    paintGcalDialog();
    try {
      gcalServer = await saveServerGcalConfig({
        clientId,
        ...(clientSecret ? { clientSecret } : {}),
        calendarId,
        autoSync,
        keepCompleted,
        timeZone: localTimeZone(),
      });
      gcalConfig = saveGcalConfig({ clientId, calendarId, autoSync, keepCompleted, dirty: false });
      if (!silent) notify('Google Calendar settings saved on server.');
    } catch (error) {
      gcalError = error instanceof Error ? error.message : 'Could not save Google Calendar settings.';
      if (!silent) notify(gcalError);
    } finally {
      gcalSyncing = false;
      paintGcalAlert();
      paintGcalDialog();
      renderWorkspace();
    }
    return;
  }

  const keepChanged = keepCompleted !== gcalConfig.keepCompleted;
  gcalConfig = saveGcalConfig({
    clientId,
    calendarId,
    autoSync,
    keepCompleted,
    ...(keepChanged ? { dirty: true, lastFullSyncAt: null } : {}),
  });
  gcalError = '';
  paintGcalAlert();
  paintGcalDialog();
  renderWorkspace();
  if (!silent) notify('Google Calendar settings saved.');
  if (gcalConfig.autoSync && gcalConfig.dirty && isGcalConnected() && navigator.onLine) {
    scheduleGcalAutoSync(500);
  }
}

async function runGcalSync({ interactive = true, forceFull = false } = {}) {
  if (gcalServer?.available) {
    if (gcalSyncing) return;
    gcalSyncing = true;
    gcalError = '';
    paintGcalDialog();
    renderWorkspace();
    try {
      queueSync?.(0);
      const result = await triggerServerGcalSync();
      if (result.status) gcalServer = result.status;
      if (interactive) notify(`Google Calendar synced: ${result.summary}.`);
    } catch (error) {
      gcalError = error instanceof Error ? error.message : 'Google Calendar sync failed.';
      await refreshGcalServerStatus();
      if (interactive) notify(gcalError);
    } finally {
      gcalSyncing = false;
      paintGcalAlert();
      paintGcalDialog();
      renderWorkspace();
    }
    return;
  }

  if (gcalSyncing) {
    gcalResyncQueued = true;
    return;
  }
  gcalSyncing = true;
  gcalResyncQueued = false;
  gcalError = '';
  paintGcalDialog();
  renderWorkspace();
  try {
    const result = await syncTasksToGoogleCalendar(state.tasks, { interactive, forceFull });
    gcalConfig = result.config;
    if (interactive) notify(`Google Calendar synced: ${result.summary}.`);
  } catch (error) {
    gcalError = error instanceof Error ? error.message : 'Google Calendar sync failed.';
    if (gcalConfig.clientId) gcalConfig = saveGcalConfig({ dirty: true });
    if (interactive) notify(gcalError);
  } finally {
    gcalSyncing = false;
    const followUp = gcalResyncQueued;
    gcalResyncQueued = false;
    if (followUp && gcalConfig.clientId) {
      gcalConfig = saveGcalConfig({ dirty: true });
    }
    paintGcalAlert();
    paintGcalDialog();
    renderWorkspace();
    if (followUp && gcalConfig.autoSync && isGcalConnected() && navigator.onLine) {
      window.clearTimeout(gcalAutoTimer);
      gcalAutoTimer = window.setTimeout(() => runGcalSync({ interactive: false }), 400);
    }
  }
}

async function handleGcalConnect() {
  const form = $('#gcal-settings-form', gcalDialog);
  if (form) await saveGcalForm(form, { silent: true });

  if (gcalServer?.available) {
    if (!gcalServer.clientId || !gcalServer.hasSecret) {
      gcalError = 'Save both Client ID and Client Secret first.';
      paintGcalDialog();
      return;
    }
    gcalSyncing = true;
    gcalError = '';
    paintGcalDialog();
    try {
      const code = await requestGcalAuthCode(gcalServer.clientId);
      queueSync?.(0);
      const result = await exchangeServerGcalCode(code);
      if (result.status) gcalServer = result.status;
      notify(`Google Calendar connected & synced: ${result.summary}.`);
    } catch (error) {
      gcalError = error instanceof Error ? error.message : 'Could not connect to Google Calendar.';
      notify(gcalError);
    } finally {
      gcalSyncing = false;
      paintGcalAlert();
      paintGcalDialog();
      renderWorkspace();
    }
    return;
  }

  if (!gcalConfig.clientId) {
    gcalError = 'Enter your Google OAuth Client ID first.';
    paintGcalDialog();
    return;
  }
  gcalSyncing = true;
  gcalError = '';
  paintGcalDialog();
  try {
    await connectGcal(gcalConfig.clientId, { prompt: 'consent' });
  } catch (error) {
    gcalError = error instanceof Error ? error.message : 'Could not connect to Google Calendar.';
    gcalSyncing = false;
    paintGcalAlert();
    paintGcalDialog();
    notify(gcalError);
    return;
  }
  gcalSyncing = false;
  await runGcalSync({ interactive: true, forceFull: true });
}

function scheduleGcalAutoSync(delay = 2_500) {
  if (gcalServer?.available) {
    if (gcalServer.connected && gcalServer.autoSync) {
      window.clearTimeout(gcalStatusPollTimer);
      gcalStatusPollTimer = window.setTimeout(() => { refreshGcalServerStatus(); }, 3_500);
    }
    return;
  }
  if (!gcalConfig.clientId) return;
  if (!gcalConfig.dirty) {
    gcalConfig = saveGcalConfig({ dirty: true });
  }
  if (gcalSyncing) {
    gcalResyncQueued = true;
    return;
  }
  if (!gcalConfig.autoSync || !isGcalConnected() || !navigator.onLine) {
    paintGcalAlert();
    paintGcalDialog();
    if (view === 'calendar') renderWorkspace();
    return;
  }
  window.clearTimeout(gcalAutoTimer);
  gcalAutoTimer = window.setTimeout(() => runGcalSync({ interactive: false }), delay);
}

function exportCalendarIcs() {
  const ics = buildCalendarIcs(state.tasks, { keepCompleted: gcalConfig.keepCompleted });
  const blob = new Blob([ics], { type: 'text/calendar;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = `dayline-${today}.ics`;
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1_000);
  notify('Calendar (.ics) exported.');
}

function renderWorkspace({ restore = true } = {}) {
  const active = document.activeElement;
  const activeKey = focusKey(active);
  const existingInput = $('#quick-capture-input', main);
  const draftCapture = existingInput ? {
    value: existingInput.value,
    focused: active === existingInput,
    start: existingInput.selectionStart,
    end: existingInput.selectionEnd,
  } : null;

  const nav = navigation(view, state.tasks);
  markUp($('#desktop-nav'), nav.desktop);
  markUp($('#mobile-nav'), nav.mobile);
  markUp($('#page-heading'), pageHeading(view, today));
  document.title = `${pages[view].label} · Dayline`;

  markUp(main, view === 'today'
    ? todayPage(state, { today, activeSpace, sort, suggestionId, expanded, upcomingExpanded })
    : view === 'calendar'
      ? calendarPage(state, { today, selectedDate: calendarDate, calendarMonth, gcal: gcalRuntime() })
      : collectionPage(state, { view, today, sort }));

  const nextInput = $('#quick-capture-input', main);
  if (draftCapture?.value && nextInput) {
    nextInput.value = draftCapture.value;
    if (draftCapture.focused && restore && !$('dialog[open]')) {
      nextInput.focus({ preventScroll: true });
      if (draftCapture.start !== null && draftCapture.end !== null) {
        nextInput.setSelectionRange(draftCapture.start, draftCapture.end);
      }
    }
  }
  paintQuickCapturePreview();
  paintVoiceResults();
  if (restore && active && !active.isConnected && !$('dialog[open]')) {
    const fallback = active.dataset.action === 'check' ? $('.task-check input', main) ?? $('#quick-capture-input', main) : null;
    (visibleElement(activeKey) ?? fallback ?? $('#page-title'))?.focus({ preventScroll: true });
  }
  if (search.open) paintSearch();
  if (editor.open) paintTaskDetails();
  if (focus.open && state.session) paintFocusTask();
  paintTimer();
  paintGcalAlert();
  voice.paint();
}

function commit(update, fromSync = false) {
  const latest = withTaskSync((canSave && readState()) || state);
  const next = update(latest);
  if (next === latest && fromSync) return;
  if (!fromSync) next.sync = trackTaskChanges(latest, next.tasks);
  if (next.session && !next.tasks.some((task) => task.id === next.session.taskId && !task.completedAt)) {
    next.session = null;
  }
  state = next;
  const saved = saveState(state);
  const lostStorage = canSave && !saved;
  canSave = saved;
  renderWorkspace();
  if (!fromSync && next.sync !== latest.sync) {
    queueSync?.(0);
    scheduleGcalAutoSync();
  } else if (fromSync && next.tasks !== latest.tasks && !gcalServer?.available) {
    scheduleGcalAutoSync();
  }
  if (lostStorage) notify('Device storage is full or unavailable. Export your tasks to keep a copy.', { persistent: true });
}

function updateTask(id, update) {
  let before;
  let after;
  commit((current) => ({
    ...current,
    tasks: current.tasks.map((task) => {
      if (task.id !== id) return task;
      before = task;
      after = { ...update(task), updatedAt: Math.max(Date.now(), task.updatedAt + 1) };
      return after;
    }),
  }));
  return { before, after };
}

function notify(message, { undo, persistent = false } = {}) {
  window.clearTimeout(toastTimeout);
  undoAction = undo;
  const container = $('dialog[open]') ?? document.body;
  if (toast.parentElement !== container) container.append(toast);
  const panel = document.createElement('div');
  panel.className = 'toast-panel';
  panel.innerHTML = `${icon('check-circle')} <span></span>`;
  $('span', panel).textContent = message;
  if (undo) {
    const button = document.createElement('button');
    button.className = 'text-button';
    button.dataset.action = 'undo';
    button.textContent = 'Undo';
    panel.append(button);
  }
  const close = document.createElement('button');
  close.className = 'icon-button';
  close.dataset.action = 'dismiss-toast';
  close.setAttribute('aria-label', 'Dismiss message');
  close.innerHTML = icon('x');
  panel.append(close);
  toast.replaceChildren(panel);
  if (!persistent) {
    toastTimeout = window.setTimeout(() => {
      if (!toast.contains(document.activeElement)) dismissToast();
    }, undo ? 12_000 : 5_500);
  }
}

function dismissToast() {
  undoAction = undefined;
  const hadFocus = toast.contains(document.activeElement);
  toast.replaceChildren();
  if (hadFocus) ($('dialog[open] [data-action="close"]') ?? $('#page-title')).focus({ preventScroll: true });
}

function clearSamples() {
  let removed = [];
  commit((current) => {
    removed = current.tasks.filter((task) => task.sample);
    return { ...current, tasks: current.tasks.filter((task) => !task.sample) };
  });
  if (!removed.length) return;
  if (settings.open) {
    settings.innerHTML = settingsContent(state, shortcut, syncMessages[syncStatus]);
    paintCaptureSettings();
    $('button[data-action="close"]', settings).focus();
  }
  notify('Example tasks cleared.', {
    undo: () => commit((current) => ({ ...current, tasks: mergeTasks(current.tasks, removed).tasks })),
  });
}

function paintCaptureSettings() {
  if (!settings.open) return;
  const providers = captureAvailability?.providers;
  for (const [id, current, choices] of [
    ['voice-provider', state.voiceProvider, voiceProviders],
    ['intake-provider', state.intakeProvider, intakeProviders],
  ]) {
    const select = document.getElementById(id);
    for (const option of select.options) {
      option.disabled = option.value !== 'device' && option.value !== current && !providers?.[option.value];
    }
    select.value = current;
    $(`#${id}-help`).textContent = current !== 'device' && !providers?.[current]
      ? 'Provider unavailable. Dayline can capture on this device.' : choices[current].description;
  }
  if (['openai', 'gemini'].includes(state.voiceProvider) && state.voiceProvider === state.intakeProvider && providers?.[state.voiceProvider]) {
    $('#voice-provider-help').textContent = `Uses ${voiceProviders[state.voiceProvider].label} to transcribe and interpret a recording in one request.`;
  }

  $('#capture-key-forms').hidden = !captureAvailability?.canSaveKeys;
  const availability = $('#capture-key-availability');
  const message = captureAvailability?.canSaveKeys
    ? 'Keys are encrypted and stored with your Dayline account. Usage follows your provider’s API billing.'
    : captureAvailability === undefined ? 'Checking key storage…' : 'Key setup is unavailable right now.';
  if (availability.textContent !== message) availability.textContent = message;
  for (const form of $$('[data-capture-key]', settings)) {
    const saved = captureAvailability?.personalKeys?.[form.dataset.captureKey];
    form.elements.key.placeholder = saved ? 'Paste a replacement key' : '';
    const remove = $('[data-action="remove-capture-key"]', form);
    remove.hidden = !saved;
    remove.disabled = savingCaptureKey;
    $('button[type="submit"]', form).disabled = savingCaptureKey;
  }
}

async function openSettings() {
  openDialog(settings, settingsContent(state, shortcut, syncMessages[syncStatus]));
  paintCaptureSettings();
  const select = $('#voice-provider', settings);
  const previous = captureAvailability;
  const available = await getCaptureAvailability();
  if (select === $('#voice-provider', settings) && previous === captureAvailability && !savingCaptureKey) {
    captureAvailability = available;
    paintCaptureSettings();
  }
}

async function saveCaptureKey(form, remove = false) {
  if (savingCaptureKey || !captureAvailability?.canSaveKeys) return;
  const provider = form.dataset.captureKey;
  const status = $('[data-key-status]', form);
  const value = remove ? null : form.elements.key.value.trim();
  form.reset();
  savingCaptureKey = true;
  status.textContent = remove ? 'Removing key…' : 'Saving key…';
  paintCaptureSettings();
  try {
    captureAvailability = await updateCaptureKey(provider, value);
    if (remove && (state.voiceProvider === provider || state.intakeProvider === provider)) {
      commit((current) => ({
        ...current,
        voiceProvider: current.voiceProvider === provider ? 'device' : current.voiceProvider,
        intakeProvider: current.intakeProvider === provider ? 'device' : current.intakeProvider,
      }));
    }
    status.textContent = remove ? 'Key removed.' : 'Key saved.';
  } catch {
    status.textContent = remove ? 'Couldn’t remove the key. Try again.' : 'Couldn’t save the key. Check it and try again.';
  } finally {
    savingCaptureKey = false;
    paintCaptureSettings();
  }
}

function paintTaskEditActions(form) {
  const dirty = Object.entries(savedTaskFields).some(([name, value]) => {
    const input = form.elements.namedItem(name);
    return input.value !== value || input.validity.badInput;
  });
  $('button[type="submit"]', form).disabled = !dirty;
  $('[data-action="discard-task-edits"]', form).hidden = !dirty;
}

function paintTaskDetails(refresh = []) {
  const task = getTask(openedTaskId);
  $('#editor-heading', editor).textContent = task?.title ?? 'Task unavailable';
  $('#voice-task', editor).disabled = !task;
  $('#task-unavailable', editor).hidden = Boolean(task);
  const form = $('#task-edit-form', editor);
  form.hidden = !task;
  if (!task) return;

  const values = taskFormValues(task);
  for (const [name, value] of Object.entries(values)) {
    const input = form.elements.namedItem(name);
    const untouched = input.value === savedTaskFields[name] && !input.validity.badInput;
    if ((refresh.includes(name) || untouched) && (input.value !== value || input.validity.badInput)) input.value = value;
  }
  for (const group of $$('[data-field-group]', form)) {
    const currentVal = form.elements.namedItem(group.dataset.fieldGroup)?.value;
    for (const btn of $$('.segmented-btn', group)) {
      btn.setAttribute('aria-pressed', String(btn.dataset.value === currentVal));
    }
  }
  const clockInput = $('#task-edit-clock', form);
  if (clockInput) {
    const dueTimeVal = form.elements.namedItem('dueTime')?.value ?? '';
    clockInput.value = isClockTime(dueTimeVal) ? dueTimeVal : '';
  }
  savedTaskFields = values;
  $('#task-completed', form).hidden = !task.completedAt;
  const done = task.steps.filter((step) => step.done).length;
  $('#task-steps-progress', form).textContent = task.steps.length ? `${done} of ${task.steps.length} complete` : '';
  paintTaskEditActions(form);
}

function openTask(id, listen = false) {
  const task = getTask(id);
  if (!task) return;
  reopenSearch = search.open;
  openedTaskId = id;
  savedTaskFields = taskFormValues(task);
  openDialog(editor, taskDialogContent(task, savedTaskFields));
  $('#editor-heading', editor).tabIndex = -1;
  paintTaskDetails();
  if (listen) voice.toggle('task', { taskId: id });
}

function resetTaskEdit() {
  $('#task-edit-error', editor).textContent = '';
  $('#editor-heading', editor).focus({ preventScroll: true });
  paintTaskDetails(Object.keys(savedTaskFields));
}

function saveTaskEdit(form) {
  const task = getTask(openedTaskId);
  if (!task) return;
  const error = $('#task-edit-error', form);
  const values = Object.fromEntries(new FormData(form));
  const normalized = normalizeTask({ ...task, ...values, minutes: Number(values.minutes) });
  if (!normalized) {
    error.textContent = 'Enter a task name.';
    $('#task-edit-title', form).focus();
    return;
  }

  const stepsChanged = values.stepTitles !== savedTaskFields.stepTitles;
  const stepTitles = stepsChanged ? values.stepTitles.split('\n').map((line) => line.trim()).filter(Boolean) : null;
  if (stepTitles && (stepTitles.length > 20 || stepTitles.some((title) => title.length > 140))) {
    error.textContent = 'Use up to 20 steps, with 140 characters per step.';
    $('.task-edit-steps', form).open = true;
    form.elements.stepTitles.focus();
    return;
  }

  const changes = Object.keys(savedTaskFields).filter((name) =>
    name !== 'stepTitles' && values[name] !== savedTaskFields[name] && normalized[name] !== task[name]);
  if (!changes.length && !stepTitles) return resetTaskEdit();
  const patch = Object.fromEntries(changes.map((field) => [field, normalized[field]]));
  const { before, after } = updateTask(task.id, (current) => ({
    ...current,
    ...patch,
    steps: stepTitles ? replaceSteps(stepTitles, current.steps) : current.steps,
    sample: false,
  }));
  if (!after) {
    error.textContent = 'This task is no longer available.';
    return;
  }
  resetTaskEdit();
  notify('Task updated.', {
    undo: () => updateTask(after.id, (task) => task.updatedAt === after.updatedAt ? before : task),
  });
}

function speakInWorkspace() {
  $('#voice-main', main)?.scrollIntoView({ block: 'nearest' });
  voice.toggle('workspace', {
    plan: view === 'today' ? today : view === 'calendar' ? calendarDate : '',
    space: view === 'work' || view === 'personal' ? view : view === 'today' && activeSpace !== 'all' ? activeSpace : 'inbox',
  });
}

function paintVoiceResults() {
  const root = $('#voice-results', main);
  if (!root) return;
  const entries = latestVoiceChanges.flatMap(({ id, created }) => {
    const task = getTask(id);
    return task ? [{ task, created }] : [];
  });
  const choices = voiceChoice?.ids.map((id) => getTask(id)).filter(Boolean) ?? [];
  markUp(root, voiceResults(entries, choices, today));
}

function replaceSteps(titles, previous) {
  const unmatched = [...previous];
  return titles.map((text) => text.trim().slice(0, 140)).filter(Boolean).slice(0, 20).map((title) => {
    const match = unmatched.findIndex((step) => step.title === title);
    return match >= 0 ? unmatched.splice(match, 1)[0] : { id: newId(), title, done: false };
  });
}

function voiceTaskFields(task, fields) {
  const { minutes, complete, appendNote, steps, addSteps, ...changes } = fields;
  const next = { ...task, ...changes };
  if (minutes !== undefined) next.minutes = minutes || null;
  if (complete !== undefined) next.completedAt = complete ? task.completedAt ?? Date.now() : null;
  if (appendNote) next.notes = [next.notes, appendNote].filter(Boolean).join('\n').slice(0, 1_800);
  if (steps) next.steps = replaceSteps(steps, task.steps);
  if (addSteps) next.steps = [...next.steps, ...replaceSteps(addSteps, [])].slice(0, 20);
  return next;
}

function voiceTargets(tasks, name, taskId, recent) {
  const relative = isVoiceReference(name);
  if (taskId || relative) {
    const task = tasks.get(taskId || recent);
    if (!task || (!relative && !matchVoiceTasks([task], name).length)) return [];
    return [task];
  }
  return matchVoiceTasks([...tasks.values()], name);
}

function undoVoiceChanges(changes) {
  commit((current) => ({
    ...current,
    tasks: current.tasks.flatMap((task) => {
      const change = changes.get(task.id);
      if (!change || task.updatedAt !== change.after.updatedAt) return [task];
      return change.before ? [{ ...change.before, updatedAt: Math.max(Date.now(), task.updatedAt + 1) }] : [];
    }),
  }));
  latestVoiceChanges = [];
  voiceChoice = null;
  lastVoiceTask = null;
  paintVoiceResults();
}

function applyVoiceActions(commands, context) {
  const changes = new Map();
  let choice;
  let issue = '';
  let recent = lastVoiceTask;
  commit((current) => {
    const tasks = new Map(current.tasks.map((task) => [task.id, task]));
    for (const command of commands) {
      if (command.kind === 'unclear') {
        issue ||= context.taskId ? 'Say what to change, like “Move it to Friday.”' : 'Try saying a task to add or a change to a named task.';
        continue;
      }
      if (command.kind === 'create') {
        const { complete, ...fields } = command.fields;
        const plan = fields.due && fields.due > today ? '' : context.plan ?? '';
        const task = voiceTaskFields(makeTask({ space: context.space ?? 'inbox', plan }), fields);
        tasks.set(task.id, task);
        changes.set(task.id, { before: null, after: task });
        recent = task.id;
        if (view === 'today' && isToday(task, today)) {
          if (!$('.focus-button', main) && changes.size === 1) suggestionId = task.id;
          if (activeSpace !== 'all' && activeSpace !== task.space) activeSpace = 'all';
        }
        continue;
      }
      const matches = voiceTargets(tasks, command.target, context.taskId, recent);
      if (matches.length !== 1) {
        if (matches.length > 1 && !choice) {
          choice = { command, ids: matches.map((task) => task.id), date: context.date };
        } else {
          issue ||= command.target && !isVoiceReference(command.target)
            ? 'I couldn’t identify one task named “' + command.target + '.” Tap its mic to try again.'
            : 'Say which task to update, or tap its mic.';
        }
        continue;
      }
      const task = matches[0];
      const next = voiceTaskFields(task, command.fields);
      recent = task.id;
      if (JSON.stringify(next) === JSON.stringify(task)) continue;
      const after = { ...next, sample: false, updatedAt: Math.max(Date.now(), task.updatedAt + 1) };
      const before = changes.has(task.id) ? changes.get(task.id).before : task;
      tasks.set(task.id, after);
      changes.set(task.id, { before, after });
    }
    return changes.size ? { ...current, tasks: [...tasks.values()] } : current;
  });
  const openChange = editor.open && changes.get(openedTaskId);
  if (openChange?.before) {
    // A new voice update takes precedence for the fields it changed. Keep drafts in the other fields.
    const before = taskFormValues(openChange.before);
    const after = taskFormValues(openChange.after);
    const changed = Object.keys(after).filter((name) => before[name] !== after[name]);
    paintTaskDetails(changed);
    if (changed.includes('stepTitles')) $('.task-edit-steps', editor).open = true;
  }
  latestVoiceChanges = [...changes].map(([id, { before }]) => ({ id, created: !before }));
  voiceChoice = choice;
  lastVoiceTask = changes.size > 1 ? null : recent;
  paintVoiceResults();
  if (changes.size) {
    const added = latestVoiceChanges.filter(({ created }) => created).length;
    const updated = changes.size - added;
    const count = (verb, value) => value ? verb + ' ' + value + (value === 1 ? ' task.' : ' tasks.') : '';
    notify([count('Added', added), count('Updated', updated)].filter(Boolean).join(' '), {
      undo: () => undoVoiceChanges(changes),
    });
  }
  return issue || (!changes.size && !choice ? 'No task changed.' : '');
}

function finishVoice(text, remote, context) {
  const local = parseVoiceTasks(text, context.date, Boolean(context.taskId));
  const localCount = local.filter(({ kind }) => kind !== 'unclear').length;
  const remoteCount = remote?.filter(({ kind }) => kind !== 'unclear').length ?? 0;
  const lostUpdate = local.some(({ kind }) => kind === 'update') && !remote?.some(({ kind }) => kind === 'update');
  return applyVoiceActions(remoteCount && remoteCount >= localCount && !lostUpdate ? remote : local, context);
}

function chooseVoiceTask(id) {
  const choice = voiceChoice;
  if (!choice?.ids.includes(id)) return;
  voice.cancel();
  const issue = applyVoiceActions([{ ...choice.command, target: '' }], { taskId: id, date: choice.date });
  if (issue) notify(issue);
  $('#voice-main', main)?.focus({ preventScroll: true });
}

function toggleTask(id, done) {
  const changedAt = done ? Date.now() : null;
  const { before, after } = updateTask(id, (task) => ({ ...task, completedAt: changedAt }));
  if (!after) return;
  notify(done ? 'Task completed.' : 'Task reopened.', {
    undo: () => updateTask(id, (task) => task.completedAt === changedAt ? { ...task, completedAt: before.completedAt } : task),
  });
}

function submitQuickCapture(form) {
  const input = form.elements.text;
  const raw = input.value.trim();
  if (!raw) return;
  const parsed = parseCapture(raw, today);
  if (!parsed.title) return;
  const defaultSpace = view === 'work' || view === 'personal'
    ? view
    : view === 'today' && activeSpace !== 'all' ? activeSpace : 'inbox';
  let due = parsed.due ?? '';
  let plan = parsed.due && parsed.due > today ? '' : (view === 'today' ? today : '');
  if (view === 'calendar' && !due) {
    due = calendarDate;
    plan = calendarDate === today ? today : '';
  }
  const task = makeTask({ space: defaultSpace, ...parsed, due, plan });
  input.value = '';
  commit((current) => ({ ...current, tasks: [...current.tasks, task] }));
  if (view === 'today' && isToday(task, today) && activeSpace !== 'all' && activeSpace !== task.space) {
    activeSpace = 'all';
    renderWorkspace();
  }
  paintQuickCapturePreview();
  notify(`Added “${task.title}”.`, {
    undo: () => commit((current) => ({ ...current, tasks: current.tasks.filter((item) => item.id !== task.id) })),
  });
}

function deferTask(id) {
  const tomorrow = daysFrom(today, 1);
  const { before, after } = updateTask(id, (task) => ({
    ...task,
    plan: tomorrow,
    due: task.due && task.due <= today ? tomorrow : task.due,
  }));
  if (!after) return;
  if (suggestionId === id) suggestionId = null;
  notify('Moved to tomorrow.', {
    undo: () => updateTask(id, (task) => task.updatedAt === after.updatedAt ? before : task),
  });
}

function addFocusStep(form) {
  if (!state.session) return;
  const input = form.elements.step;
  const title = input.value.trim().slice(0, 140);
  if (!title) return;
  const task = getTask(state.session.taskId);
  if (!task || task.steps.length >= 20) {
    notify('Tasks can have up to 20 steps.');
    return;
  }
  input.value = '';
  updateTask(task.id, (current) => ({
    ...current,
    steps: [...current.steps, { id: newId(), title, done: false }],
  }));
  $('#focus-add-step input', focus)?.focus({ preventScroll: true });
}

function planTask(id, plan) {
  const { before, after } = updateTask(id, (task) => ({ ...task, plan }));
  if (!after) return;
  const stillDue = !plan && isToday(after, today);
  notify(plan ? 'Planned for today.' : stillDue ? 'Today’s plan removed. The due date still applies.' : 'Removed from today’s plan.', {
    undo: () => updateTask(id, (task) => task.plan === plan ? { ...task, plan: before.plan } : task),
  });
}

function deleteTask(id) {
  let removed;
  commit((current) => {
    removed = getTask(id, current.tasks);
    return { ...current, tasks: current.tasks.filter((task) => task.id !== id) };
  });
  if (!removed) return;
  notify('Task deleted.', {
    undo: () => commit((current) => ({
      ...current,
      tasks: getTask(id, current.tasks) ? current.tasks : [...current.tasks, removed],
    })),
  });
}

function pickAnother() {
  const candidates = state.tasks.filter((task) =>
    !task.completedAt && isToday(task, today) && (activeSpace === 'all' || activeSpace === task.space),
  );
  const ordered = orderTasks(candidates, { today, energy: state.energy });
  if (ordered.length < 2) return;
  const index = Math.max(0, ordered.findIndex((task) => task.id === suggestionId));
  suggestionId = ordered[(index + 1) % ordered.length].id;
  renderWorkspace();
  notify(`Suggested next: ${getTask(suggestionId).title}`);
}

function paintSearch() {
  markUp($('#search-results'), searchResults(state.tasks, $('#search-query').value));
}

function openSearch() {
  $('#search-query').value = '';
  paintSearch();
  openDialog(search);
  $('#search-query').focus();
}

function remaining(session, now = Date.now()) {
  if (!session) return 0;
  return session.endAt ? Math.max(0, session.endAt - now) : session.remaining;
}

function timeText(milliseconds) {
  const totalSeconds = Math.ceil(milliseconds / 1000);
  return `${String(Math.floor(totalSeconds / 60)).padStart(2, '0')}:${String(totalSeconds % 60).padStart(2, '0')}`;
}

function paintTimer() {
  const session = state.session;
  const timeLeft = remaining(session);
  const value = timeText(timeLeft);
  const running = Boolean(session?.endAt && timeLeft);
  $('.focus-shortcut').hidden = !session;
  $('.mobile-focus').hidden = !session;
  $('.focus-shortcut-time').textContent = timeLeft ? `Focus · ${value}` : 'Focus · Done';
  if (!focus.open) return;
  if (!session) {
    focus.close();
    return;
  }
  const clock = $('#focus-timer');
  if (clock && clock.textContent !== value) clock.textContent = value;
  const pct = session.duration ? Math.max(0, Math.min(100, (timeLeft / session.duration) * 100)) : 0;
  const fill = $('#focus-progress-fill', focus);
  if (fill) fill.style.width = `${pct}%`;
  const bar = $('.focus-progress', focus);
  if (bar) bar.setAttribute('aria-valuenow', String(Math.round(pct)));
  const currentMinutes = Math.round(session.duration / 60_000);
  for (const pill of $$('.preset-pill', focus)) {
    pill.setAttribute('aria-pressed', String(Number(pill.dataset.minutes) === currentMinutes));
  }
  const toggle = $('[data-action="timer-toggle"]', focus);
  if (toggle) markUp(toggle, running ? `${icon('pause')} Pause` : timeLeft ? `${icon('play')} Resume` : `${icon('arrow-clockwise')} Restart`);
}

function paintFocusTask() {
  const task = getTask(state.session.taskId);
  const key = JSON.stringify([task.title, task.space, task.notes, task.steps]);
  if (focusTaskKey === key) return;
  focusTaskKey = key;
  const target = focusKey(document.activeElement);
  const timeLeft = remaining(state.session);
  const pct = state.session.duration ? Math.max(0, Math.min(100, (timeLeft / state.session.duration) * 100)) : 0;
  focus.innerHTML = focusContent(task, state.session, timeText(timeLeft), pct);
  const previous = target && $(target, focus);
  previous?.focus?.({ preventScroll: true });
}

function openFocus(id) {
  const task = getTask(id);
  if (!task || task.completedAt) return;
  if (state.session?.taskId !== id) {
    const minutes = Math.min(task.minutes || state.focusMinutes, state.focusMinutes);
    const duration = minutes * 60_000;
    commit((current) => ({
      ...current, session: { taskId: id, duration, remaining: duration, endAt: Date.now() + duration },
    }));
  }
  if (!state.session) return;
  focusTaskKey = null;
  paintFocusTask();
  openDialog(focus);
  paintTimer();
}

function changeTimer(update) {
  commit((current) => current.session ? { ...current, session: update(current.session) } : current);
}

function toggleTimer() {
  changeTimer((session) => {
    const timeLeft = remaining(session);
    if (session.endAt && timeLeft) return { ...session, endAt: null, remaining: timeLeft };
    const resumeFrom = timeLeft || session.duration;
    return { ...session, endAt: Date.now() + resumeFrom, remaining: resumeFrom };
  });
}

function setDuration(duration) {
  changeTimer((session) => ({
    ...session,
    duration,
    remaining: duration,
    endAt: session.endAt && remaining(session) ? Date.now() + duration : null,
  }));
}

function extendTimer(minutes = 5) {
  const extra = minutes * 60_000;
  changeTimer((session) => {
    const timeLeft = remaining(session);
    const nextRemaining = Math.min(3_600_000, timeLeft + extra);
    const nextDuration = Math.min(3_600_000, Math.max(session.duration, nextRemaining));
    return {
      ...session,
      duration: nextDuration,
      remaining: nextRemaining,
      endAt: session.endAt && timeLeft ? Date.now() + nextRemaining : null,
    };
  });
}

function tick() {
  const now = Date.now();
  const date = localDate(new Date(now));
  if (date !== today) {
    today = date;
    suggestionId = null;
    renderWorkspace();
  }
  const endAt = state.session?.endAt;
  if (endAt && endAt <= now && finishedSession !== endAt) {
    finishedSession = endAt;
    changeTimer((session) => session.endAt === endAt ? { ...session, endAt: null, remaining: 0 } : session);
    notify('Focus session finished.');
  }
  paintTimer();
}

async function showInstall() {
  if (installPrompt) {
    const prompt = installPrompt;
    installPrompt = undefined;
    closeDialog();
    try {
      await prompt.prompt();
      return;
    } catch {
      // The custom instructions also work when the browser dismisses its prompt.
    }
  }
  const standalone = isStandalone();
  openDialog(install, installContent(standalone));
}

function exportTasks() {
  const blob = new Blob([makeBackup(state.tasks)], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = `dayline-${today}.json`;
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1_000);
  notify('Backup exported.');
}

async function importTasks(event) {
  const file = event.target.files?.[0];
  event.target.value = '';
  if (!file) return;
  try {
    if (file.size > 8_000_000) throw new Error('This backup is too large to import.');
    const imported = parseBackup(await file.text());
    let changed = 0;
    commit((current) => {
      const result = mergeTasks(current.tasks, imported);
      changed = result.changed;
      return { ...current, tasks: result.tasks };
    });
    notify(changed ? `Imported ${changed} ${changed === 1 ? 'task' : 'tasks'}.` : 'Your tasks are already up to date.');
  } catch (error) {
    notify(error instanceof SyntaxError ? 'Choose a valid Dayline backup file.' : error.message);
  }
}

const actions = {
  'voice-main': speakInWorkspace,
  'voice-task': () => openedTaskId && voice.toggle('task', { taskId: openedTaskId }),
  'voice-edit': (button) => openTask(button.dataset.id, true),
  'voice-choose': (button) => chooseVoiceTask(button.dataset.id),
  'remove-capture-key': (button) => saveCaptureKey(button.form, true),
  edit: (button) => openTask(button.dataset.id),
  'discard-task-edits': resetTaskEdit,
  'set-field-choice': (button) => {
    const form = $('#task-edit-form', editor);
    if (!form) return;
    const { field, value } = button.dataset;
    form.elements[field].value = value;
    for (const sibling of $$(`[data-field-group="${field}"] .segmented-btn`, form)) {
      sibling.setAttribute('aria-pressed', String(sibling.dataset.value === value));
    }
    if (field === 'dueTime') {
      const clockInput = $('#task-edit-clock', form);
      if (clockInput) clockInput.value = '';
    }
    paintTaskEditActions(form);
  },
  'set-field-minutes': (button) => {
    const form = $('#task-edit-form', editor);
    if (!form) return;
    form.elements.minutes.value = button.dataset.minutes;
    paintTaskEditActions(form);
  },
  'set-field-date': (button) => {
    const form = $('#task-edit-form', editor);
    if (!form) return;
    const offset = button.dataset.offset;
    form.elements[button.dataset.field].value = offset === '' ? '' : daysFrom(today, Number(offset));
    paintTaskEditActions(form);
  },
  'delete-open-task': () => {
    const id = openedTaskId;
    if (!id) return;
    closeDialog();
    deleteTask(id);
  },
  'focus-open-task': () => {
    const id = openedTaskId;
    if (id) openFocus(id);
  },
  'complete-suggested': (button) => toggleTask(button.dataset.id, true),
  plan: (button) => planTask(button.dataset.id, today),
  unplan: (button) => planTask(button.dataset.id, ''),
  defer: (button) => deferTask(button.dataset.id),
  delete: (button) => deleteTask(button.dataset.id),
  filter: (button) => {
    activeSpace = button.dataset.value;
    suggestionId = null;
    renderWorkspace();
  },
  sort: (button) => {
    sort = button.dataset.value;
    renderWorkspace();
  },
  energy: (button) => {
    const energy = button.dataset.value;
    suggestionId = null;
    commit((current) => ({ ...current, energy }));
  },
  'energy-toggle': () => {
    suggestionId = null;
    commit((current) => ({ ...current, energy: current.energy === 'light' ? 'any' : 'light' }));
  },
  another: pickAnother,
  search: openSearch,
  more: () => openDialog(mobileMore, moreContent(view, isStandalone())),
  settings: openSettings,
  install: showInstall,
  close: closeDialog,
  focus: (button) => openFocus(button.dataset.id),
  'resume-focus': () => state.session && openFocus(state.session.taskId),
  'focus-complete': (button) => {
    closeDialog();
    toggleTask(button.dataset.id, true);
  },
  'focus-defer': (button) => {
    const id = button.dataset.id;
    commit((current) => current.session?.taskId === id ? { ...current, session: null } : current);
    closeDialog();
    deferTask(id);
  },
  'timer-toggle': toggleTimer,
  'timer-reset': () => state.session && setDuration(state.session.duration),
  'timer-preset': (button) => state.session && setDuration(Number(button.dataset.minutes) * 60_000),
  'timer-extend': () => state.session && extendTimer(5),
  'show-examples': () => commit((current) => current.tasks.length ? current : { ...current, tasks: sampleTasks(today) }),
  'remove-examples': clearSamples,
  'dismiss-toast': dismissToast,
  'mobile-route': closeDialog,
  'cal-prev': () => {
    calendarMonth = shiftMonth(calendarMonth, -1);
    calendarDate = calendarMonth === today.slice(0, 7) ? today : `${calendarMonth}-01`;
    renderWorkspace();
  },
  'cal-next': () => {
    calendarMonth = shiftMonth(calendarMonth, 1);
    calendarDate = calendarMonth === today.slice(0, 7) ? today : `${calendarMonth}-01`;
    renderWorkspace();
  },
  'cal-today': () => {
    calendarMonth = today.slice(0, 7);
    calendarDate = today;
    renderWorkspace();
  },
  'cal-select': (button) => {
    calendarDate = button.dataset.date;
    calendarMonth = calendarDate.slice(0, 7);
    renderWorkspace();
  },
  'gcal-open': openGcalDialog,
  'gcal-connect': handleGcalConnect,
  'gcal-sync': () => runGcalSync({ interactive: true, forceFull: true }),
  'gcal-disconnect': async () => {
    if (gcalServer?.available) {
      try {
        gcalServer = await disconnectServerGcal();
      } catch (error) {
        notify(error instanceof Error ? error.message : 'Could not disconnect Google Calendar.');
        return;
      }
    } else {
      disconnectGcal();
    }
    gcalError = '';
    paintGcalAlert();
    paintGcalDialog();
    renderWorkspace();
    notify('Disconnected from Google Calendar.');
  },
  'gcal-export-ics': exportCalendarIcs,
  'gcal-copy-origin': async (button) => {
    try {
      await navigator.clipboard.writeText(button.dataset.origin);
      notify('Origin copied to clipboard.');
    } catch {
      notify('Copy the origin text manually.');
    }
  },
  export: exportTasks,
  import: () => $('#backup-file').click(),
  undo: () => {
    const action = undoAction;
    dismissToast();
    action?.();
    notify('Change undone.');
  },
};

document.addEventListener('click', (event) => {
  const trigger = event.target.closest('button[data-action], a[data-action]');
  const popover = event.target.closest('.popover');
  for (const item of $$('.popover[open]')) {
    if (item !== popover || trigger) item.open = false;
  }
  if (trigger) {
    if (popover?.classList.contains('task-menu')) $('summary', popover).focus();
    const action = actions[trigger.dataset.action];
    action?.(trigger);
  }
});

document.addEventListener('submit', (event) => {
  const form = event.target;
  if (form.id === 'quick-capture-form') {
    event.preventDefault();
    submitQuickCapture(form);
  } else if (form.id === 'focus-add-step') {
    event.preventDefault();
    addFocusStep(form);
  } else if (form.id === 'gcal-settings-form') {
    event.preventDefault();
    saveGcalForm(form);
  } else if (form.hasAttribute('data-capture-key')) {
    event.preventDefault();
    saveCaptureKey(form);
  } else if (form.id === 'task-edit-form') {
    event.preventDefault();
    saveTaskEdit(form);
  }
});

document.addEventListener('change', (event) => {
  const target = event.target;
  if (target.id === 'sort-by') {
    sort = target.value;
    renderWorkspace();
  } else if (target.id === 'voice-provider') {
    commit((current) => ({ ...current, voiceProvider: target.value }));
    paintCaptureSettings();
  } else if (target.id === 'intake-provider') {
    commit((current) => ({ ...current, intakeProvider: target.value }));
    paintCaptureSettings();
  } else if (target.id === 'recording-limit') {
    const recordingMinutes = Number(target.value);
    if (recordingMinuteOptions.includes(recordingMinutes)) commit((current) => ({ ...current, recordingMinutes }));
  } else if (target.id === 'default-length') {
    commit((current) => ({ ...current, focusMinutes: Number(target.value) }));
  } else if (target.id === 'timer-length') {
    setDuration(Number(target.value) * 60_000);
  } else if (target.dataset.action === 'check') {
    toggleTask(target.dataset.id, target.checked);
  } else if (target.dataset.action === 'step' && state.session) {
    const checked = target.checked;
    updateTask(state.session.taskId, (task) => ({
      ...task,
      steps: task.steps.map((step) => step.id === target.dataset.id ? { ...step, done: checked } : step),
    }));
  }
});

document.addEventListener('input', (event) => {
  if (event.target.id === 'search-query') paintSearch();
  if (event.target.id === 'quick-capture-input') paintQuickCapturePreview();
  const form = event.target.form;
  if (form?.id === 'task-edit-form') {
    if (event.target.id === 'task-edit-clock') {
      const val = event.target.value;
      form.elements.dueTime.value = val;
      for (const sibling of $$('[data-field-group="dueTime"] .segmented-btn', form)) {
        sibling.setAttribute('aria-pressed', String(sibling.dataset.value === val));
      }
    }
    $('#task-edit-error', form).textContent = '';
    paintTaskEditActions(form);
  }
});

document.addEventListener('keydown', (event) => {
  if (event.isComposing) return;
  const open = $('dialog[open]');
  if (event.key === 'Escape') {
    if (open) {
      event.preventDefault();
      open.close();
      return;
    }
    if (voice.cancel()) event.preventDefault();
    const popover = $('.popover[open]');
    if (popover) {
      popover.open = false;
      $('summary', popover).focus();
    }
  }
  const typing = Boolean(event.target.closest('input, select, textarea, [contenteditable]'));
  if (event.key.toLowerCase() === 'k' && (event.metaKey || event.ctrlKey) && !open) {
    event.preventDefault();
    openSearch();
  } else if (event.key === '/' && !event.metaKey && !event.ctrlKey && !event.altKey && !open && !typing) {
    const input = $('#quick-capture-input', main);
    if (input) {
      event.preventDefault();
      input.scrollIntoView({ block: 'nearest' });
      input.focus();
    }
  } else if (event.key.toLowerCase() === 'n' && !event.repeat && !event.metaKey && !event.ctrlKey && !event.altKey && !open && !typing) {
    event.preventDefault();
    speakInWorkspace();
  } else if (event.key === 'Enter' && event.target.id === 'search-query') {
    const result = $('.search-result');
    if (result) {
      event.preventDefault();
      openTask(result.dataset.id);
    }
  }
});

for (const dialog of $$('dialog')) {
  dialog.addEventListener('close', () => {
    if (dialog === editor && !editor.open) {
      voice.cancel('task');
      openedTaskId = null;
      savedTaskFields = null;
    }
    if (dialog === settings && !settings.open) {
      for (const form of $$('[data-capture-key]', settings)) form.reset();
    }
    if (dialog.contains(toast)) document.body.append(toast);
    if ($('dialog[open]')) return;
    if (dialog === editor && reopenSearch) {
      reopenSearch = false;
      paintSearch();
      const trigger = dialogReturn.get(dialog);
      dialogReturn.set(search, trigger);
      search.showModal();
      $('#search-query').focus();
      return;
    }
    const trigger = visibleElement(dialogReturn.get(dialog));
    if (!requestedViewFocus) (trigger ?? (dialog === editor ? $('#page-title') : null))?.focus({ preventScroll: true });
  });
  dialog.addEventListener('click', (event) => {
    if (event.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    if (event.clientX < rect.left || event.clientX > rect.right || event.clientY < rect.top || event.clientY > rect.bottom) {
      dialog.close();
    }
  });
}

main.addEventListener('toggle', (event) => {
  if (!event.target.isConnected) return;
  if (event.target.classList.contains('completed-today')) expanded = event.target.open;
  else if (event.target.classList.contains('upcoming-drawer')) upcomingExpanded = event.target.open;
}, true);
$('#backup-file').addEventListener('change', importTasks);
$('.skip-link').addEventListener('click', (event) => {
  event.preventDefault();
  $('#main-content').focus();
});
window.addEventListener('hashchange', () => {
  const next = readView();
  if (view === next) return;
  voice.cancel();
  view = next;
  activeSpace = 'all';
  suggestionId = null;
  reopenSearch = false;
  requestedViewFocus = true;
  closeDialog();
  renderWorkspace({ restore: false });
  window.scrollTo(0, 0);
  $('#page-title').focus({ preventScroll: true });
  requestAnimationFrame(() => { requestedViewFocus = false; });
});
window.addEventListener('storage', (event) => {
  if (!isWorkspaceChange(event) || !canSave) return;
  const incoming = readState();
  if (incoming) {
    const session = state.session;
    const previous = state.sync.pending[0]?.key;
    state = withTaskSync(incoming);
    renderWorkspace();
    if (focus.open && session?.taskId !== state.session?.taskId) focus.close();
    if (state.sync.pending.length && previous !== state.sync.pending[0].key) queueSync?.();
  }
});
window.addEventListener('beforeinstallprompt', (event) => {
  event.preventDefault();
  installPrompt = event;
});
window.addEventListener('appinstalled', () => {
  installPrompt = undefined;
  $('#sidebar-install')?.setAttribute('hidden', '');
  notify('Dayline installed.');
});
document.addEventListener('visibilitychange', () => {
  if (!document.hidden) {
    tick();
    refreshGcalServerStatus();
    gcalConfig = readGcalConfig();
    if (!gcalServer?.available && gcalConfig.autoSync && gcalConfig.dirty && isGcalConnected() && navigator.onLine) {
      scheduleGcalAutoSync(500);
    }
  }
});
window.addEventListener('online', () => {
  refreshGcalServerStatus();
  gcalConfig = readGcalConfig();
  if (!gcalServer?.available && gcalConfig.autoSync && gcalConfig.dirty && isGcalConnected()) {
    scheduleGcalAutoSync(500);
  }
});
window.addEventListener('pagehide', () => voice.cancel());

renderWorkspace();
refreshGcalServerStatus();
if (import.meta.env.PROD) {
  queueSync = startTaskSync({
    read: () => state.sync,
    apply: (sent, result) => commit((current) => applyTaskSync(current, sent, result), true),
    status: (status) => {
      syncStatus = status;
      const message = $('#sync-status');
      if (message && message.textContent !== syncMessages[status]) message.textContent = syncMessages[status];
    },
  });
}
if (!canSave) notify('Device storage is unavailable. Export your tasks to keep a copy.', { persistent: true });
tick();
window.setInterval(tick, 1000);

if (import.meta.env.PROD && 'serviceWorker' in navigator) {
  navigator.serviceWorker.register(new URL('./sw.js', document.baseURI)).catch((error) => {
    console.warn('Dayline offline cache could not start.', error);
  });
}
