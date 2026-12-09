import {
  dateDistance, dateText, daysFrom, dueTimeText, isClockTime, localDate, nextDate, orderTasks, parseCapture, recommendationReasons, spaces,
} from './tasks.js';
import { intakeProviders, recordingMinuteOptions, voiceProviders } from './voice-providers.js';

const entities = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const scheduleLookahead = 7;
const scheduleDateFormat = new Intl.DateTimeFormat(undefined, { weekday: 'short', month: 'short', day: 'numeric' });
const calendarMonthFormat = new Intl.DateTimeFormat(undefined, { month: 'long', year: 'numeric' });
const calendarDayFormat = new Intl.DateTimeFormat(undefined, { weekday: 'long', month: 'short', day: 'numeric' });
const calendarWeekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const sortOptions = {
  smart: 'Smart sort',
  date: 'Due date',
  quick: 'Shortest first',
  newest: 'Newest first',
};

export const escape = (text) => String(text ?? '').replace(/[&<>"']/g, (character) => entities[character]);
export const icon = (name) => `<i class="ph ph-${name}" aria-hidden="true"></i>`;

export const pages = {
  today: { label: 'Today', icon: 'sun' },
  inbox: { ...spaces.inbox, description: 'Capture fast, sort when you have a clear minute.' },
  calendar: { label: 'Calendar', icon: 'calendar-blank', description: 'See tasks day by day and sync Dayline items with Google Calendar.' },
  upcoming: { label: 'Upcoming', icon: 'list-bullets', description: 'What’s scheduled ahead.' },
  completed: { label: 'Completed', icon: 'check-circle', description: 'Everything you’ve finished.' },
  work: { ...spaces.work, description: 'Decisions, projects, and follow-ups for work.' },
  personal: { ...spaces.personal, description: 'Errands, health, and personal priorities.' },
};

function formatDuration(totalMinutes) {
  if (!totalMinutes || totalMinutes <= 0) return '';
  if (totalMinutes < 60) return `${totalMinutes} min`;
  const hours = Math.floor(totalMinutes / 60);
  const mins = totalMinutes % 60;
  return mins ? `${hours}h ${mins}m` : `${hours}h`;
}

export function navigation(view, tasks) {
  const inbox = tasks.filter((task) => !task.completedAt && task.space === 'inbox').length;
  const link = (page, mobile = false) => {
    const entry = pages[page];
    const current = view === page ? ' aria-current="page"' : '';
    const count = page === 'inbox' && inbox && !mobile ? `<span class="nav-count">${inbox}</span>` : '';
    const mobileDot = page === 'inbox' && inbox && mobile ? `<span class="mobile-badge" aria-hidden="true">${inbox > 9 ? '9+' : inbox}</span>` : '';
    return `<a class="${mobile ? 'mobile-link' : 'sidebar-link'}" href="#${page}"${current}>
      <span class="nav-icon ${page === 'work' || page === 'personal' ? page : ''}">${icon(entry.icon)}${mobileDot}</span>
      <span>${entry.label}</span>${count}
    </a>`;
  };
  return {
    desktop: `<div class="nav-group">${['today', 'inbox', 'calendar', 'upcoming', 'completed'].map((page) => link(page)).join('')}</div>
      <div class="nav-group space-nav"><h2>Spaces</h2>${['work', 'personal'].map((page) => link(page)).join('')}</div>`,
    mobile: `${link('today', true)}${link('inbox', true)}
      <button class="mobile-link mobile-add" data-action="voice-main" data-voice-control="workspace" data-voice-label="Speak"><span><span class="mic-symbol" aria-hidden="true"></span></span>Speak</button>
      ${link('calendar', true)}
      <button class="mobile-link" data-action="more" aria-haspopup="dialog"${['upcoming', 'work', 'personal', 'completed'].includes(view) ? ' aria-current="page"' : ''}>
        <span>${icon('dots-three')}</span>More
      </button>`,
  };
}

export function pageHeading(view, today) {
  const entry = pages[view];
  if (view === 'today') {
    const date = new Date(`${today}T12:00:00`).toLocaleDateString(undefined, {
      weekday: 'short', month: 'short', day: 'numeric',
    });
    return `<div class="today-heading">
      <h1 id="page-title" tabindex="-1">${entry.label}</h1>
      <div class="eyebrow">${icon('sun-horizon')} <time datetime="${today}">${escape(date)}</time></div>
    </div>`;
  }
  const eyebrow = `${icon(entry.icon)} <span>${view === 'work' || view === 'personal' ? 'Spaces' : 'Workspace'}</span>`;
  return `<div class="eyebrow">${eyebrow}</div>
    <h1 id="page-title" tabindex="-1">${entry.label}</h1>
    <p>${entry.description}</p>`;
}

function spaceBadge(space) {
  return `<span class="space-badge ${space}"><span aria-hidden="true"></span>${spaces[space].label}</span>`;
}

function scheduleBadge(task, today, view) {
  if (task.completedAt) {
    const date = localDate(new Date(task.completedAt));
    return `<span class="meta-item">${dateText(date, today)}</span>`;
  }
  const timing = (date) => dateText(date, today).replace(/^(Today|Tomorrow|Yesterday)$/, (label) => label.toLowerCase());
  const timeSuffix = task.dueTime ? ` · ${dueTimeText(task.dueTime)}` : '';
  if (task.due) {
    if (task.due < today) {
      return `<time class="meta-chip is-overdue" datetime="${task.due}" title="Due ${escape(task.due)}">Overdue · ${escape(dateText(task.due, today))}${escape(timeSuffix)}</time>`;
    }
    if (task.due === today) {
      return `<time class="meta-chip is-due-today" datetime="${task.due}" title="Due ${escape(task.due)}">Due today${escape(timeSuffix)}</time>`;
    }
    return `<time class="meta-item" datetime="${task.due}" title="Due ${escape(task.due)}">${icon('calendar-blank')} Due ${escape(timing(task.due))}${escape(timeSuffix)}</time>`;
  }
  if (task.plan && view !== 'today' && view !== 'schedule') {
    return `<span class="meta-item">${icon('calendar-blank')} ${escape(dateText(task.plan, today))}${escape(timeSuffix)}</span>`;
  }
  if (task.dueTime) {
    return `<span class="meta-chip is-time">${icon('clock')} ${escape(dueTimeText(task.dueTime))}</span>`;
  }
  return '';
}

export function quickCapturePreview(text, { today, view, activeSpace, selectedDate = '' }) {
  const trimmed = text.trim();
  if (!trimmed) return '';
  const parsed = parseCapture(trimmed, today);
  const chips = [];
  const defaultSpace = view === 'work' || view === 'personal'
    ? view
    : view === 'today' && activeSpace !== 'all' ? activeSpace : 'inbox';
  const space = parsed.space ?? defaultSpace;
  chips.push(`<span class="preview-chip ${space}"><span class="preview-dot ${space}" aria-hidden="true"></span>${spaces[space].label}</span>`);
  const timeTag = parsed.dueTime ? ` · ${dueTimeText(parsed.dueTime)}` : '';
  if (parsed.due) {
    chips.push(`<span class="preview-chip">${icon('calendar-blank')} Due ${escape(dateText(parsed.due, today))}${escape(timeTag)}</span>`);
  } else if (view === 'calendar' && selectedDate) {
    chips.push(`<span class="preview-chip">${icon('calendar-blank')} ${escape(dateText(selectedDate, today))}${escape(timeTag)}</span>`);
  } else if (view === 'today') {
    chips.push(`<span class="preview-chip">${icon('sun')} Today${escape(timeTag)}</span>`);
  } else if (parsed.dueTime) {
    chips.push(`<span class="preview-chip">${icon('clock')} ${escape(dueTimeText(parsed.dueTime))}</span>`);
  }
  if (parsed.priority === 'high') chips.push(`<span class="preview-chip is-high">${icon('flag')} High</span>`);
  else if (parsed.priority === 'low') chips.push(`<span class="preview-chip">Low</span>`);
  if (parsed.minutes) chips.push(`<span class="preview-chip">${icon('clock')} ${parsed.minutes} min</span>`);
  return chips.join('');
}

function captureBar(view, selectedDate = '', today = '') {
  const selectedLabel = selectedDate && today ? dateText(selectedDate, today) : selectedDate;
  const placeholders = {
    today: 'Add a task… e.g. Recap Fri !high #work 15m',
    inbox: 'Quick thought to sort later…',
    calendar: selectedLabel ? `Add a task for ${selectedLabel}…` : 'Add a dated task…',
    work: 'Add a work task… e.g. Q4 review tomorrow 30m',
    personal: 'Add a personal task…',
    upcoming: 'Add a dated task… e.g. Dentist next Tuesday',
  };
  const placeholder = placeholders[view] ?? 'Capture a task…';
  return `<section class="capture-bar" aria-label="Quick capture">
    <form id="quick-capture-form" class="capture-form">
      <span class="capture-leading" aria-hidden="true">${icon('plus')}</span>
      <input id="quick-capture-input" name="text" type="text" maxlength="220" autocomplete="off"
        placeholder="${placeholder}" aria-label="Capture a task" />
      <kbd class="capture-kbd" aria-hidden="true">/</kbd>
      <button type="submit" id="quick-capture-submit" class="button primary capture-submit" hidden>Add</button>
      <span class="capture-divider" aria-hidden="true"></span>
      <button type="button" id="voice-main" class="voice-inline" data-action="voice-main" data-voice-control="workspace" data-voice-label="Speak" aria-label="Speak">
        <span class="mic-symbol" aria-hidden="true"></span>
        <span class="voice-label">Speak</span>
      </button>
    </form>
    <div id="quick-capture-preview" class="capture-preview" aria-live="polite"></div>
    <p class="voice-status" data-voice-status="workspace" role="status" aria-atomic="true"></p>
    <div id="voice-results"></div>
  </section>`;
}

function voiceCaptureTask() {
  return `<div class="voice-capture voice-capture-compact">
    <button type="button" id="voice-task" class="voice-trigger voice-trigger-compact" data-action="voice-task" data-voice-control="task" data-voice-label="Update by voice" aria-label="Update by voice" aria-describedby="voice-task-hint">
      <span class="voice-emblem" aria-hidden="true"><span class="mic-symbol" aria-hidden="true"></span></span>
      <span class="voice-caption"><span class="voice-label">Update by voice</span><span id="voice-task-hint" class="voice-hint">Try “Move it to Friday” or “Make it high priority.”</span></span>
    </button>
    <p class="voice-status" data-voice-status="task" role="status" aria-atomic="true"></p>
  </div>`;
}

export function taskList(tasks, { today, view, activeSpace = 'all', suggestedId = null, label = 'Tasks' }) {
  const hideSpace = view === 'inbox' || view === 'work' || view === 'personal'
    || (view === 'today' && activeSpace !== 'all');
  return `<ul class="task-list" aria-label="${escape(label)}">${tasks.map((task) => {
    const id = escape(task.id);
    const title = escape(task.title);
    const checkText = task.completedAt ? 'Reopen' : 'Complete';
    const menuBtn = (action, text, symbol, extra = '') =>
      `<button class="menu-item${extra}" data-action="${action}" data-id="${id}">${icon(symbol)} ${text}</button>`;
    const isPlannedToday = Boolean(task.plan && task.plan <= today);
    const planAction = isPlannedToday
      ? menuBtn('unplan', 'Remove from today', 'minus-circle')
      : menuBtn('plan', 'Plan for today', 'sun');
    const overdue = !task.completedAt && Boolean(task.due && task.due < today);
    const isSuggested = Boolean(suggestedId && task.id === suggestedId && !task.completedAt);
    const stepsDone = task.steps.filter((step) => step.done).length;
    const metaParts = [
      hideSpace ? '' : spaceBadge(task.space),
      scheduleBadge(task, today, view),
      task.minutes && !task.completedAt ? `<span class="meta-item">${icon('clock')} ${task.minutes}m</span>` : '',
      task.priority === 'high' && !task.completedAt ? `<span class="meta-chip is-high">${icon('flag')} High</span>` : '',
      task.steps.length && !task.completedAt ? `<span class="meta-item">${icon('list-bullets')} ${stepsDone}/${task.steps.length}</span>` : '',
    ].filter(Boolean);

    const trailingQuick = task.completedAt ? '' : view === 'inbox'
      ? `<button class="quick-triage" data-action="plan" data-id="${id}" title="Plan for today">${icon('sun')} Today</button>`
      : `<button class="icon-button row-action" data-action="focus" data-id="${id}" aria-label="Start focus on ${title}" title="Start focus">${icon('play')}</button>
         <button class="icon-button row-action row-voice" data-action="voice-edit" data-id="${id}" aria-label="Update ${title} by voice" title="Update by voice"><span class="mic-symbol" aria-hidden="true"></span></button>`;

    return `<li class="task-row${task.completedAt ? ' is-complete' : ''}${overdue ? ' is-overdue' : ''}${isSuggested ? ' is-suggested' : ''}">
      <label class="task-check">
        <input type="checkbox" data-action="check" data-id="${id}" aria-label="${checkText} ${title}"${task.completedAt ? ' checked' : ''} />
        <span class="check-circle" aria-hidden="true">${icon('check')}</span>
      </label>
      <div class="task-info">
        <button class="task-title" data-action="edit" data-id="${id}">${title}</button>
        ${metaParts.length ? `<div class="task-meta">${metaParts.join('')}</div>` : ''}
      </div>
      <div class="task-trailing">
        ${trailingQuick}
        <details class="popover task-menu">
          <summary class="icon-button" aria-label="Actions for ${title}">${icon('dots-three')}</summary>
          <div class="menu-panel">
            ${task.completedAt ? '' : menuBtn('focus', 'Start focus', 'play') + planAction + menuBtn('defer', 'Move to tomorrow', 'calendar-blank') + menuBtn('voice-edit', 'Update by voice', 'pencil-simple')}
            ${menuBtn('delete', 'Delete task', 'trash', ' danger')}
          </div>
        </details>
      </div>
    </li>`;
  }).join('')}</ul>`;
}

function sortMenu(sort) {
  const currentLabel = sortOptions[sort] ?? sortOptions.smart;
  return `<details class="popover sort-menu">
    <summary class="sort-trigger" aria-label="Sort tasks: ${currentLabel}">
      ${icon(sort === 'smart' ? 'sparkle' : 'sort-ascending')}
      <span>${currentLabel}</span>
      ${icon('caret-down')}
    </summary>
    <div class="menu-panel sort-panel" role="menu">
      ${Object.entries(sortOptions).map(([value, label]) => `<button class="menu-item${sort === value ? ' is-active' : ''}" role="menuitemradio" aria-checked="${sort === value}" data-action="sort" data-value="${value}">
        ${icon(sort === value ? 'check' : 'sort-ascending')} ${label}
      </button>`).join('')}
    </div>
  </details>`;
}

function todayToolbar(activeSpace, sort, energy) {
  const filterButtons = [
    ['all', 'All'], ['work', 'Work'], ['personal', 'Personal'],
  ].map(([value, label]) => `<button data-action="filter" data-value="${value}" aria-pressed="${value === activeSpace}">
    ${value !== 'all' ? `<span class="filter-dot ${value}" aria-hidden="true"></span>` : ''}${label}</button>`).join('');
  return `<div class="task-toolbar">
    <div class="filters" role="group" aria-label="Filter by space">${filterButtons}</div>
    <div class="toolbar-right">
      <button class="energy-pill" data-action="energy-toggle" aria-pressed="${energy === 'light'}" title="Boost short, low-effort tasks when energy is low">
        ${icon('feather')} Light
      </button>
      ${sortMenu(sort)}
    </div>
  </div>`;
}

function emptyState(view, activeSpace = 'all') {
  const titles = {
    today: activeSpace === 'all' ? 'Today is clear' : `No ${spaces[activeSpace].label.toLowerCase()} tasks for today`,
    inbox: 'Inbox zero',
    upcoming: 'Nothing scheduled ahead',
    completed: 'No completed tasks yet',
    work: 'No open work tasks',
    personal: 'No open personal tasks',
  };
  const descriptions = {
    today: 'Type or speak a task above, or pull something from Next 7 days.',
    inbox: 'Use quick capture whenever something crosses your mind.',
    upcoming: 'Give a task a future date to plan it here.',
    completed: 'Finished tasks land here so you can see your momentum.',
  };
  return `<div class="empty-state">
    <span class="empty-icon">${icon(pages[view].icon)}</span>
    <h3>${titles[view]}</h3>
    <p>${descriptions[view] ?? 'Capture a task above to add it here.'}</p>
  </div>`;
}

function listFooter(hasExamples) {
  return hasExamples ? '<div class="list-footer"><button class="text-button examples-link" data-action="remove-examples">Clear example tasks</button></div>' : '';
}

function todayPulse(doneCount, openTodayTasks) {
  const total = doneCount + openTodayTasks.length;
  if (!total) return '';
  const percent = Math.round((doneCount / total) * 100);
  const minutesLeft = openTodayTasks.reduce((sum, task) => sum + (task.minutes || 0), 0);
  const timeLeft = formatDuration(minutesLeft);
  const leftCopy = openTodayTasks.length
    ? `${openTodayTasks.length} left${timeLeft ? ` · ~${timeLeft}` : ''}`
    : 'All caught up';
  return `<div class="today-pulse" aria-label="Today’s progress">
    <div class="pulse-stats">
      <span class="pulse-done"><strong>${doneCount} of ${total}</strong> done</span>
      <span class="pulse-left">${escape(leftCopy)}</span>
    </div>
    <div class="pulse-track" aria-hidden="true"><div class="pulse-fill" style="width: ${percent}%"></div></div>
  </div>`;
}

function heroCard(task, { today, energy, count, session, firstTask }) {
  if (firstTask) {
    return `<section class="hero hero-welcome" aria-label="Getting started">
      <div class="hero-recommendation">
        <div class="smart-label">${icon('sparkle')} Calm focus</div>
        <h2>One next step at a time</h2>
        <p class="hero-welcome-copy">Type a task above or press <kbd>N</kbd> to speak. Dayline surfaces your single best next action so you never stall on a wall of tasks.</p>
        <div class="hero-actions">
          <button class="button secondary" data-action="show-examples">${icon('sparkle')} Load example tasks</button>
        </div>
      </div>
      <div class="hero-art" aria-hidden="true"><img src="./assets/focus-tiles.webp" alt="" width="168" height="158" fetchpriority="high" /></div>
    </section>`;
  }
  if (!task) return '';
  const sameSession = session?.taskId === task.id;
  const step = task.steps.find((item) => !item.done);
  const reasons = recommendationReasons(task, today, energy);
  return `<section class="hero" aria-label="Suggested next task">
    <div class="hero-recommendation">
      <div class="smart-label">${icon(sameSession ? 'timer' : 'sparkle')} ${sameSession ? 'In focus' : 'Next up'}</div>
      <h2 id="focus-suggestion"><button class="hero-title-button" data-action="edit" data-id="${escape(task.id)}">${escape(task.title)}</button></h2>
      <div class="hero-meta">
        <span>${icon(spaces[task.space].icon)} ${spaces[task.space].label}</span>
        ${task.dueTime ? `<span>${icon('clock')} ${escape(dueTimeText(task.dueTime))}</span>` : ''}
        ${task.minutes ? `<span>${icon('timer')} ${task.minutes} min</span>` : ''}
        ${reasons.map((reason) => `<span class="hero-reason">${reason}</span>`).join('')}
      </div>
      ${step ? `<p class="hero-step"><strong>First step</strong> <span>${escape(step.title)}</span></p>` : ''}
    </div>
    <div class="hero-actions">
      <button class="button primary focus-cta" data-action="focus" data-id="${escape(task.id)}">${icon('play')} ${sameSession ? 'Open focus' : 'Start focus'}</button>
      <button class="button secondary hero-done" data-action="complete-suggested" data-id="${escape(task.id)}">${icon('check')} Done</button>
      ${count > 1 ? `<button class="button quiet another-button" data-action="another">${icon('arrows-clockwise')} Skip</button>` : ''}
    </div>
    <div class="hero-art" aria-hidden="true"><img src="./assets/focus-tiles.webp" alt="" width="168" height="158" fetchpriority="high" /></div>
  </section>`;
}

function scheduleDay(tasks, offset, { today, energy, sort, activeSpace }) {
  const date = daysFrom(today, offset);
  const label = offset < 2 ? dateText(date, today) : scheduleDateFormat.format(new Date(`${date}T12:00:00`));
  return `<div class="schedule-day">
    <h3><time datetime="${date}">${escape(label)}</time></h3>
    ${taskList(orderTasks(tasks, { today, energy, sort }), { today, view: 'schedule', activeSpace, label: `Tasks for ${label}` })}
  </div>`;
}

export function todayPage(state, { today, activeSpace, sort, suggestionId, expanded, upcomingExpanded }) {
  if (state.tasks.length === 0) {
    return `<div class="workspace-column">
      ${captureBar('today')}
      ${heroCard(null, { firstTask: true })}
    </div>`;
  }

  const schedule = Array.from({ length: scheduleLookahead + 1 }, () => []);
  for (const task of state.tasks) {
    const date = nextDate(task);
    if (!task.completedAt && date) {
      const offset = Math.max(0, dateDistance(today, date));
      if (offset <= scheduleLookahead) schedule[offset].push(task);
    }
  }
  const allDoneToday = state.tasks.filter((task) => task.completedAt && localDate(new Date(task.completedAt)) === today);
  const matches = (task) => activeSpace === 'all' || task.space === activeSpace;
  const todayTasks = orderTasks(schedule[0].filter(matches), { today, energy: state.energy, sort });
  const done = allDoneToday.filter(matches).sort((a, b) => b.completedAt - a.completedAt);
  const upcomingDays = schedule.slice(1).map((tasks) => tasks.filter(matches));
  const upcomingCount = upcomingDays.reduce((sum, list) => sum + list.length, 0);

  const suggestionQueue = orderTasks(schedule[0].filter(matches), { today, energy: state.energy });
  const suggestion = suggestionQueue.find((task) => task.id === suggestionId) ?? suggestionQueue[0];
  const hasExamples = state.tasks.some((task) => task.sample);
  const showUpcomingOpen = upcomingExpanded || (!todayTasks.length && upcomingCount > 0);

  const upcomingHtml = upcomingCount ? `<details class="upcoming-drawer"${showUpcomingOpen ? ' open' : ''}>
    <summary>${icon('caret-right')} Next 7 days <span class="count-pill">${upcomingCount}</span></summary>
    <div class="task-panel">
      ${upcomingDays.map((tasks, index) => tasks.length
        ? scheduleDay(tasks, index + 1, { today, energy: state.energy, sort, activeSpace }) : '').join('')}
    </div>
  </details>` : '';

  return `<div class="workspace-column">
    ${todayPulse(allDoneToday.length, schedule[0])}
    ${captureBar('today')}
    ${heroCard(suggestion, { today, energy: state.energy, count: suggestionQueue.length, session: state.session })}
    <section class="task-section" aria-labelledby="task-heading">
      <div class="section-header">
        <div class="section-title"><h2 id="task-heading">Today’s list</h2><span class="count-pill">${todayTasks.length}</span></div>
      </div>
      ${todayToolbar(activeSpace, sort, state.energy)}
      <div class="task-panel">
        ${todayTasks.length
          ? taskList(todayTasks, { today, view: 'today', activeSpace, suggestedId: suggestion?.id, label: 'Today’s tasks' })
          : emptyState('today', activeSpace)}
        ${listFooter(hasExamples)}
      </div>
      ${upcomingHtml}
      ${done.length ? `<details class="completed-today"${expanded ? ' open' : ''}>
        <summary>${icon('caret-right')} Completed today <span class="count-pill">${done.length}</span></summary>
        <div class="task-panel">${taskList(done, { today, view: 'today', activeSpace })}</div>
      </details>` : ''}
    </section>
  </div>`;
}

export function calendarPage(state, { today, selectedDate, calendarMonth, gcal }) {
  const [year, month] = calendarMonth.split('-').map(Number);
  const firstOfMonth = new Date(year, month - 1, 1, 12);
  const monthLabel = calendarMonthFormat.format(firstOfMonth);
  const startOffset = (firstOfMonth.getDay() + 6) % 7; // Monday = 0
  const gridStart = daysFrom(`${calendarMonth}-01`, -startOffset);
  const daysInMonth = new Date(year, month, 0, 12).getDate();
  const totalCells = startOffset + daysInMonth > 35 ? 42 : 35;

  const openByDate = new Map();
  const addToDay = (date, task) => {
    if (!date) return;
    let list = openByDate.get(date);
    if (!list) {
      list = [];
      openByDate.set(date, list);
    }
    if (!list.some((item) => item.id === task.id)) list.push(task);
  };

  for (const task of state.tasks) {
    if (task.completedAt) continue;
    if (task.due) addToDay(task.due, task);
    if (task.plan && task.plan !== task.due) addToDay(task.plan, task);
  }

  const cells = [];
  for (let i = 0; i < totalCells; i += 1) {
    const date = daysFrom(gridStart, i);
    const dayNum = Number(date.slice(8, 10));
    const outside = !date.startsWith(calendarMonth);
    const isTodayCell = date === today;
    const isSelected = date === selectedDate;
    const dayTasks = orderTasks(openByDate.get(date) ?? [], { today, energy: state.energy });
    const overdueCount = dayTasks.filter((t) => t.due && t.due < today).length;
    const pills = dayTasks.slice(0, 2).map((task) => {
      const overdue = task.due && task.due < today;
      const prefix = task.dueTime && isClockTime(task.dueTime) ? `${dueTimeText(task.dueTime, { compact: true })} ` : '';
      return `<span class="cal-pill ${overdue ? 'is-overdue' : task.space}">${escape(prefix + task.title)}</span>`;
    }).join('');
    const more = dayTasks.length > 2 ? `<span class="cal-more">+${dayTasks.length - 2}</span>` : '';
    const dots = dayTasks.slice(0, 4).map((task) => {
      const overdue = task.due && task.due < today;
      return `<span class="cal-dot ${overdue ? 'is-overdue' : task.space}" aria-hidden="true"></span>`;
    }).join('');

    cells.push(`<button type="button" class="cal-day${outside ? ' is-outside' : ''}${isTodayCell ? ' is-today' : ''}${isSelected ? ' is-selected' : ''}${overdueCount ? ' has-overdue' : ''}"
      data-action="cal-select" data-date="${date}" aria-pressed="${isSelected}"
      aria-label="${escape(calendarDayFormat.format(new Date(`${date}T12:00:00`)))}, ${dayTasks.length} ${dayTasks.length === 1 ? 'task' : 'tasks'}">
      <span class="cal-day-num">${dayNum}</span>
      ${dayTasks.length ? `<span class="cal-pills" aria-hidden="true">${pills}${more}</span><span class="cal-dots" aria-hidden="true">${dots}</span>` : ''}
    </button>`);
  }

  const selectedOpen = orderTasks(openByDate.get(selectedDate) ?? [], { today, energy: state.energy });
  const selectedDone = state.tasks.filter((task) => {
    if (!task.completedAt) return false;
    const date = task.due || task.plan || localDate(new Date(task.completedAt));
    return date === selectedDate;
  }).sort((a, b) => b.completedAt - a.completedAt);

  const selectedHeading = calendarDayFormat.format(new Date(`${selectedDate}T12:00:00`));
  const selectedMinutes = selectedOpen.reduce((sum, task) => sum + (task.minutes || 0), 0);
  const selectedDuration = formatDuration(selectedMinutes);
  const atCurrent = calendarMonth === today.slice(0, 7) && selectedDate === today;

  const pendingDot = gcal.dirty && !gcal.syncing ? '<span class="sync-dot" aria-hidden="true"></span>' : '';
  const syncBtn = gcal.connected
    ? `<button class="button secondary cal-gcal-btn${gcal.error ? ' is-warning' : ' is-connected'}" data-action="gcal-sync"${gcal.syncing ? ' disabled' : ''}>
        ${icon('arrows-clockwise')} ${gcal.syncing ? 'Syncing…' : gcal.error ? 'Retry sync' : 'Sync Google Calendar'}${pendingDot}
      </button>
      <button class="icon-button" data-action="gcal-open" aria-label="Google Calendar settings" title="Google Calendar settings">${icon('gear')}</button>`
    : gcal.configured && (gcal.dirty || gcal.error)
      ? `<button class="button secondary cal-gcal-btn is-warning" data-action="gcal-open">
          ${icon('upload-simple')} Reconnect Calendar<span class="sync-dot" aria-hidden="true"></span>
        </button>`
      : `<button class="button secondary cal-gcal-btn" data-action="gcal-open">
          ${icon('upload-simple')} Google Calendar
        </button>`;

  const syncNote = gcal.error
    ? `<p class="cal-sync-note is-error" role="alert"><span>Google Calendar: ${escape(gcal.error)}</span> <button type="button" class="text-button cal-retry-link" data-action="${gcal.connected ? 'gcal-sync' : 'gcal-open'}">${gcal.connected ? 'Retry' : 'Open settings'}</button></p>`
    : gcal.lastSummary
      ? `<p class="cal-sync-note">${icon('check-circle')} <span>Google Calendar: ${escape(gcal.lastSummary)}${gcal.lastSyncedAt ? ` · ${new Date(gcal.lastSyncedAt).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}` : ''}${gcal.dirty ? ' · Unsynced edits pending' : ''} (Dayline tasks only)</span></p>`
      : '';

  return `<div class="workspace-column">
    <section class="cal-card" aria-label="Monthly calendar">
      <div class="cal-toolbar">
        <div class="cal-nav">
          <button type="button" class="icon-button cal-prev" data-action="cal-prev" aria-label="Previous month" title="Previous month">${icon('caret-right')}</button>
          <h2 class="cal-month-title">${escape(monthLabel)}</h2>
          <button type="button" class="icon-button" data-action="cal-next" aria-label="Next month" title="Next month">${icon('caret-right')}</button>
          ${atCurrent ? '' : '<button type="button" class="text-button cal-today-btn" data-action="cal-today">Today</button>'}
        </div>
        <div class="cal-actions">
          ${syncBtn}
          <button type="button" class="icon-button" data-action="gcal-export-ics" aria-label="Export .ics calendar file" title="Export .ics file">${icon('download-simple')}</button>
        </div>
      </div>
      ${syncNote}
      <div class="cal-weekdays" aria-hidden="true">${calendarWeekdays.map((day) => `<span>${day}</span>`).join('')}</div>
      <div class="cal-grid" role="grid" aria-label="${escape(monthLabel)}">${cells.join('')}</div>
    </section>

    <section class="cal-agenda" aria-labelledby="cal-day-heading">
      <div class="section-header">
        <div class="section-title">
          <h2 id="cal-day-heading">${escape(selectedHeading)}</h2>
          ${selectedDate === today ? '<span class="cal-today-pill">Today</span>' : ''}
          <span class="count-pill">${selectedOpen.length}</span>
        </div>
        ${selectedDuration ? `<span class="meta-item">${icon('clock')} ~${escape(selectedDuration)}</span>` : ''}
      </div>
      ${captureBar('calendar', selectedDate, today)}
      <div class="task-panel">
        ${selectedOpen.length
          ? taskList(selectedOpen, { today, view: 'schedule', label: `Tasks for ${selectedHeading}` })
          : `<div class="empty-state">
              <span class="empty-icon">${icon('calendar-blank')}</span>
              <h3>Clear day</h3>
              <p>Nothing scheduled for ${escape(selectedHeading)}. Add a task above or pick another day.</p>
            </div>`}
      </div>
      ${selectedDone.length ? `<details class="completed-today">
        <summary>${icon('caret-right')} Completed on this day <span class="count-pill">${selectedDone.length}</span></summary>
        <div class="task-panel">${taskList(selectedDone, { today, view: 'schedule' })}</div>
      </details>` : ''}
    </section>
  </div>`;
}

export function gcalDialogContent(config, runtime, origin) {
  const serverMode = Boolean(runtime.serverMode);
  const connected = runtime.connected;
  const syncing = runtime.syncing;
  const canConnect = serverMode ? Boolean(config.clientId && runtime.hasSecret) : Boolean(config.clientId);
  const statusLabel = syncing
    ? 'Syncing Dayline tasks…'
    : connected
      ? (serverMode
        ? (config.autoSync ? 'Connected · Auto-sync active' : 'Connected (server)')
        : (runtime.dirty ? 'Connected · Changes pending' : 'Connected to Google Calendar'))
      : canConnect
        ? (runtime.dirty ? 'Reconnect needed · Unsynced changes' : 'Ready to connect')
        : serverMode ? 'Add Client ID & Secret' : 'Not configured yet';
  const lastSync = config.lastSyncedAt
    ? `Last sync: ${escape(config.lastSummary || 'Synced')} (${new Date(config.lastSyncedAt).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })})`
    : serverMode ? 'No sync run on your server yet.' : 'No sync run on this device yet.';

  const safetyCopy = serverMode
    ? '<strong>Permanent background sync (Dayline-only):</strong> Your Linux server stores an encrypted refresh token so Google Calendar stays connected across Mac and Pixel without hourly reconnects. Dayline only modifies or removes events tagged <code>daylineManaged=true</code>.'
    : '<strong>Dayline-only &amp; multi-device safe:</strong> Dayline privately tags every event it creates (<code>daylineManaged=true</code> + device ID) and uses idempotent IDs with automatic retries. Non-Dayline meetings and events from other Dayline devices are never removed.';

  const secretField = serverMode ? `<label class="field">Google OAuth Client Secret
      <input name="clientSecret" type="password" autocomplete="off" spellcheck="false" placeholder="${runtime.hasSecret ? 'Saved on server (paste to replace)' : 'GOCSPX-…'}" />
      <span class="field-help">${runtime.hasSecret ? 'Encrypted on your Linux server. Leave blank to keep existing secret.' : 'Found next to your Client ID in Google Cloud Console. Required for permanent refresh tokens.'}</span>
    </label>` : '';

  const guideSteps = serverMode ? `<ol>
      <li>In <a href="https://console.cloud.google.com/apis/library/calendar-json.googleapis.com" target="_blank" rel="noopener noreferrer">Google Cloud Console</a>, enable the <strong>Google Calendar API</strong>.</li>
      <li>Open your Web <strong>OAuth 2.0 Client</strong> and verify this origin is under <strong>Authorized JavaScript origins</strong> (no Redirect URI change needed):
        <div class="origin-box">
          <code>${escape(origin)}</code>
          <button type="button" class="micro-chip" data-action="gcal-copy-origin" data-origin="${escape(origin)}">Copy</button>
        </div>
      </li>
      <li>Paste both <strong>Client ID</strong> and <strong>Client Secret</strong> above, click <strong>Save settings</strong>, then <strong>Connect &amp; Sync</strong> once. <em>Tip:</em> Publishing your OAuth consent screen (or using Internal mode) prevents Google’s 7-day Testing-mode token expiry.</li>
    </ol>` : `<ol>
      <li>In <a href="https://console.cloud.google.com/apis/library/calendar-json.googleapis.com" target="_blank" rel="noopener noreferrer">Google Cloud Console</a>, enable the <strong>Google Calendar API</strong>.</li>
      <li>Create an <strong>OAuth 2.0 Client ID</strong> (Web application) and add this origin under <strong>Authorized JavaScript origins</strong>:
        <div class="origin-box">
          <code>${escape(origin)}</code>
          <button type="button" class="micro-chip" data-action="gcal-copy-origin" data-origin="${escape(origin)}">Copy</button>
        </div>
      </li>
      <li>Paste the Client ID above, click <strong>Save settings</strong>, then <strong>Connect &amp; Sync</strong>. Events are created as all-day <em>Free</em> items so they never block meetings.</li>
    </ol>`;

  return `${dialogHeading('gcal-heading', 'Google Calendar sync')}
    <div class="gcal-safety">
      ${icon('check-circle')}
      <p>${safetyCopy}</p>
    </div>

    <div class="gcal-status-card">
      <div class="gcal-status-row">
        <span class="gcal-badge${connected ? ' is-connected' : ''}${runtime.dirty && !syncing ? ' is-pending' : ''}">${escape(statusLabel)}</span>
        <div class="gcal-status-actions">
          ${connected
            ? `<button type="button" class="button primary" data-action="gcal-sync"${syncing ? ' disabled' : ''}>${icon('arrows-clockwise')} ${syncing ? 'Syncing…' : 'Push & Sync now'}</button>
               <button type="button" class="button quiet" data-action="gcal-disconnect"${syncing ? ' disabled' : ''}>Disconnect</button>`
            : `<button type="button" class="button primary" data-action="gcal-connect"${syncing || !canConnect ? ' disabled' : ''}>${icon('upload-simple')} ${syncing ? 'Connecting…' : 'Connect & Sync'}</button>`}
        </div>
      </div>
      <p class="gcal-last-sync">${lastSync}</p>
      ${runtime.error ? `<p class="task-edit-error" role="alert">${escape(runtime.error)}</p>` : ''}
    </div>

    <form id="gcal-settings-form" class="gcal-form">
      <label class="field">Google OAuth Client ID
        <input name="clientId" type="text" autocomplete="off" spellcheck="false" placeholder="123456789-abc.apps.googleusercontent.com" value="${escape(config.clientId)}" />
      </label>
      ${secretField}
      <label class="field">Target calendar ID
        <input name="calendarId" type="text" autocomplete="off" spellcheck="false" placeholder="primary" value="${escape(config.calendarId)}" />
        <span class="field-help">Use <code>primary</code> for your main calendar, or paste a dedicated calendar’s ID.</span>
      </label>
      <label class="gcal-check">
        <input type="checkbox" name="autoSync"${config.autoSync ? ' checked' : ''} />
        <span>${serverMode ? 'Auto-sync changes in the background (all devices)' : 'Auto-sync changes while connected'}</span>
      </label>
      <label class="gcal-check">
        <input type="checkbox" name="keepCompleted"${config.keepCompleted ? ' checked' : ''} />
        <span>Keep completed tasks on calendar (marked ✓)</span>
      </label>

      <details class="gcal-guide"${canConnect ? '' : ' open'}>
        <summary>${icon('caret-right')} One-time Google OAuth setup</summary>
        ${guideSteps}
      </details>

      <div class="dialog-actions dialog-actions-split">
        <button type="button" class="button secondary" data-action="gcal-export-ics">${icon('download-simple')} Export .ics</button>
        <button type="submit" class="button primary">Save settings</button>
      </div>
    </form>`;
}

export function collectionPage(state, { view, today, sort }) {
  let tasks = [];
  if (view === 'completed') {
    tasks = state.tasks.filter((task) => task.completedAt).sort((a, b) => b.completedAt - a.completedAt);
  } else if (view === 'upcoming') {
    tasks = state.tasks
      .filter((task) => !task.completedAt && nextDate(task) > today)
      .sort((a, b) => nextDate(a).localeCompare(nextDate(b)));
  } else {
    tasks = orderTasks(state.tasks.filter((task) => !task.completedAt && task.space === view), {
      today, energy: state.energy, sort,
    });
  }
  return `<div class="workspace-column">
    ${view === 'completed' ? '' : captureBar(view)}
    <section class="collection-tasks" aria-labelledby="task-heading">
      <div class="collection-header">
        <div class="section-title"><h2 id="task-heading">${view === 'completed' ? 'Finished' : 'Tasks'}</h2><span class="count-pill">${tasks.length}</span></div>
        ${view === 'completed' || view === 'upcoming' ? '' : sortMenu(sort)}
      </div>
      <div class="task-panel">
        ${tasks.length ? taskList(tasks, { today, view }) : emptyState(view)}
        ${view === 'completed' ? '' : listFooter(state.tasks.some((task) => task.sample))}
      </div>
    </section>
  </div>`;
}

export function dialogHeading(id, title, subtitle = '') {
  return `<div class="dialog-heading">
    <div><h2 id="${id}">${title}</h2>${subtitle ? `<p>${subtitle}</p>` : ''}</div>
    <button class="icon-button" data-action="close" aria-label="Close dialog">${icon('x')}</button>
  </div>`;
}

export function taskFormValues(task) {
  const { title, space, priority, plan, due, dueTime, minutes, notes, steps } = task;
  const lines = (value) => value.replace(/\r\n?/g, '\n');
  return {
    title: lines(title), space, priority, plan, due, dueTime: dueTime || '', minutes: String(minutes ?? ''),
    notes: lines(notes), stepTitles: lines(steps.map((step) => step.title).join('\n')),
  };
}

export function taskDialogContent(task, values) {
  const pills = (name, label, options) => `<div class="field">
    <span>${label}</span>
    <input type="hidden" name="${name}" value="${escape(values[name])}" />
    <div class="segmented-control" role="group" aria-label="${label}" data-field-group="${name}">
      ${options.map(([value, text]) => `<button type="button" class="segmented-btn" data-action="set-field-choice" data-field="${name}" data-value="${value}" aria-pressed="${values[name] === value}">${text}</button>`).join('')}
    </div>
  </div>`;
  const dateField = (name, label) => `<div class="field">
    <div class="field-label-row">
      <label for="task-edit-${name}">${label}</label>
      <span class="quick-chips">
        <button type="button" class="micro-chip" data-action="set-field-date" data-field="${name}" data-offset="0">Today</button>
        <button type="button" class="micro-chip" data-action="set-field-date" data-field="${name}" data-offset="1">Tmrw</button>
        <button type="button" class="micro-chip" data-action="set-field-date" data-field="${name}" data-offset="">Clear</button>
      </span>
    </div>
    <input id="task-edit-${name}" name="${name}" type="date" min="0001-01-01" max="9999-12-31" value="${escape(values[name])}" />
  </div>`;
  return `${dialogHeading('editor-heading', escape(task.title))}
    ${voiceCaptureTask()}
    <p id="task-unavailable" class="task-edit-status" hidden>This task is no longer available.</p>
    <form id="task-edit-form" class="task-edit-form">
    <p id="task-completed" class="task-edit-status"${task.completedAt ? '' : ' hidden'}>${icon('check-circle')} Completed</p>
    <label class="field">Task name
      <input id="task-edit-title" name="title" type="text" maxlength="140" value="${escape(values.title)}" required />
    </label>
    <div class="task-edit-fields">
      ${pills('space', 'Space', Object.entries(spaces).map(([value, space]) => [value, space.label]))}
      ${pills('priority', 'Priority', [['low', 'Low'], ['normal', 'Normal'], ['high', 'High']])}
    </div>
    <div class="task-edit-estimate-row">
      <div class="field">
        <label for="task-edit-minutes">Estimate (min)</label>
        <input id="task-edit-minutes" name="minutes" type="number" min="1" max="480" step="1" inputmode="numeric" placeholder="—" value="${values.minutes}" />
      </div>
      <div class="estimate-presets" role="group" aria-label="Quick duration">
        ${[5, 15, 30, 60].map((m) => `<button type="button" class="micro-chip" data-action="set-field-minutes" data-minutes="${m}">${m}m</button>`).join('')}
      </div>
    </div>
    <div class="task-edit-fields">
      ${dateField('plan', 'Planned')}
      ${dateField('due', 'Due')}
    </div>
    <div class="field">
      <div class="field-label-row">
        <label for="task-edit-clock">Time of day</label>
        <span class="field-help">Exact time creates a timed Google Calendar block</span>
      </div>
      <input type="hidden" name="dueTime" value="${escape(values.dueTime)}" />
      <div class="task-edit-time-row">
        <div class="segmented-control" role="group" aria-label="Time window" data-field-group="dueTime">
          ${[['', 'Any'], ['morning', 'Morning'], ['afternoon', 'Afternoon'], ['evening', 'Evening'], ['eod', 'EOD']].map(([value, text]) =>
            `<button type="button" class="segmented-btn" data-action="set-field-choice" data-field="dueTime" data-value="${value}" aria-pressed="${values.dueTime === value}">${text}</button>`).join('')}
        </div>
        <input id="task-edit-clock" type="time" value="${isClockTime(values.dueTime) ? escape(values.dueTime) : ''}" aria-label="Exact clock time" />
      </div>
    </div>
    <label class="field">Notes
      <textarea name="notes" rows="2" maxlength="1800" placeholder="Links, context, or key points…">${escape(values.notes)}</textarea>
    </label>
    <details class="task-edit-steps"${task.steps.length ? ' open' : ''}>
      <summary>${icon('caret-right')} Steps <span id="task-steps-progress"></span></summary>
      <label class="field">One small step per line
        <textarea name="stepTitles" rows="4" placeholder="Break it into tiny starting actions…">${escape(values.stepTitles)}</textarea>
      </label>
    </details>
    <p id="task-edit-error" class="task-edit-error" role="alert"></p>
    <div class="dialog-actions dialog-actions-split">
      <button type="button" class="button quiet danger-text" data-action="delete-open-task">${icon('trash')} Delete</button>
      <div class="dialog-actions-group">
        ${task.completedAt ? '' : `<button type="button" class="button secondary" data-action="focus-open-task">${icon('play')} Focus</button>`}
        <button type="button" class="button secondary" data-action="discard-task-edits" hidden>Discard</button>
        <button type="submit" class="button primary" disabled>Save</button>
      </div>
    </div>
  </form>`;
}

export function voiceResults(entries, choice, today) {
  const meta = (task) => [
    spaces[task.space].label,
    task.due ? `Due ${dateText(task.due, today)}${task.dueTime ? ` · ${dueTimeText(task.dueTime)}` : ''}` : task.plan && dateText(task.plan, today),
    task.priority === 'high' && 'High',
    task.completedAt && 'Completed',
  ].filter(Boolean).map(escape).join(' · ');
  return `${entries.length ? `<ul class="voice-receipt" aria-label="Latest changes">${entries.map(({ task, created }) =>
    `<li><button class="voice-result" data-action="edit" data-id="${escape(task.id)}" aria-label="Open ${escape(task.title)}">
      <span class="voice-result-symbol">${icon('check-circle')}</span>
      <span><strong>${escape(task.title)}</strong><small>${created ? 'Added' : 'Updated'} · ${meta(task)}</small></span>
      ${icon('caret-right')}
    </button></li>`).join('')}</ul>` : ''}
    ${choice.length ? `<div class="voice-choice"><p>Which task should I update?</p>
      <ul class="voice-receipt">${choice.map((task) => `<li><button class="voice-result" data-action="voice-choose" data-id="${escape(task.id)}">
        <span><strong>${escape(task.title)}</strong><small>${meta(task)}</small></span>${icon('caret-right')}
      </button></li>`).join('')}</ul></div>` : ''}`;
}

export function searchResults(tasks, query) {
  const terms = query.toLowerCase().trim().split(/\s+/).filter(Boolean);
  const results = tasks.filter((task) => {
    const haystack = `${task.title} ${task.notes} ${spaces[task.space].label}`.toLowerCase();
    return terms.every((term) => haystack.includes(term));
  }).sort((a, b) => Number(Boolean(a.completedAt)) - Number(Boolean(b.completedAt)) || b.updatedAt - a.updatedAt);
  if (!results.length) {
    return `<p class="search-empty" role="status">${terms.length ? 'No matching tasks.' : 'Your tasks will appear here.'}</p>`;
  }
  return `<p class="search-list-label" role="status">${terms.length
    ? `${results.length} ${results.length === 1 ? 'result' : 'results'}${results.length > 20 ? ' · showing 20' : ''}`
    : 'Recent tasks'}</p>
    <ul class="search-results">${results.slice(0, terms.length ? 20 : 6).map((task) => `<li>
      <button class="search-result" data-action="edit" data-id="${escape(task.id)}">
        ${icon(task.completedAt ? 'check-circle' : spaces[task.space].icon)}
        <span>${escape(task.title)}</span>${spaceBadge(task.space)}
      </button>
    </li>`).join('')}</ul>`;
}

export function focusContent(task, session, timeText, percentRemaining = 100) {
  const note = task.notes ? `<p class="focus-note">${escape(task.notes)}</p>` : '';
  const presets = [...new Set([5, 10, 15, 25])];
  const currentMinutes = Math.round(session.duration / 60_000);
  const stepsList = task.steps.length
    ? `<ul>${task.steps.map((step) => `<li><label><input type="checkbox" data-action="step" data-id="${escape(step.id)}"${step.done ? ' checked' : ''} /><span>${escape(step.title)}</span></label></li>`).join('')}</ul>`
    : '<p class="focus-hint">Stuck? Write the smallest 2-minute physical step below.</p>';
  return `${dialogHeading('focus-heading', 'Focus mode')}
    <div class="focus-task">${spaceBadge(task.space)}<h3>${escape(task.title)}</h3>${note}</div>
    <div class="timer-area">
      <div id="focus-timer" role="timer" aria-label="Time remaining">${timeText}</div>
      <div class="focus-progress" role="progressbar" aria-label="Session progress" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${Math.round(percentRemaining)}">
        <div id="focus-progress-fill" class="focus-progress-fill" style="width: ${percentRemaining}%"></div>
      </div>
      <div class="timer-buttons">
        <button class="button secondary" data-action="timer-toggle"></button>
        <button class="button secondary timer-extend" data-action="timer-extend" title="Add 5 minutes">+5m</button>
        <button class="icon-button" data-action="timer-reset" aria-label="Reset timer" title="Reset timer">${icon('arrow-counter-clockwise')}</button>
      </div>
      <div class="timer-presets" role="group" aria-label="Session length">
        ${presets.map((minutes) => `<button type="button" class="preset-pill" data-action="timer-preset" data-minutes="${minutes}" aria-pressed="${minutes === currentMinutes}">${minutes}m</button>`).join('')}
      </div>
    </div>
    <div class="focus-steps">
      <h3>Small steps</h3>
      ${stepsList}
      <form id="focus-add-step" class="focus-add-step">
        <input name="step" type="text" maxlength="140" autocomplete="off" placeholder="Add a tiny next step…" aria-label="Add a small step" />
        <button type="submit" class="icon-button" aria-label="Add step">${icon('plus')}</button>
      </form>
    </div>
    <div class="dialog-actions dialog-actions-split">
      <button class="button quiet" data-action="focus-defer" data-id="${escape(task.id)}">${icon('calendar-blank')} Tomorrow</button>
      <div class="dialog-actions-group">
        <button class="button secondary" data-action="close">Back</button>
        <button class="button primary" data-action="focus-complete" data-id="${escape(task.id)}">${icon('check')} Mark done</button>
      </div>
    </div>`;
}

function providerSelect(id, label, providers, selected) {
  return `<div class="field"><label for="${id}">${label}</label>
    <select id="${id}" aria-describedby="${id}-help">
      ${Object.entries(providers).map(([value, provider]) => `<option value="${value}"${value === selected ? ' selected' : ''}>${provider.label}</option>`).join('')}
    </select>
    <p id="${id}-help">${providers[selected].description}</p>
  </div>`;
}

function providerKeyForm(provider, label, url) {
  return `<form class="field provider-key-form" data-capture-key="${provider}">
    <div class="provider-key-heading">
      <label for="${provider}-api-key">${label} API key</label>
      <a href="${url}" target="_blank" rel="noopener noreferrer">Get ${label} key</a>
    </div>
    <input id="${provider}-api-key" name="key" type="password" minlength="16" maxlength="512" autocomplete="off" autocapitalize="none" spellcheck="false" required />
    <div class="settings-buttons">
      <button type="submit" class="button secondary">Save key</button>
      <button type="button" class="button quiet" data-action="remove-capture-key" hidden>Remove key</button>
    </div>
    <p data-key-status role="status"></p>
  </form>`;
}

export function settingsContent(state, shortcut, syncMessage) {
  const examples = state.tasks.some((task) => task.sample);
  return `${dialogHeading('settings-heading', 'Settings')}
    <div class="settings-section capture-settings">
      <h3>Task capture</h3>
      <div class="capture-choices">
        ${providerSelect('voice-provider', 'Transcriber', voiceProviders, state.voiceProvider)}
        ${providerSelect('intake-provider', 'Task interpretation', intakeProviders, state.intakeProvider)}
        <div class="field"><label for="recording-limit">Maximum recording time</label>
          <select id="recording-limit">${recordingMinuteOptions.map((minutes) =>
            `<option value="${minutes}"${minutes === state.recordingMinutes ? ' selected' : ''}>${minutes} ${minutes === 1 ? 'minute' : 'minutes'}</option>`).join('')}</select>
        </div>
      </div>
      <details class="provider-keys">
        <summary>${icon('caret-right')} API keys</summary>
        <p id="capture-key-availability" role="status">Checking key storage…</p>
        <div id="capture-key-forms" hidden>
          ${providerKeyForm('openai', 'OpenAI', 'https://platform.openai.com/api-keys')}
          ${providerKeyForm('gemini', 'Gemini', 'https://aistudio.google.com/api-keys')}
          ${providerKeyForm('opus', 'Anthropic (Claude)', 'https://console.anthropic.com/settings/keys')}
        </div>
      </details>
    </div>
    <div class="settings-section">
      <h3>Focus timer</h3>
      <div class="field"><label for="default-length">Default session length</label>
        <select id="default-length">${[5, 10, 15, 25].map((minutes) => `<option value="${minutes}"${minutes === state.focusMinutes ? ' selected' : ''}>${minutes} minutes</option>`).join('')}</select>
      </div>
    </div>
    <div class="settings-section">
      <h3>Quick capture &amp; shortcuts</h3>
      <p>Type or say <code>Send board deck Friday #work 15m</code> or <code>Move recap to Tuesday</code>.</p>
      <dl class="shortcuts">
        <div><dt>Quick type capture</dt><dd><kbd>/</kbd></dd></div>
        <div><dt>Start voice capture</dt><dd><kbd>N</kbd></dd></div>
        <div><dt>Search tasks</dt><dd><kbd>${shortcut}</kbd></dd></div>
        <div><dt>Close dialog</dt><dd><kbd>Esc</kbd></dd></div>
      </dl>
    </div>
    <div class="settings-section">
      <h3>Calendar &amp; data</h3>
      <p id="sync-status" role="status">${escape(syncMessage)}</p>
      <div class="settings-buttons">
        <button class="button secondary" data-action="gcal-open">${icon('calendar-blank')} Google Calendar sync</button>
        <button class="button secondary" data-action="export">${icon('download-simple')} Export tasks</button>
        <button class="button secondary" data-action="import">${icon('upload-simple')} Import tasks</button>
        ${examples ? `<button class="button secondary" data-action="remove-examples">${icon('broom')} Clear examples</button>` : ''}
      </div>
    </div>`;
}

export function moreContent(view, standalone = false) {
  return `${dialogHeading('more-heading', 'Workspace')}
    <nav class="more-links" aria-label="Other views">${['upcoming', 'work', 'personal', 'completed'].map((page) =>
      `<a class="sidebar-link" href="#${page}" data-action="mobile-route"${page === view ? ' aria-current="page"' : ''}>${icon(pages[page].icon)} ${pages[page].label}</a>`).join('')}</nav>
    <div class="more-links">
      ${standalone ? '' : `<button class="sidebar-link" data-action="install">${icon('download-simple')} Install app</button>`}
      <button class="sidebar-link" data-action="settings">${icon('gear')} Settings</button>
    </div>`;
}

export function installContent(standalone) {
  return `${dialogHeading('install-heading', standalone ? 'Dayline is installed' : 'Install Dayline')}
    <div class="install-copy">
      ${standalone ? '<p>Open Dayline anytime from your device’s home screen or app drawer.</p>' : `
        <p>Install Dayline directly from your browser—works offline with no app store or APK needed.</p>
        <dl>
          <div><dt>Android (Chrome)</dt><dd>Tap Chrome’s <strong>⋮</strong> menu and choose <strong>Add to home screen → Install</strong>.</dd></div>
          <div><dt>Mac</dt><dd>In Safari, choose <strong>File → Add to Dock</strong>. In Chrome, use the install icon in the address bar.</dd></div>
          <div><dt>Windows</dt><dd>In Chrome or Edge, use the install icon in the address bar or browser menu.</dd></div>
        </dl>`}
    </div>
    <div class="dialog-actions"><button class="button primary" data-action="close">Done</button></div>`;
}
