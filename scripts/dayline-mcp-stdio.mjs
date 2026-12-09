#!/usr/bin/env node
/**
 * Zero-dependency stdio-to-Streamable-HTTP bridge for the Dayline MCP server.
 *
 * Lets any stdio MCP client (Antigravity, Muse, Claude Desktop, Cursor, Codex,
 * Gemini CLI) control your live Dayline server over Tailscale HTTPS without
 * hardcoding personal hostnames in git.
 *
 * URL resolution order:
 *   1. --url <https://.../dayline/api/mcp>
 *   2. DAYLINE_MCP_URL environment variable
 *   3. .env.deploy.local (DAYLINE_MCP_URL or DAYLINE_LIVE_URL + 'api/mcp')
 *   4. http://127.0.0.1:8742/dayline/api/mcp
 */

import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, '..');

function parseSimpleEnv(content) {
  const out = {};
  for (const rawLine of content.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#') || !line.includes('=')) continue;
    const eq = line.indexOf('=');
    const key = line.slice(0, eq).trim();
    let val = line.slice(eq + 1).trim();
    if (val.length >= 2 && val[0] === val.at(-1) && (val[0] === '"' || val[0] === "'")) {
      val = val.slice(1, -1);
    }
    if (key) out[key] = val;
  }
  return out;
}

export function resolveMcpUrl({ argv = process.argv.slice(2), env = process.env, envFile = path.join(repoRoot, '.env.deploy.local') } = {}) {
  const urlFlagIdx = argv.indexOf('--url');
  if (urlFlagIdx >= 0 && argv[urlFlagIdx + 1]) {
    return argv[urlFlagIdx + 1].trim();
  }
  if (env.DAYLINE_MCP_URL && env.DAYLINE_MCP_URL.trim()) {
    return env.DAYLINE_MCP_URL.trim();
  }
  if (envFile && fs.existsSync(envFile)) {
    try {
      const local = parseSimpleEnv(fs.readFileSync(envFile, 'utf8'));
      if (local.DAYLINE_MCP_URL) return local.DAYLINE_MCP_URL.trim();
      if (local.DAYLINE_LIVE_URL) {
        return `${local.DAYLINE_LIVE_URL.trim().replace(/\/+$/, '')}/api/mcp`;
      }
    } catch {
      // Fall through to localhost default
    }
  }
  return 'http://127.0.0.1:8742/dayline/api/mcp';
}

async function runBridge() {
  const mcpUrl = resolveMcpUrl();
  const token = (process.env.DAYLINE_MCP_TOKEN || '').trim();
  let sessionId = '';

  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
  let chain = Promise.resolve();

  const forwardLine = async (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;

    let parsed = null;
    try {
      parsed = JSON.parse(trimmed);
    } catch {
      process.stdout.write(`${JSON.stringify({
        jsonrpc: '2.0',
        id: null,
        error: { code: -32700, message: 'Parse error.' },
      })}\n`);
      return;
    }

    const headers = {
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
    };
    if (token) headers.Authorization = `Bearer ${token}`;
    if (sessionId) headers['MCP-Session-Id'] = sessionId;

    try {
      const res = await fetch(mcpUrl, {
        method: 'POST',
        headers,
        body: trimmed,
        signal: AbortSignal.timeout(30_000),
      });
      const sid = res.headers.get('mcp-session-id');
      if (sid) sessionId = sid;
      if (res.status === 202) return;
      const body = (await res.text()).trim();
      if (!res.ok) {
        const reqId = parsed && !Array.isArray(parsed) && Object.hasOwn(parsed, 'id') ? parsed.id : null;
        if (reqId !== null) {
          process.stdout.write(`${JSON.stringify({
            jsonrpc: '2.0',
            id: reqId,
            error: { code: -32000, message: `Dayline MCP HTTP ${res.status}: ${body.slice(0, 300)}` },
          })}\n`);
        }
        return;
      }
      if (body) process.stdout.write(`${body}\n`);
    } catch (err) {
      const reqId = parsed && !Array.isArray(parsed) && Object.hasOwn(parsed, 'id') ? parsed.id : null;
      if (reqId !== null) {
        process.stdout.write(`${JSON.stringify({
          jsonrpc: '2.0',
          id: reqId,
          error: { code: -32000, message: `Could not reach Dayline MCP (${mcpUrl}): ${err?.message || err}` },
        })}\n`);
      }
    }
  };

  rl.on('line', (line) => {
    chain = chain.then(() => forwardLine(line));
  });

  rl.on('close', () => {
    chain.finally(async () => {
      if (sessionId) {
        try {
          const headers = { 'MCP-Session-Id': sessionId };
          if (token) headers.Authorization = `Bearer ${token}`;
          await fetch(mcpUrl, { method: 'DELETE', headers, signal: AbortSignal.timeout(3_000) });
        } catch {
          // Ignore shutdown errors
        }
      }
      process.exit(0);
    });
  });
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  runBridge();
}
