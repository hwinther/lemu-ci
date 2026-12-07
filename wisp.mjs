import { spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createInterface } from 'node:readline';

const [binary, vm, arch, test, output] = process.argv.slice(2);
// evdev names of the keyboard and mouse: the SS-5's on the ESCC, sun4u's PS/2
// devices on the EBus 8042
const input = {
  sparc32: ['Sun Type 5 keyboard', 'Sun Mouse'],
  sparc64: ['AT Translated Set 2 keyboard', 'ImExPS/2 Generic Explorer Mouse'],
}[arch];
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

const prompt = 'wisp:[^ ]+> ';

function write(text) {
  return tool('serial-write', { text: text + '\n', escapes: false });
}

// The guest's prompt comes back before a DRM driver has copied the whole
// picture to the card (bochs on sun4u works from a shadow buffer), so take
// screendumps until two in a row are the same.
async function screendump(name) {
  const filename = join(output, name);
  let last = null;
  for (let attempt = 0; attempt < 20; attempt++) {
    await qmp('screendump', { filename });
    const data = readFileSync(filename);
    if (last && data.equals(last)) return;
    last = data;
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  throw new Error('The screen kept changing: ' + name);
}

// Waits for the pattern and returns the tool's answer, which shows the output up to the match
async function expect(pattern, timeout = 15000) {
  const response = await tool('serial-expect', { pattern, 'timeout-ms': timeout });
  if (!response.includes('"matched": true')) throw new Error('Serial pattern did not match: ' + pattern);
  return response;
}

async function command(text, timeout) {
  await write(text);
  await expect(prompt, timeout);
}

function qmp(execute, args) {
  return tool('qmp', { execute, arguments: args });
}

async function display() {
  await command('fbtest');
  await screendump('bars.ppm');
  await command('mandel fb', 45000);
  await screendump('mandel.ppm');

  await write('keytest');
  if (arch === 'sparc64') {
    // Linux takes sun4u's PS/2 keyboard only when the firmware gives the
    // 8042 a mouse node too (OpenBIOS patch 0035). Without it there is no
    // keyboard to test: say so and leave the input checks out.
    const answer = await expect('WISP-KEYBOARD dev=[^ ]+ name=' + input[0] +
                                '|keytest: keyboard unavailable');
    if (answer.includes('keytest: keyboard unavailable')) {
      await expect(prompt);
      console.log('LEMU-CI input=unavailable');
      return;
    }
  } else {
    await expect('WISP-KEYBOARD dev=[^ ]+ name=' + input[0]);
  }
  await tool('key', { keys: ['a', 'b', 'ret', 'esc'], 'hold-ms': 30 });
  await expect(prompt);

  await write('mousetest');
  await expect('WISP-MOUSE dev=[^ ]+ name=' + input[1]);
  await qmp('input-send-event', { events: [
    { type: 'rel', data: { axis: 'x', value: 10 } },
    { type: 'rel', data: { axis: 'y', value: 5 } },
  ] });
  await tool('mouse-button', { button: 'left', action: 'down' });
  await tool('mouse-button', { button: 'left', action: 'up' });
  await tool('mouse-button', { button: 'right', action: 'down' });
  await tool('mouse-button', { button: 'right', action: 'up' });
  await expect(prompt);
}

try {
  await request('initialize', {
    protocolVersion: '2025-11-25',
    capabilities: {},
    clientInfo: { name: 'lemu-ci-wisp', version: '1' },
  });
  send({ method: 'notifications/initialized' });
  await tool('vm-wait', { until: 'up', 'timeout-ms': 15000 });
  await expect(prompt, 45000);
  switch (test) {
    case 'audio':
      await command('soundtest 440 1000');
      break;
    case 'display':
      await display();
      break;
    case 'io':
      if (arch === 'sparc64') {
        // the devices are on the kernel command line (wisp-io.py)
        await command('disk', 60000);
        await command('net', 60000);
      } else {
        await command('disk sda');
        await command('net eth0');
      }
      break;
    default:
      throw new Error('Unknown Wisp test: ' + test);
  }
  await write('poweroff');
  await tool('vm-wait', { until: 'gone', 'timeout-ms': 15000 });
} finally {
  bridge.stdin.end();
}
