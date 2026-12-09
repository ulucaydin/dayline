# Dayline

![Dayline — Speak it. See it. Get it done. A voice waveform leads to a stack of green checkmark tiles.](docs/dayline-banner.jpg)

Dayline is an installable, offline-capable task planner designed for calm focus and low-friction execution—built to surface one clear next step across work and personal life.

## Core workflow

- **Unified quick capture (type or speak):** Press **/** to type a task with live parsed preview chips, or tap **Speak** (press **N**) to dictate one or several tasks hands-free.
  - Natural dates, times, and shorthand parse instantly on-device:
    - Relative & period-end dates: `"within the next 7 days"`, `"in 2 weeks"`, `"End of January 2027"`, `"by EOM"`, `"end of Q1 2027"`
    - Time-of-day & clock times: `"by tomorrow morning"`, `"by tomorrow evening"`, `"tomorrow at 3pm"`, `"Call Alex at 3pm"`, `"by EOD"`, `"first thing Monday"`
    - Tags & metadata: `#work`, `#personal`, `#inbox`, `!high` / `p1`, `15m`
- **Focused single-column Today:**
  - **Today pulse strip** shows completion progress and total estimated time remaining today.
  - **Next up** highlights one recommended task and its first unchecked step, with **Start focus**, **Done**, and **Skip** actions.
  - **Today’s list** stays focused on overdue and today’s items, with **Next 7 days** and **Completed today** tucked into clean collapsible drawers.
  - Toggle **Light** in the toolbar to boost quick, low-effort tasks when energy is low, or use 1-tap **Today** triage in Inbox and **Move to tomorrow** deferral from any task menu.
- **ADHD-friendly Focus mode:** Visual countdown progress bar, 1-tap **5m / 10m / 15m / 25m** session presets, **+5m** extend, inline **Add a tiny next step…** entry, and 1-tap **Tomorrow** deferral.
- **Monthly Calendar view (`#calendar`):** Monday–Sunday grid with space-colored pills on desktop (prefixed with compact clock times like `3p Board call`) and dot indicators on mobile. Select any day to view its agenda and capture directly onto that date.
- **Voice updates & Undo:** Use a task’s mic to say changes like `"Move it to tomorrow at 3pm"` or `"Make it high priority"`, or edit directly with 1-tap Space, Priority, Time-of-day, and quick date/duration controls. Every action includes **Undo**.

## Voice in action

**Add several tasks at once.** Tap **Speak** and say “Call the dentist tomorrow and send the project recap by Friday for work.” Dayline adds both tasks and shows the captured dates and spaces below the bar.

![Dayline’s Today view showing two tasks added from one voice request, with tomorrow’s dentist call in Inbox and Friday’s project recap in Work.](docs/voice-capture.png)

**Update a task by voice.** Tap a task’s mic and say “Move it to next Tuesday and make it high priority.” The task updates immediately with **Undo** available.

<img src="docs/voice-update.png" width="520" alt="The project recap is now high priority and due December 1. An Undo button appears with the update confirmation." />

## Google Calendar sync (Dayline-only)

Open **Calendar → Google Calendar** (or **Settings → Calendar & data**) to push and sync dated Dayline tasks with Google Calendar:

- **Strict Dayline-only isolation:** Every event Dayline creates is privately tagged (`extendedProperties.private.daylineManaged = "true"` and `daylineTaskId`). Sync queries and updates only Dayline-owned events—your existing meetings and non-Dayline calendar events are never modified or deleted.
- **Timed blocks vs. all-day Free events:**
  - Tasks with an exact clock time (e.g., `tomorrow at 3pm`) sync as **timed blocks** using the task’s duration estimate (default 30 min) in your local timezone.
  - Date-only tasks and named windows (`Morning`, `Afternoon`, `Evening`, `EOD`) sync as all-day **Free** (`transparent`) events so they never block meeting invitations.
- **Two sync modes + `.ics` export:**
  - **Server-backed background sync** (when connected to a Dayline API backend): stores an AES-GCM encrypted OAuth refresh token so changes auto-sync in the background across desktop and mobile without hourly reconnects.
  - **Browser-side OAuth sync** (static PWA mode): uses Google Identity Services directly from the browser.
  - **Export `.ics`:** One-click RFC 5545 calendar export with no OAuth setup required.

## On-device & optional cloud speech

- **On this device:** Uses the browser’s local speech recognition when available, or downloads a cached local Whisper model (`onnx-community/whisper-tiny`, WASM q8) on first use for offline dictation. [On-device speech recognition](https://developer.mozilla.org/en-US/docs/Web/API/SpeechRecognition/processLocally) · [Whisper model](https://huggingface.co/onnx-community/whisper-tiny)
- **Optional cloud capture:** In **Settings → Task capture → API keys**, save an OpenAI, Gemini, or Claude Opus API key (encrypted on the server). Matching OpenAI or Gemini selections transcribe and interpret recordings in a single request; on-device parsing takes over automatically if offline or if a provider times out.

## Install and sync across devices

Dayline is an installable PWA—no app store or APK sideloading required:

- **Android (Chrome):** Open your HTTPS Dayline URL and tap **Install app** (or Chrome’s **⋮** menu → **Add to home screen → Install**).
- **Mac / Windows:** Use Chrome/Edge’s install icon in the address bar, or Safari’s **File → Add to Dock**.

```mermaid
flowchart TD
    subgraph Devices["Your devices"]
        desktop["Mac / Desktop PWA<br/>Local tasks &amp; queued edits"]
        android["Android PWA<br/>Local tasks &amp; queued edits"]
    end

    subgraph Backend["Dayline Backend (Cloudflare Worker + D1 or Self-Hosted API)"]
        api["POST /api/task-sync<br/>/api/dictation · /api/intake · /api/gcal/*"]
        db[("SQLite / Cloudflare D1<br/>Tasks, revisions &amp; encrypted keys")]
        api <--> db
    end

    gcal["Google Calendar API v3<br/>Dayline-tagged events only"]

    desktop <-->|"HTTPS sync"| api
    android <-->|"HTTPS sync"| api
    api <-->|"Refresh token sync"| gcal
```

- **Offline-first:** `localStorage` keeps a full local copy and queues offline mutations; edits sync and 3-way rebase automatically on reconnect. **Settings → Export tasks** creates a portable JSON backup anytime.

## Run locally & test

Use Node.js 22.12 or later.

```sh
npm ci
npm test
npm run dev
```

Build and preview the production PWA (including the content-hashed service worker and bundled Whisper worker):

```sh
npm run build
npm run preview
```

### Deployment
- **Cloudflare Worker + D1:** `npm run build` outputs `dist/client/` and `dist/server/index.js`. Apply migrations in `drizzle/` and configure secrets from `.env.example`.
- **Self-hosted HTTPS (e.g., Linux + Tailscale Serve):** Configure `DAYLINE_DEPLOY_TARGET`, `DAYLINE_LIVE_URL`, and optional `DAYLINE_SERVER_HOST` / `DAYLINE_SERVER_DIR` in an untracked `.env.deploy.local` file, then run `npm run deploy` to test, build, sync, and verify the live service worker.

## Artwork and fonts

The focus illustration lives at `public/assets/focus-tiles.webp`. DM Sans and the Phosphor Regular icon subset are served locally; their licenses are in `public/licenses/`.
