#!/usr/bin/env node
import { openSync, fstatSync, readSync, closeSync } from 'node:fs'
import { request } from 'node:http'
import { basename } from 'node:path'

const clip = (text, n) => Array.from(text).slice(0, n).join('')
const clean = text => text.replace(/[#*\x60]/g, '').trim()

function readInput() {
  return new Promise(resolve => {
    let raw = ''
    const timer = setTimeout(finish, 300)
    function finish() {
      clearTimeout(timer)
      process.stdin.pause()
      process.stdin.removeListener('data', collect)
      try { resolve(JSON.parse(raw) ?? {}) } catch { resolve({}) }
    }
    function collect(chunk) {
      raw += chunk
      if (raw.length > 2_000_000) return finish()
      if (raw.trimEnd().endsWith('}')) {
        try { JSON.parse(raw) } catch { return }
        finish()
      }
    }
    process.stdin.setEncoding('utf8')
    process.stdin.on('data', collect).once('end', finish).once('error', finish)
  })
}

function lastReply(path) {
  if (!path) return ''
  const fd = openSync(path, 'r')
  try {
    const info = fstatSync(fd)
    if (!info.isFile()) return ''
    const length = Math.min(64 * 1024, info.size)
    const buffer = Buffer.alloc(length)
    readSync(fd, buffer, 0, length, info.size - length)
    let sawPlanner = false
    let fallback = ''
    for (const line of buffer.toString('utf8').split('\n').reverse()) {
      if (!line.trim()) continue
      let row
      try { row = JSON.parse(line) } catch { continue }
      if (!row || row.type === 'GENERIC') continue
      const planner = row.type === 'PLANNER_RESPONSE'
      if (planner) sawPlanner = true
      if (row.tool_calls?.length || row.toolCalls?.length) continue
      const role = [row.role, row.source, row.type].join(' ').toLowerCase()
      if (/user|tool|human/.test(role)) continue
      if (!planner && (sawPlanner || fallback || !/assistant|model|agent|gemini/.test(role))) continue
      const content = Array.isArray(row.content)
        ? row.content.map(part => typeof part === 'string' ? part : part?.text).join('\n')
        : row.content
      if (typeof content !== 'string' || !content.trim()) continue
      if (planner) return content.trim()
      fallback = content.trim()
    }
    return sawPlanner ? '' : fallback
  } finally {
    closeSync(fd)
  }
}

function post(path, payload) {
  const body = Buffer.from(JSON.stringify(payload))
  const req = request({
    host: '127.0.0.1', port: Number(process.env.DECISION_INBOX_PORT || 47890),
    path, method: 'POST', agent: false,
    headers: { 'Content-Type': 'application/json', 'Content-Length': body.length }
  }, res => {
    res.once('end', finish)
    res.once('error', finish)
    res.resume()
  })
  const deadline = setTimeout(finish, 150)
  function finish() {
    clearTimeout(deadline)
    req.destroy()
  }
  req.once('error', finish)
  req.end(body)
}

function handle(event, payload) {
  if (!payload.conversationId) return
  const dedupe_key = 'agy:' + payload.conversationId
  if (event === 'PreInvocation') {
    if (payload.invocationNum === undefined || payload.invocationNum === 0) {
      post('/v1/items/resolve', { dedupe_key, resolved_by: 'auto' })
    }
    return
  }

  const cwd = payload.cwd || process.cwd()
  const project = basename(cwd) || 'AGY'
  let title, summary, priority
  if (event === 'PreToolUse') {
    const tool = payload.toolCall
    if (tool?.name && tool.name !== 'ask_question') return
    const question = clean(tool?.args?.questions?.[0]?.question || '') || project + ' · 等你确认/拍板'
    title = clip(question, 64)
    summary = clip(question, 140)
    priority = 0
  } else if (event === 'Stop') {
    const text = lastReply(payload.transcriptPath)
    if (!text) return
    const decision = /[?？]|请问|确认|拍板|是否|请选择|选哪|同意|继续吗|方案/.test(text)
    title = project + (decision ? ' · 等你确认/拍板' : ' · 已完成本轮回复')
    priority = /请问|是否|选哪|拍板|确认/.test(text) ? 0 : 1
    const paragraph = text.split(/\r?\n\s*\r?\n/).at(-1)
    summary = clip(clean(paragraph.split(/\r?\n/).slice(-2).join('\n')), 140)
  } else return

  const cli = [payload.transcriptPath, payload.artifactDirectoryPath].some(p => p?.includes('antigravity-cli'))
  const term_program = process.env.TERM_PROGRAM || ''
  const bundles = {
    ghostty: 'com.mitchellh.ghostty', 'iterm.app': 'com.googlecode.iterm2',
    apple_terminal: 'com.apple.Terminal', warpterminal: 'dev.warp.Warp-Stable',
    vscode: 'com.microsoft.VSCode', orca: 'com.orca.app'
  }
  const jump = cli
    ? { type: 'terminal', bundle_id: bundles[term_program.toLowerCase()], workspace_path: cwd, term_program }
    : { type: 'app', bundle_id: 'com.google.antigravity' }
  const context_meta = cli ? { cwd, term_program, orca_pane_key: process.env.ORCA_PANE_KEY || '' } : { cwd }
  post('/v1/items', {
    dedupe_key, source: cli ? 'agy_cli' : 'agy_desktop', priority, title, summary,
    jump, context_meta, reopen_if_resolved: true
  })
}

const args = process.argv.slice(2)
const index = args.indexOf('--event')
const payload = await readInput().catch(() => ({}))
const event = index >= 0 ? args[index + 1] : payload.hookEventName
process.stdout.on('error', () => {})
process.stdout.write(event === 'Stop' ? '{"decision":""}\n' : '{}\n')
try { handle(event, payload) } catch { /* Hook failures must never interrupt AGY. */ }
