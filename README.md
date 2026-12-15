# Dayline

![Dayline — Speak it. See it. Get it done. A voice waveform leads to a stack of green checkmark tiles.](docs/dayline-banner.jpg)

**Dayline** is an installable, offline-first executive focus and task workspace built with zero frontend frameworks—combining natural-language quick capture, voice dictation, ADHD-friendly Focus mode, a monthly Calendar view, Dayline-only Google Calendar sync, and a built-in **Model Context Protocol (MCP)** server for **Muse** and AI agents.

---

## Product Tour

### Today: Pulse, Live Quick Capture & Next Up

Press **`/`** to type a task with live parsed preview chips—or press **`N`** (**Speak**) to dictate one or multiple tasks hands-free. The single-column Today layout surfaces your completion progress, total estimated focus time remaining, and one clear **Next Up** recommendation with its first unchecked step.

![Dayline Today view showing the Today pulse strip, unified quick capture bar with live parsed Work/Due/High/30m preview chips, Next Up hero card with first step, and single-column Today list.](docs/ui-today.png)

### ADHD-Friendly Focus Mode

Launch **Focus mode** from **Next Up** or any task row to lock onto one deliverable with a visual countdown progress bar, 1-tap **5m / 10m / 15m / 25m** presets, **+5m** extend, inline **Add a tiny next step…** breakdown, and 1-tap **Tomorrow** deferral.

![Dayline Focus mode modal showing a 15:00 countdown timer, progress bar, 5m/10m/15m/25m presets, checked and unchecked small steps, and Tomorrow/Mark done actions.](docs/ui-focus.png)

### Monthly Calendar & Dayline-Only Google Calendar Sync

Switch to **Calendar** (`#calendar`) for a Monday–Sunday monthly grid with space-colored pills, compact clock-time prefixes (`10a`, `3p`), day-scoped quick capture, 1-click **Google Calendar** sync, and `.ics` export.

![Dayline Calendar view showing December 2026 Monday-Sunday grid with timed and space-colored task pills, Google Calendar sync button, and selected day agenda.](docs/ui-calendar.png)

### Installable Mobile PWA (No App Store or APK Required)

Install Dayline directly from Chrome or Safari onto Android, macOS, or Windows for an offline-capable app with bottom navigation (`Today · Inbox · Speak · Calendar · More`) and instant background sync.

<p align="center">
  <img src="docs/ui-mobile.png" width="320" alt="Dayline mobile PWA layout showing Today pulse strip, In Focus hero card, Today's list, and bottom navigation bar with Today, Inbox, Speak, Calendar, and More." />
</p>

---

## Core Capabilities

### 1. Natural-Language Capture (Type or Speak)
Everything parses instantly on-device with live preview chips before you hit Enter:
- **Relative windows:** `"within the next 7 days"`, `"in 2 weeks"`, `"within a month"`
- **Period-end deadlines:** `"by the end of this week"`, `"by EOW"`, `"by the end of next week"`, `"by end of this month"`, `"by EOM"`, `"End of January 2027"`, `"end of Q1 2027"`, `"by EOY"`
- **Time-of-day & exact clock times:** `"by tomorrow morning"`, `"by tomorrow evening"`, `"by the end of the day"`, `"by EOD"`, `"first thing Monday"`, `"tomorrow at 3pm"`, `"Call Alex by 14:30"`
- **Shorthand metadata:** `#work`, `#personal`, `#inbox`, `!high` / `p1` / `p3`, `15m`
- **Voice updates & multi-task capture:** Dictate multiple tasks at once or tap any task's mic to say *"Move it to tomorrow at 3pm and make it high priority"*—every action includes **Undo**.

### 2. Executive Focus & Energy-Aware Triage
- **Smart Next Up ranking:** Automatically scores overdue items, today's timed tasks, priority, and quick wins.
- **Light energy mode:** Toggle **Light** in the Today toolbar to surface quick ≤15-minute wins when energy is low.
- **Low-friction triage:** 1-tap **Today** button in Inbox, **Move to tomorrow** deferral in any task menu, and collapsible **Next 7 days** and **Completed today** drawers to eliminate visual clutter.

### 3. Google Calendar Sync (Strict Dayline-Only Isolation)
Open **Calendar → Google Calendar** (or **Settings → Calendar & data**):
- **Never touches non-Dayline meetings:** Every event Dayline creates carries private extended properties (`daylineManaged = "true"` and `daylineTaskId`). Sync queries, updates, and deletes strictly Dayline-owned events.
- **Timed blocks vs. all-day Free events:**
  - Tasks with an exact clock time (e.g., `15:00`) sync as **timed focus blocks** using the task's duration estimate (default 30 min) in your local timezone.
  - Date-only tasks and named windows (`Morning`, `Afternoon`, `Evening`, `EOD`) sync as all-day **Free** (`transparent`) events so they never block meeting invitations.
- **Permanent server-backed sync + static fallback:** When backed by the Dayline API server, your OAuth refresh token is stored AES-GCM encrypted in SQLite so edits auto-sync across Mac, Android, and MCP agents in the background without hourly reconnects. Browser-only OAuth and RFC 5545 `.ics` export are also built in.

### 4. On-Device & Optional Cloud Speech
- **On-device by default:** Uses native browser speech recognition when available, or downloads a cached local Whisper model (`onnx-community/whisper-tiny`, WASM q8) for offline dictation.
- **Optional BYO cloud providers:** Save an OpenAI, Google Gemini, or Anthropic Claude Opus API key in **Settings → Task capture → API keys** (AES-GCM encrypted per user on the server). Falls back seamlessly to on-device parsing when offline.

---

## Architecture

![Dayline System Architecture diagram showing Desktop/Mobile PWAs, Muse & AI Agents over Streamable HTTP and Stdio MCP, HTTPS Edge, Dayline API & MCP Server modules, AES-GCM encrypted SQLite storage, Dayline-only Google Calendar API v3, and optional cloud AI providers.](docs/architecture.svg)

<details>
<summary>View editable Mermaid source diagram</summary>

```mermaid
flowchart LR
    subgraph Clients["Clients & AI Agents"]
        pwa["Mac / Linux / Android PWA<br/>Zero-framework ES modules + SW"]
        muse["Muse & Remote Agents<br/>Streamable HTTP MCP"]
        desktop["Antigravity / Claude / Codex<br/>Stdio MCP Bridge"]
    end

    edge["Private HTTPS Edge<br/>Tailscale Serve / Cloudflare"]

    subgraph Server["Dayline API & MCP Server"]
        sync["Task Sync API<br/>POST /api/task-sync"]
        mcp["MCP Server (dayline_mcp.py)<br/>POST /api/mcp · 12 tools"]
        gcalSync["GCal Sync Coordinator<br/>/api/gcal/* · 1.5s debounce"]
        aiApi["Cloud Dictation & Intake<br/>/api/dictation · /api/intake"]
    end

    subgraph Data["Storage & External APIs"]
        db[("SQLite (WAL) / D1<br/>Tasks + AES-GCM encrypted keys & tokens")]
        gcal["Google Calendar API v3<br/>daylineManaged=true events only"]
        llm["Optional AI Providers<br/>Gemini · OpenAI · Claude Opus"]
    end

    pwa <-->|"HTTPS Sync"| edge
    muse <-->|"JSON-RPC 2.0"| edge
    desktop -.->|"Stdio → HTTP"| edge

    edge <--> sync
    edge <--> mcp
    edge --> gcalSync
    edge --> aiApi

    sync <--> db
    mcp <--> db
    sync -.->|"Auto-sync"| gcalSync
    mcp -.->|"Auto-sync"| gcalSync
    gcalSync <-->|"Refresh token"| gcal
    aiApi --> llm
```

</details>

---

## MCP Server (AI Agents & Muse)

Dayline ships with a standards-compliant **Model Context Protocol (MCP `2025-03-26` / `2025-06-18` / `2024-11-05`)** server so **Muse** and other AI agents can read your Today briefing, capture tasks in natural language, break big deliverables into tiny steps, reschedule overload, and trigger Dayline-only Google Calendar sync. Every mutation increments the SQLite revision and triggers background sync—so Mac, Android, and Google Calendar update automatically.

### Capabilities

| Category | Exposed Surface |
| --- | --- |
| **Planning & Reading** | `get_today_brief` (supports `energy: "light"`), `list_tasks`, `get_task`, `get_calendar_schedule`, `get_google_calendar_status` |
| **Task Execution** | `create_task` (natural language + structured fields), `update_task`, `complete_task`, `defer_task`, `manage_steps`, `delete_task` (exact ID required), `sync_google_calendar` |
| **Live Resources** | `dayline://today`, `dayline://tasks/open`, `dayline://inbox`, `dayline://gcal/status` |
| **Executive Prompts** | `morning-triage`, `inbox-zero`, `break-down-task`, `weekly-review` |

### Connecting Muse & Other Clients

- **Streamable HTTP (Muse & remote MCP clients):**
  ```json
  {
    "mcpServers": {
      "dayline": {
        "url": "https://<your-dayline-host>/dayline/api/mcp"
      }
    }
  }
  ```
  *(Optional bearer auth: set `DAYLINE_MCP_TOKEN` on the server and pass `Authorization: Bearer <token>`.)*

- **Stdio bridge on macOS / desktop (zero dependencies):**
  ```json
  {
    "mcpServers": {
      "dayline": {
        "command": "node",
        "args": ["/path/to/dayline/scripts/dayline-mcp-stdio.mjs"]
      }
    }
  }
  ```
  Resolves the endpoint automatically from `--url`, `DAYLINE_MCP_URL`, or `.env.deploy.local` (`DAYLINE_LIVE_URL` + `api/mcp`).

- **Stdio on Linux host:**
  ```json
  {
    "mcpServers": {
      "dayline": {
        "command": "python3",
        "args": [
          "/path/to/dayline-server/dayline_mcp.py",
          "--stdio",
          "--url",
          "https://<your-dayline-host>/dayline/api/mcp"
        ]
      }
    }
  }
  ```

---

## Run Locally, Test & Deploy

Requires Node.js 22.12+ (and Python 3.11+ with `cryptography` for the self-hosted API/MCP server).

### Native macOS App (`Dayline.app`)
Dayline also includes a pure Swift 6 / SwiftUI / AppKit native macOS app (`macos/`) with zero Electron or WebView overhead:
- **Full desktop workspace** matching Dayline’s Today Pulse, Next Up, Monthly Calendar, Focus Mode, `⌘K` search, and `⌘Z` undo.
- **Menu Bar companion:** Shows remaining Today count or a live Focus timer countdown (`14:32`) directly in the macOS menu bar with a fast popover.
- **Instant voice capture** — Press `⌥ Space` anywhere to speak, then press it again to save. `Esc` cancels. Use “next task” to separate less obvious actions. The confirmation offers one Undo for the entire batch. The time limit defaults to five minutes. Use `⌘N` for typed capture.
- **Cloud voice** — Choose Gemini or ChatGPT in **Settings → Voice & Capture** and save a provider API key on your HTTPS Dayline server. If the key is missing, capture uses Apple Speech. If the provider fails, Dayline tries the same recording on your Mac without sending it to another provider. Local recovery requires Speech Recognition permission and an on-device language model.
- **Next Up** — Suggestions adapt to deadlines, estimates, Light mode, weekday work hours and repeated skips. Enable **Settings → Next Up → Fit tasks before calendar events** to consider busy times in Mac Calendar. macOS requests full calendar access for reading. Dayline uses those times locally and makes no edits through Mac Calendar.
- **Navigate** — Click a row to edit. Click the date to change a plan or explicitly edit its deadline. Hover for the priority menu and extra actions. Press Space on a selected row to start or pause focus. Drag a task to a day in Calendar to move its plan while retaining its deadline.
- **Native Apple On-Device Speech + Optional Server Cloud Dictation:** Instant `SFSpeechRecognizer` dictation with optional Gemini/OpenAI/Opus server transcription.
- **Offline-first 3-way sync:** Syncs bidirectionally with the same Dayline server (`/api/task-sync` and `/api/gcal/*`) as your mobile PWA and Muse MCP server.

```sh
npm run test:macos    # Runs native Swift capture, ranking, sync & ICS tests
npm run build:macos   # Compiles arm64 release, signs, and installs /Applications/Dayline.app
```

### Web PWA & Server

```sh
npm ci
npm test          # Runs frontend parser, provider, MCP bridge & GCal reliability tests
npm run dev       # Local Vite dev server
npm run build     # Builds production PWA, content-hashed sw.js & Whisper worker
npm run mcp       # Starts the local stdio MCP bridge
```

### Deployment
- **Self-hosted HTTPS (Linux + Tailscale Serve):** Set `DAYLINE_DEPLOY_TARGET`, `DAYLINE_LIVE_URL`, `DAYLINE_SERVER_HOST`, and `DAYLINE_SERVER_DIR` in an untracked `.env.deploy.local` file, then run:
  ```sh
  npm run deploy
  ```
  This single command runs JS tests, builds the PWA & service worker, syncs static files and the Python API/MCP server, runs Python integration tests on the Linux host, restarts `dayline-api.service`, and verifies live `sw.js` + `/api/health`.
- **Cloudflare Worker + D1:** `npm run build` outputs `dist/client/` and `dist/server/index.js`. Apply migrations in `drizzle/` and configure secrets from `.env.example`.

## Artwork and Fonts

The focus illustration lives at `public/assets/focus-tiles.webp`. DM Sans and the Phosphor Regular icon subset are bundled locally; licenses are in `public/licenses/`.
