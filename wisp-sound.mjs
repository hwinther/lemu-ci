import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';

const [binary, vm] = process.argv.slice(2);
const bridge = spawn(binary, ['-mcp-bridge'], { stdio: ['pipe', 'pipe', 'inherit'] });
const lines = createInterface({ input: bridge.stdout })[Symbol.asyncIterator]();
let sequence = 0;

function send(message) {
  bridge.stdin.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\n');
}

async function request(method, params) {
  const id = ++sequence;
  send({ id, method, params });
  for (let entry = await lines.next(); !entry.done; entry = await lines.next()) {
    const reply = JSON.parse(entry.value);
    if (reply.id !== id) continue;
    if (reply.error) throw new Error(reply.error.message);
    return reply.result;
  }
  throw new Error('LEMU MCP bridge closed before replying to ' + method);
}

async function tool(name, args) {
  const result = await request('tools/call', { name, arguments: { vm, ...args } });
  const text = result.content.filter(block => block.type === 'text').map(block => block.text).join('\n');
  console.log(text);
  if (result.isError) throw new Error(name + ' failed');
  return text;
}

try {
  await request('initialize', {
    protocolVersion: '2025-11-25',
    capabilities: {},
    clientInfo: { name: 'lemu-ci-wisp', version: '1' },
  });
  send({ method: 'notifications/initialized' });
  await tool('vm-wait', { until: 'up', 'timeout-ms': 15000 });
  const prompt = 'wisp:[^ ]+> ';
  const boot = await tool('serial-expect', { pattern: prompt, 'timeout-ms': 45000 });
  if (!/wisp:\S+> /.test(boot)) throw new Error('Wisp shell did not start');
  await tool('serial-write', { text: 'soundtest 440 1000\n', escapes: false });
  const report = await tool('serial-expect', { pattern: prompt, 'timeout-ms': 15000 });
  const expected = 'WISP-SOUND v=1 dev=/dev/dsp rate=44100 fmt=s16le ch=2 hz=440 ms=1000 frames=44100 ok=1';
  if (!report.includes(expected)) throw new Error('Wisp did not finish the 440 Hz tone');
  await tool('serial-write', { text: 'poweroff\n', escapes: false });
  await tool('vm-wait', { until: 'gone', 'timeout-ms': 15000 });
} finally {
  bridge.stdin.end();
}
