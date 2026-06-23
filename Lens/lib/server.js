#!/usr/bin/env node
// lib/server.js — Lens annotation server
// Serves HTML artifacts in an iframe with the annotation SDK injected.
// Provides REST endpoints for session management and annotation polling.

'use strict';

const http = require('http');
const fs = require('fs');
const path = require('path');
const { EventEmitter } = require('events');

const PORT = parseInt(process.env.LENS_PORT || '7700', 10);
const HOST = process.env.LAVISH_AXI_HOST || '127.0.0.1';
const STATE_DIR = process.env.LENS_STATE_DIR || path.join(process.env.HOME || '/tmp', '.lens-auroraops');
const IDLE_TIMEOUT_MS = parseInt(process.env.LENS_IDLE_TIMEOUT_MS || String(30 * 60 * 1000), 10);

// ── Session & annotation store ───────────────────────────────────────────────
const sessions = new Map();   // file_path → Session
const emitter = new EventEmitter();

function sessionKey(filePath) {
  return path.resolve(filePath);
}

function getOrCreateSession(filePath) {
  const key = sessionKey(filePath);
  if (!sessions.has(key)) {
    sessions.set(key, {
      id: `session-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
      filePath: key,
      annotations: [],
      pendingAnnotations: [],
      resolvedAnnotations: [],
      createdAt: new Date().toISOString(),
      lastActivity: Date.now(),
    });
  }
  const s = sessions.get(key);
  s.lastActivity = Date.now();
  return s;
}

// ── SDK injected into artifacts ──────────────────────────────────────────────
function buildSdk(fileKey) {
  return `
<script id="lens-sdk">
(function() {
  const LENS_BASE = 'http://${HOST}:${PORT}';
  const FILE_KEY = ${JSON.stringify(fileKey)};
  let pendingAnnotations = [];

  // Expose public API
  window.lavish = window.lavish || {};
  window.lavish.queuePrompt = function(text, meta) {
    const ann = {
      type: 'comment',
      comment: text,
      meta: meta || {},
      ts: new Date().toISOString(),
      resolved: false,
      id: 'ann-' + Date.now()
    };
    pendingAnnotations.push(ann);
    _notifyServer(ann);
  };

  // Text selection annotation
  document.addEventListener('mouseup', function() {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.toString().trim()) return;
    const text = sel.toString().trim();
    const range = sel.getRangeAt(0);
    const rect = range.getBoundingClientRect();
    _showAnnotationCard(text, rect, range);
  });

  function _showAnnotationCard(selectedText, rect, range) {
    _removeExistingCard();
    const card = document.createElement('div');
    card.id = 'lens-annotation-card';
    card.style.cssText = [
      'position:fixed',
      'background:#1e1e2e',
      'color:#cdd6f4',
      'border:1px solid #45475a',
      'border-radius:8px',
      'padding:12px',
      'z-index:999999',
      'width:300px',
      'box-shadow:0 4px 20px rgba(0,0,0,0.4)',
      'font-family:system-ui,sans-serif',
      'font-size:13px',
    ].join(';');

    const top = Math.min(rect.bottom + 8, window.innerHeight - 160);
    card.style.top = top + 'px';
    card.style.left = Math.min(rect.left, window.innerWidth - 320) + 'px';

    card.innerHTML = [
      '<div style="font-size:11px;color:#a6adc8;margin-bottom:6px">Annotation: &ldquo;' + 
        selectedText.slice(0, 60) + (selectedText.length > 60 ? '…' : '') + '&rdquo;</div>',
      '<textarea id="lens-ann-text" placeholder="Your feedback..." style="width:100%;height:64px;background:#313244;color:#cdd6f4;border:1px solid #45475a;border-radius:4px;padding:6px;resize:none;font-family:inherit;font-size:12px"></textarea>',
      '<div style="margin-top:8px;display:flex;gap:8px">',
      '<button id="lens-ann-submit" style="background:#89b4fa;color:#1e1e2e;border:none;padding:5px 14px;border-radius:4px;cursor:pointer;font-size:12px">Send (Enter)</button>',
      '<button id="lens-ann-cancel" style="background:#313244;color:#cdd6f4;border:none;padding:5px 10px;border-radius:4px;cursor:pointer;font-size:12px">Cancel</button>',
      '</div>',
    ].join('');

    document.body.appendChild(card);
    card.querySelector('#lens-ann-text').focus();

    const submit = function() {
      const comment = card.querySelector('#lens-ann-text').value.trim();
      if (!comment) { _removeExistingCard(); return; }
      const sel = window.getSelection();
      const selector = _selectorFor(range.commonAncestorContainer);
      const ann = {
        type: 'text_selection',
        selected_text: selectedText,
        comment: comment,
        selector: selector,
        bbox: { top: rect.top, left: rect.left, width: rect.width, height: rect.height },
        ts: new Date().toISOString(),
        resolved: false,
        id: 'ann-' + Date.now()
      };
      pendingAnnotations.push(ann);
      _notifyServer(ann);
      _removeExistingCard();
    };

    card.querySelector('#lens-ann-submit').addEventListener('click', submit);
    card.querySelector('#lens-ann-cancel').addEventListener('click', _removeExistingCard);
    card.querySelector('#lens-ann-text').addEventListener('keydown', function(e) {
      if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); submit(); }
      if (e.key === 'Escape') { _removeExistingCard(); }
    });
  }

  function _removeExistingCard() {
    const existing = document.getElementById('lens-annotation-card');
    if (existing) existing.remove();
  }

  function _selectorFor(node) {
    if (!node) return 'unknown';
    if (node.nodeType === 3) node = node.parentElement;
    if (!node || !node.tagName) return 'unknown';
    const tag = node.tagName.toLowerCase();
    if (node.id) return '#' + node.id;
    if (node.className) return tag + '.' + node.className.trim().split(' ')[0];
    return tag;
  }

  function _notifyServer(ann) {
    fetch(LENS_BASE + '/annotations/' + encodeURIComponent(FILE_KEY), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(ann)
    }).catch(function() {});
  }
})();
</script>`;
}

// ── Chrome wrapper ────────────────────────────────────────────────────────────
function buildChrome(session, fileUrl) {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Lens — ${path.basename(session.filePath)}</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { background: #181825; color: #cdd6f4; font-family: system-ui, sans-serif; height: 100vh; display: flex; flex-direction: column; }
  #lens-toolbar { background: #1e1e2e; border-bottom: 1px solid #313244; padding: 8px 16px; display: flex; align-items: center; gap: 12px; font-size: 13px; flex-shrink: 0; }
  #lens-toolbar .filename { color: #89b4fa; font-weight: 600; }
  #lens-toolbar .badge { background: #313244; padding: 2px 8px; border-radius: 12px; font-size: 11px; }
  #lens-toolbar .badge.alert { background: #f38ba8; color: #1e1e2e; }
  #lens-composer { background: #1e1e2e; border-top: 1px solid #313244; padding: 8px 16px; display: flex; gap: 8px; flex-shrink: 0; }
  #lens-composer textarea { flex: 1; background: #313244; color: #cdd6f4; border: 1px solid #45475a; border-radius: 6px; padding: 8px; font-family: inherit; font-size: 13px; resize: none; height: 48px; }
  #lens-composer button { background: #89b4fa; color: #1e1e2e; border: none; padding: 8px 16px; border-radius: 6px; cursor: pointer; font-size: 13px; font-weight: 600; white-space: nowrap; }
  #lens-iframe { flex: 1; border: none; width: 100%; }
  #lens-status { font-size: 11px; color: #a6adc8; margin-left: auto; }
</style>
</head>
<body>
<div id="lens-toolbar">
  <span>🔍 Lens</span>
  <span class="filename">${path.basename(session.filePath)}</span>
  <span class="badge" id="ann-count">0 annotations</span>
  <span id="lens-status">Waiting for agent…</span>
</div>
<iframe id="lens-iframe" src="/artifact${encodeURIComponent(session.filePath)}" sandbox="allow-scripts allow-same-origin allow-forms"></iframe>
<div id="lens-composer">
  <textarea id="composer-text" placeholder="Send a message or annotation to the agent… (Enter to send, Shift+Enter for newline)"></textarea>
  <button id="composer-send">Send</button>
</div>
<script>
const FILE_KEY = ${JSON.stringify(session.filePath)};
const BASE = '';
let annCount = 0;

function updateBadge(n) {
  annCount = n;
  document.getElementById('ann-count').textContent = n + ' annotation' + (n === 1 ? '' : 's');
  document.getElementById('ann-count').className = 'badge' + (n > 0 ? ' alert' : '');
}

document.getElementById('composer-send').addEventListener('click', sendComment);
document.getElementById('composer-text').addEventListener('keydown', function(e) {
  if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); sendComment(); }
});

function sendComment() {
  const text = document.getElementById('composer-text').value.trim();
  if (!text) return;
  fetch('/annotations/' + encodeURIComponent(FILE_KEY), {
    method: 'POST',
    headers: {'Content-Type':'application/json'},
    body: JSON.stringify({ type: 'comment', comment: text, ts: new Date().toISOString(), resolved: false, id: 'ann-' + Date.now() })
  }).then(() => {
    document.getElementById('composer-text').value = '';
    loadAnnotationCount();
  });
}

function loadAnnotationCount() {
  fetch('/annotations/' + encodeURIComponent(FILE_KEY)).then(r => r.json()).then(data => {
    updateBadge((data.annotations || []).length);
  }).catch(() => {});
}

// Poll for agent reply status
setInterval(loadAnnotationCount, 5000);
loadAnnotationCount();
</script>
</body>
</html>`;
}

// ── Route annotation payloads to agent-readable prompt ───────────────────────
function annotationToPromptFragment(ann) {
  if (ann.type === 'text_selection') {
    return `FEEDBACK [text-selection]:
  Selected text: "${ann.selected_text || ''}"
  Comment: ${ann.comment || '(none)'}
  CSS selector: ${ann.selector || 'unknown'}
`;
  }
  if (ann.type === 'element_highlight') {
    return `FEEDBACK [element]:
  Element: ${ann.selector || 'unknown'}
  Bounding box: ${JSON.stringify(ann.bbox || {})}
  Comment: ${ann.comment || '(none)'}
`;
  }
  return `FEEDBACK [comment]:
  ${ann.comment || ''}
`;
}

function buildAgentPrompt(session, artifactPath) {
  const pending = (session.annotations || []).filter(a => !a.resolved);
  if (!pending.length) return '';
  const fragments = pending.map(annotationToPromptFragment).join('\n');
  return `You are revising the artifact: ${artifactPath}\n\nThe following feedback was provided by a human reviewer:\n\n${fragments}\nAddress each piece of feedback. Acknowledge each point before making changes.`;
}

// ── HTTP server ───────────────────────────────────────────────────────────────
const server = http.createServer((req, res) => {
  const url = new URL(req.url, `http://${HOST}:${PORT}`);
  const pathname = url.pathname;

  // CORS for local development
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Lens-Token-Budget');

  if (req.method === 'OPTIONS') { res.writeHead(204); res.end(); return; }

  // ── GET / — list sessions ──
  if (pathname === '/' && req.method === 'GET') {
    const list = Array.from(sessions.values()).map(s => ({
      id: s.id,
      filePath: s.filePath,
      pendingAnnotations: s.annotations.filter(a => !a.resolved).length,
      totalAnnotations: s.annotations.length,
      createdAt: s.createdAt,
    }));
    respond(res, 200, list);
    return;
  }

  // ── POST /open/<file> — open/create session ──
  if (pathname.startsWith('/open/') && req.method === 'POST') {
    const filePath = decodeURIComponent(pathname.slice(6));
    if (!fs.existsSync(filePath)) {
      respond(res, 404, { error: `File not found: ${filePath}` });
      return;
    }
    const session = getOrCreateSession(filePath);
    respond(res, 200, { session_id: session.id, file: filePath });
    emitter.emit('session:opened', session);
    return;
  }

  // ── GET /artifact/<file> — serve artifact with SDK injected ──
  if (pathname.startsWith('/artifact/') && req.method === 'GET') {
    const filePath = decodeURIComponent(pathname.slice(10));
    if (!fs.existsSync(filePath)) {
      respond(res, 404, { error: 'File not found' });
      return;
    }
    let html = fs.readFileSync(filePath, 'utf8');
    // Inject SDK before </body>
    const sdk = buildSdk(filePath);
    html = html.includes('</body>') ? html.replace('</body>', sdk + '\n</body>') : html + sdk;
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(html);
    return;
  }

  // ── GET /view/<file> — serve chrome wrapper ──
  if (pathname.startsWith('/view/') && req.method === 'GET') {
    const filePath = decodeURIComponent(pathname.slice(6));
    const session = getOrCreateSession(filePath);
    const chrome = buildChrome(session, `/artifact${encodeURIComponent(filePath)}`);
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(chrome);
    return;
  }

  // ── POST /annotations/<file> — add annotation ──
  if (pathname.startsWith('/annotations/') && req.method === 'POST') {
    const filePath = decodeURIComponent(pathname.slice(13));
    readBody(req, (body) => {
      try {
        const ann = JSON.parse(body);
        const session = getOrCreateSession(filePath);
        session.annotations.push(ann);
        session.pendingAnnotations = session.annotations.filter(a => !a.resolved);
        session.lastActivity = Date.now();
        emitter.emit('annotation:added', { session, annotation: ann });
        respond(res, 201, { ok: true, id: ann.id });
      } catch (e) {
        respond(res, 400, { error: 'Invalid JSON' });
      }
    });
    return;
  }

  // ── GET /annotations/<file> — poll annotations ──
  if (pathname.startsWith('/annotations/') && req.method === 'GET') {
    const filePath = decodeURIComponent(pathname.slice(13));
    const tokenBudget = parseInt(req.headers['x-lens-token-budget'] || url.searchParams.get('token_budget') || '0', 10);
    const session = getOrCreateSession(filePath);
    const pending = session.annotations.filter(a => !a.resolved);
    const prompt = buildAgentPrompt(session, filePath);
    respond(res, 200, {
      session_id: session.id,
      pending: pending.length,
      resolved: session.annotations.length - pending.length,
      token_budget: tokenBudget,
      annotations: pending,
      agent_prompt: prompt,
    });
    return;
  }

  // ── POST /annotations/<file>/<ann_id>/resolve ──
  const resolveMatch = pathname.match(/^\/annotations\/(.+)\/([^/]+)\/resolve$/);
  if (resolveMatch && req.method === 'POST') {
    const filePath = decodeURIComponent(resolveMatch[1]);
    const annId = resolveMatch[2];
    const session = sessions.get(sessionKey(filePath));
    if (!session) { respond(res, 404, { error: 'Session not found' }); return; }
    const ann = session.annotations.find(a => a.id === annId);
    if (!ann) { respond(res, 404, { error: 'Annotation not found' }); return; }
    readBody(req, (body) => {
      try {
        const data = JSON.parse(body);
        ann.resolved = true;
        ann.resolved_at = new Date().toISOString();
        ann.addressed_in = data.addressed_in || '';
        ann.resolution_summary = data.summary || '';
        respond(res, 200, { ok: true });
      } catch (e) {
        respond(res, 400, { error: 'Invalid JSON' });
      }
    });
    return;
  }

  // ── DELETE /sessions/<file> — end session ──
  if (pathname.startsWith('/sessions/') && req.method === 'DELETE') {
    const filePath = decodeURIComponent(pathname.slice(10));
    sessions.delete(sessionKey(filePath));
    respond(res, 200, { ok: true });
    return;
  }

  // ── GET /dashboard — cost+event dashboard ──
  if (pathname === '/dashboard' && req.method === 'GET') {
    const dashHtml = buildDashboard();
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(dashHtml);
    return;
  }

  respond(res, 404, { error: 'Not found' });
});

function respond(res, status, data) {
  const json = JSON.stringify(data, null, 2);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(json);
}

function readBody(req, cb) {
  let body = '';
  req.on('data', chunk => { body += chunk; });
  req.on('end', () => cb(body));
}

// ── Cost dashboard HTML ───────────────────────────────────────────────────────
function buildDashboard() {
  const eventsPath = path.join(process.env.HOME || '/tmp', '.auroraops', 'events.jsonl');
  let events = [];
  try {
    events = fs.readFileSync(eventsPath, 'utf8').trim().split('\n')
      .filter(Boolean).map(l => JSON.parse(l));
  } catch (e) {}

  // Extract crewmate costs
  const dispatched = events.filter(e => e.type === 'mission.crewmate.dispatched');
  const completed = events.filter(e => e.type === 'orbit.loop.end');
  const stageTimings = events.filter(e => e.type === 'checkpoint.stage.end');

  const rows = dispatched.map(d => {
    const p = d.payload || {};
    const match = completed.find(c => (c.payload || {}).branch?.includes(p.crewmate_id));
    const used = match ? (match.payload || {}).total_tokens || 0 : 0;
    const budget = p.token_budget || 0;
    const pct = budget > 0 ? Math.round(used * 100 / budget) : 0;
    const color = used > budget ? '#f38ba8' : pct > 80 ? '#fab387' : '#a6e3a1';
    return `<tr>
      <td>${p.crewmate_id || '?'}</td>
      <td>${p.type || '?'}</td>
      <td>${p.model || '?'}</td>
      <td>${(budget).toLocaleString()}</td>
      <td style="color:${color}">${(used).toLocaleString()}</td>
      <td><meter value="${used}" max="${Math.max(budget,used)}" style="width:100px"></meter> ${pct}%</td>
    </tr>`;
  }).join('');

  const stageRows = stageTimings.map(e => {
    const p = e.payload || {};
    const icon = p.result === 'pass' ? '✓' : '✗';
    const color = p.result === 'pass' ? '#a6e3a1' : '#f38ba8';
    return `<tr><td>${p.stage}</td><td style="color:${color}">${icon} ${p.result}</td><td>${p.duration_ms}ms</td></tr>`;
  }).join('');

  return `<!DOCTYPE html>
<html><head><meta charset="UTF-8"><title>AuroraOps Dashboard</title>
<style>
body{font-family:system-ui;background:#181825;color:#cdd6f4;padding:24px;margin:0}
h1{color:#89b4fa;margin-bottom:24px}
h2{color:#cba6f7;margin:20px 0 12px}
table{width:100%;border-collapse:collapse;margin-bottom:24px}
th{background:#1e1e2e;padding:8px 12px;text-align:left;color:#a6adc8;font-size:12px;text-transform:uppercase}
td{padding:8px 12px;border-bottom:1px solid #313244;font-size:13px}
</style>
</head><body>
<h1>🔍 AuroraOps Session Dashboard</h1>
<p style="color:#a6adc8;font-size:12px">Generated: ${new Date().toISOString()}</p>

<h2>Token Usage by Crewmate</h2>
<table>
  <thead><tr><th>Crewmate</th><th>Type</th><th>Model</th><th>Budgeted</th><th>Used</th><th>Utilization</th></tr></thead>
  <tbody>${rows || '<tr><td colspan="6" style="color:#a6adc8">No crewmate data yet</td></tr>'}</tbody>
</table>

<h2>Checkpoint Pipeline Timings</h2>
<table>
  <thead><tr><th>Stage</th><th>Result</th><th>Duration</th></tr></thead>
  <tbody>${stageRows || '<tr><td colspan="3" style="color:#a6adc8">No pipeline runs yet</td></tr>'}</tbody>
</table>

<h2>Active Lens Sessions</h2>
<table>
  <thead><tr><th>File</th><th>Pending Annotations</th><th>Created</th></tr></thead>
  <tbody>${Array.from(sessions.values()).map(s => `
  <tr>
    <td><a href="/view/${encodeURIComponent(s.filePath)}" style="color:#89b4fa">${path.basename(s.filePath)}</a></td>
    <td>${s.annotations.filter(a => !a.resolved).length}</td>
    <td>${s.createdAt}</td>
  </tr>`).join('') || '<tr><td colspan="3" style="color:#a6adc8">No open sessions</td></tr>'}
  </tbody>
</table>
</body></html>`;
}

// ── Idle shutdown ─────────────────────────────────────────────────────────────
if (IDLE_TIMEOUT_MS > 0) {
  setInterval(() => {
    const now = Date.now();
    let anyActive = false;
    for (const s of sessions.values()) {
      if (now - s.lastActivity < IDLE_TIMEOUT_MS) { anyActive = true; break; }
    }
    if (!anyActive && sessions.size === 0) {
      console.error('lens: idle timeout — shutting down');
      process.exit(0);
    }
  }, 60000);
}

server.listen(PORT, HOST, () => {
  console.error(`lens: server running at http://${HOST}:${PORT}`);
  console.error(`lens: dashboard at http://${HOST}:${PORT}/dashboard`);
});

module.exports = { server, sessions, getOrCreateSession, buildAgentPrompt };
