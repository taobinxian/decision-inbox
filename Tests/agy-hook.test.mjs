import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../scripts/', import.meta.url))
const dir = mkdtempSync(join(tmpdir(), 'decision-inbox-'))
const requests = []
const contentTypes = []
let delay = 0
const server = createServer(async (req, res) => {
  let data = ''
  req.setEncoding('utf8')
  for await (const chunk of req) data += chunk
  requests.push({ path: req.url, method: req.method, body: data && JSON.parse(data) })
  contentTypes.push(req.headers['content-type'])
  if (delay) await new Promise(resolve => setTimeout(resolve, delay))
  res.end('{"ok":true,"items":[]}')
})

async function run(script, args, input, port = server.address().port) {
  const start = performance.now()
  const child = spawn(join(root, script), args, {
    env: { ...process.env, DECISION_INBOX_PORT: String(port), TERM_PROGRAM: 'ghostty', ORCA_PANE_KEY: 'pane1' },
    timeout: 2000
  })
  let output = '', first, errors = ''
  child.stdout.on('data', chunk => {
    first ??= performance.now() - start
    output += chunk
  })
  child.stderr.on('data', chunk => { errors += chunk })
  child.stdin.end(input)
  const [code] = await once(child, 'close')
  const elapsed = performance.now() - start
  assert.equal(code, 0, errors)
  assert.equal(errors, '')
  return { output, first, elapsed }
}

const base = { cwd: '/tmp/项目', conversationId: 'session' }
async function hook(event, extra, fromStdin = false) {
  const input = JSON.stringify({ ...base, hookEventName: event, ...extra })
  const result = await run('agy-hook.mjs', fromStdin ? [] : ['--event', event], input)
  assert.equal(result.output, event === 'Stop' ? '{"decision":""}\n' : '{}\n')
  console.log(event, 'stdout', result.first.toFixed(1), 'ms, exit', result.elapsed.toFixed(1), 'ms')
  assert.ok(result.elapsed < 150)
}

try {
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  await hook('PreToolUse', { toolCall: { name: 'ask_question', args: { questions: [{ question: '确认发布吗？' }] } } })
  assert.equal(requests[0].path, '/v1/items')
  const tool = requests[0].body
  assert.equal(tool.source, 'agy_desktop')
  assert.equal(tool.jump.bundle_id ?? tool.jump.bundleId, 'com.google.antigravity')
  assert.equal(tool.priority, 0)
  assert.ok(tool.title.includes('确认发布吗？'))
  assert.equal(tool.reopen_if_resolved, true)
  await hook('PreInvocation', { invocationNum: 0 }, true)
  assert.deepEqual(requests[1], { method: 'POST', path: '/v1/items/resolve',
    body: { dedupe_key: 'agy:session', resolved_by: 'auto' } })
  const transcriptPath = join(dir, 'antigravity-cli.jsonl')
  writeFileSync(transcriptPath, [
    { source: 'user', content: 'a'.repeat(40000) },
    { source: 'model', content: '已分析。\n\n**是否继续？**' },
    { role: 'assistant', content: 'skip', tool_calls: [{}] },
    { type: 'user', content: 'skip' }
  ].map(x => JSON.stringify(x)).join('\n'))
  await hook('Stop', { transcriptPath })
  const stop = requests[2].body
  assert.equal(stop.source, 'agy_cli')
  assert.equal(stop.priority, 0)
  assert.equal(stop.dedupe_key, 'agy:session')
  assert.equal(stop.title, '项目 · 等你确认/拍板')
  assert.equal(stop.summary, '是否继续？')
  assert.equal(stop.context_meta.orca_pane_key, 'pane1')
  assert.equal(stop.context_meta.term_program, 'ghostty')
  assert.equal(stop.context_meta.cwd, base.cwd)
  await hook('PreInvocation', { invocationNum: 1 })
  await hook('PreToolUse', { toolCall: { name: 'run' } })
  assert.equal(requests.length, 3)
  writeFileSync(transcriptPath, '{"type":"assistant","content":"已完成"}')
  await hook('Stop', { transcriptPath })
  assert.equal(requests[3].body.priority, 1)
  assert.equal(requests[3].body.title, '项目 · 已完成本轮回复')
  writeFileSync(transcriptPath, [
    { source: 'MODEL', type: 'PLANNER_RESPONSE', content: '是否确认？' },
    { source: 'MODEL', type: 'GENERIC', content: '工具输出' },
    { source: 'MODEL', type: 'GENERIC', content: 'x'.repeat(40000) },
    { role: 'assistant', content: '通用格式不应覆盖真实回复' },
    { source: 'MODEL', type: 'PLANNER_RESPONSE', toolCalls: [{}], content: '调用工具' },
    { source: 'USER', type: 'PLANNER_RESPONSE', content: '用户输入' }
  ].map(x => JSON.stringify(x)).join('\n'))
  await hook('Stop', { transcriptPath })
  assert.equal(requests.at(-1).body.summary, '是否确认？')
  writeFileSync(transcriptPath, '{"source":"MODEL","type":"GENERIC","content":"工具输出"}')
  await hook('Stop', { transcriptPath })
  assert.equal(requests.length, 5)
  writeFileSync(transcriptPath, '{"role":"assistant","content":"旧回复"}\n{"type":"PLANNER_RESPONSE","content":"","tool_calls":[{}]}')
  await hook('Stop', { transcriptPath })
  assert.equal(requests.length, 5)
  delay = 80
  const delayed = await run('agy-hook.mjs', ['--event','PreInvocation'], JSON.stringify(base))
  assert.equal(delayed.output, '{}\n')
  assert.ok(delayed.first < 150 && delayed.elapsed - delayed.first >= 75)
  delay = 500
  const timeout = await run('agy-hook.mjs', ['--event','PreInvocation'], JSON.stringify(base))
  assert.equal(timeout.output, '{}\n')
  assert.ok(timeout.first < 150 && timeout.elapsed - timeout.first < 300)
  console.log('Delayed response and timeout, ms after stdout:',
    (delayed.elapsed - delayed.first).toFixed(1), (timeout.elapsed - timeout.first).toFixed(1))
  assert.equal(requests.length, 7)
  delay = 0
  assert.equal((await run('agy-hook.mjs', ['--event','Stop'], '{')).output, '{"decision":""}\n')
  assert.equal((await run('agy-hook.mjs', ['--event','PreInvocation'], JSON.stringify(base), 1)).output, '{}\n')

  const cli = (...args) => run('decision-inbox', args, '')
  await cli('health')
  assert.equal(contentTypes.at(-1), undefined)
  await cli('push','--title','发布','--priority','p0','--app','bundle','--reopen','--key','demo')
  assert.equal(requests.at(-1).body.priority, 0)
  assert.equal(contentTypes.at(-1), 'application/json')
  assert.equal(requests.at(-1).body.jump.bundle_id, 'bundle')
  const list = await cli('list','--source','manual','--json')
  assert.equal(contentTypes.at(-1), undefined)
  assert.equal(JSON.parse(list.output).ok, true)
  assert.match(requests.at(-1).path, /source=manual/)
  await cli('resolve','--key','demo')
  assert.equal(requests.at(-1).body.dedupe_key, 'demo')
  await cli('snooze','--id','x')
  assert.equal(requests.at(-1).body.minutes, 15)
  await cli('sync')
  assert.equal(requests.at(-1).path, '/v1/sync/dingtalk')
  console.log('Hook and CLI passed')
} finally {
  server.close()
  rmSync(dir, { recursive: true, force: true })
}
