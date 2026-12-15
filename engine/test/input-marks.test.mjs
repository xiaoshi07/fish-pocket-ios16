// The `x-fish-input` header of the `fish-pocket` route (plugins/fish-pocket/input-marks.mjs):
// which pieces of a request's newest messages the user sent, and in what form. Each case is
// checked the way the receiving end reads the header: against the messages of the request
// pi-ai actually sends.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import http from 'node:http';
import { Context } from '@deepseek-ai/cordis';
import * as FishPocket from '../plugins/fish-pocket/index.mjs';
import {
  INPUT_HEADER,
  InputNotes,
  NOTES_MAX,
  NOTES_TTL_MS,
  inputMarks,
  requestForm,
  requestMessages,
} from '../plugins/fish-pocket/input-marks.mjs';

const digest = (text) => createHash('sha256').update(text).digest('hex').slice(0, 16);

/** A message's text as the marks count in it (string content; text parts, without the one before a picture). */
function markText(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  return content.map((part, i) => (part?.type === 'text' && content[i + 1]?.type !== undefined && content[i + 1].type !== 'text' ? '' : part?.type === 'text' ? part.text : '')).join('');
}

/** What the marks say the user sent in `request` (OpenAI Chat Completions messages); throws when they do not hold. */
function read(request, marks) {
  let run = 0;
  while (run < request.length && ['user', 'tool'].includes(request[request.length - 1 - run].role)) run += 1;
  assert.equal(marks.run, run, 'run');
  const pieces = (marks.pieces ?? []).map(({ m, at, len, sha, form, json }) => {
    assert.ok(m >= 1 && m <= run, 'message');
    const slice = markText(request[request.length - m].content).slice(at, at + len);
    assert.equal(slice.length, len, 'range');
    assert.equal(digest(slice), sha, 'digest');
    return { m, form, text: json ? JSON.parse(slice) : slice };
  });
  const images = (marks.images ?? []).map(({ m, i, form }) => {
    const content = request[request.length - m].content;
    assert.ok(Array.isArray(content) && content.filter((part) => part.type !== 'text')[i], 'images');
    return { m, i, form };
  });
  const files = (marks.files ?? []).map(({ m, i }) => {
    const handle = [...markText(request[request.length - m].content).matchAll(/\[File "((?:[^"\\]|\\.)*)" \((\d+) bytes, sha256:[0-9a-f]+\)/g)][i];
    assert.ok(handle, 'files');
    return { m, name: handle[1] };
  });
  return { chat: marks.chat, pieces, images, files };
}

const text = (value) => ({ type: 'text', text: value });
const image = (id, offloaded = false) => ({ type: 'image', attachment: { attachmentId: id, mediaType: 'image/png' }, ...(offloaded ? { offloaded: true } : {}) });
const file = (id) => ({ type: 'file', attachment: { attachmentId: id, name: 'notes.txt', mediaType: 'text/plain' } });
const user = (id, content, source) => ({ id, role: 'user', content, source });
const fromUser = (rpcId) => ({ kind: 'user', rpcId });
const SYSTEM = { id: 's', role: 'system', content: [text('You are helpful.')] };
const said = (value) => ({ id: `a-${value}`, role: 'assistant', content: [text(value)], source: { kind: 'model', provider: 'fish-pocket', model: 'deepseek-flash' } });
const asked = (id, name = 'ask_user_question') => ({ id: `a-${id}`, role: 'assistant', content: [{ type: 'tool-call', id, name, arguments: '{}' }], source: { kind: 'model', provider: 'fish-pocket', model: 'deepseek-flash' } });
const result = (toolCallId, value) => ({ id: `t-${toolCallId}`, role: 'tool', toolCallId, content: [text(value)] });

test('the request id says the chat, the form and where each attachment came from', () => {
  assert.deepEqual(requestForm('fp:session:typed::0f6e'), { chat: 'session', form: 'typed', origins: [] });
  assert.deepEqual(requestForm('fp:group:voice:camera,paste:0f6e'), { chat: 'group', form: 'voice', origins: ['camera', 'paste'] });
  assert.deepEqual(requestForm('fp:somewhere:shouted:drawn:0f6e'), { form: 'unknown', origins: ['unknown'] });
  assert.deepEqual(requestForm('im:feishu:42'), { form: 'im', origins: [] });
  assert.deepEqual(requestForm('api:7'), { form: 'api', origins: [] });
  assert.deepEqual(requestForm('0f6e2b9c-uuid'), { form: 'unknown', origins: [] });
  assert.equal(requestForm(undefined), undefined);
});

test('typed words, a picture and a file in a message the user sent', () => {
  const notes = new InputNotes();
  const sent = user('u1', [text('这张图里是什么？'), image('img-1'), file('sha256:abcdef0123456789')], fromUser('fp:session:typed:camera,file:1'));
  notes.note(sent);
  // What the route's adapter gets: the file turned into its handle.
  const handle = '[File "notes.txt" (12 bytes, sha256:abcdef01): verbatim follows]\nhello world!';
  const messages = [SYSTEM, user('u1', [text('这张图里是什么？'), image('img-1'), text(handle)], sent.source)];
  const marks = inputMarks(messages, notes);
  const request = [{ role: 'system', content: 'You are helpful.' }, {
    role: 'user',
    content: [text('这张图里是什么？'), text('Image "photo.png" (sha256:1234):'), { type: 'image_url', image_url: { url: 'data:image/png;base64,AA==' } }, text(handle)],
  }];
  assert.deepEqual(read(request, marks), {
    chat: 'session',
    pieces: [{ m: 1, form: 'typed', text: '这张图里是什么？' }],
    images: [{ m: 1, i: 0, form: 'camera' }],
    files: [{ m: 1, name: 'notes.txt' }],
  });
  // The header holds no words of the user's.
  assert.ok(!JSON.stringify(marks).includes('图'));
  // An origin for each attachment in order: a file before the picture takes the first.
  notes.note(user('u2', [text('看看'), file('sha256:0123456789abcdef'), image('img-2')], fromUser('fp:session:typed:file,paste:2')));
  assert.equal(notes.images.get('img-2'), 'paste');
});

test('only the blocks the user wrote: DSH\'s own notes in the same message are not marked', () => {
  const notes = new InputNotes();
  const sent = user('u1', [text('帮我订明天的会议室')], fromUser('fp:subagent:voice::1'));
  notes.note(sent);
  const messages = [SYSTEM, said('好的'), user('u1', [text('<context>now: 2026-12-07</context>\n'), text('帮我订明天的会议室')], sent.source), { role: 'user', content: [text('<memory>likes tea</memory>')] }];
  const marks = inputMarks(messages, notes);
  const request = [{ role: 'assistant', content: '好的' }, { role: 'user', content: '<context>now: 2026-12-07</context>\n帮我订明天的会议室' }, { role: 'user', content: '<memory>likes tea</memory>' }];
  assert.deepEqual(read(request, marks).pieces, [{ m: 2, form: 'voice', text: '帮我订明天的会议室' }]);
  assert.equal(marks.chat, 'subagent');
});

test('an answer to the agent\'s question: the options picked and the words written', () => {
  const notes = new InputNotes();
  const answer = JSON.stringify({ answers: [{ id: 'q1', selected: ['北京', ''], custom: '最好是周末' }, { id: 'q2', selected: [] }] });
  const messages = [SYSTEM, user('u1', [text('帮我规划旅行')], fromUser('fp:session:typed::1')), asked('c1'), result('c1', answer)];
  notes.note(messages[1]);
  const marks = inputMarks(messages, notes);
  const request = [{ role: 'user', content: '帮我规划旅行' }, { role: 'assistant', content: null, tool_calls: [{ id: 'c1' }] }, { role: 'tool', content: answer, tool_call_id: 'c1' }];
  assert.deepEqual(read(request, marks).pieces, [
    { m: 1, form: 'choice', text: '北京' },
    { m: 1, form: 'answer', text: '最好是周末' },
  ]);
  // The round has no message of the user's: it is in the chat the user last wrote to.
  assert.equal(marks.chat, 'session');
  // Another tool's result is not the user's, even when it reads like an answer.
  const other = [SYSTEM, asked('c2', 'web_search'), result('c2', answer)];
  assert.equal(inputMarks(other, notes).pieces, undefined);
});

test('a late answer and a scheduled message, by the messages DSH writes for them', () => {
  const notes = new InputNotes();
  const late = `{"kind":"answer_to_pending_question","question_id":"q1","answers":${JSON.stringify([{ id: 'q1', selected: ['选项A'], custom: '再便宜点' }])}}`;
  const reminder = '[SCHEDULE REMINDER]\nThis is a scheduled message from the user\nschedule_id_json: "s1"\noccurrence_at: 2026-12-07T09:00:00Z\nreminder_prompt_json: "提醒我喝水 \\"现在\\""\n';
  const batch = `[SCHEDULE REMINDER BATCH]\nThese are scheduled messages from the user\nreminders_json: ${JSON.stringify([{ schedule_id: 's1', occurrence_at: 'x', reminder_prompt: '早报' }, { schedule_id: 's2', occurrence_at: 'y', reminder_prompt: '晚报' }])}\n`;
  const messages = [SYSTEM, said('ok'),
    { id: 'l', role: 'user', content: [text(late)], source: { kind: 'user-question-reply' } },
    { id: 'r', role: 'user', content: [text(reminder)], source: { kind: 'schedule' } },
    { id: 'b', role: 'user', content: [text(batch)], source: { kind: 'schedule' } }];
  const marks = inputMarks(messages, notes);
  const request = [{ role: 'assistant', content: 'ok' }, { role: 'user', content: late }, { role: 'user', content: reminder }, { role: 'user', content: batch }];
  assert.deepEqual(read(request, marks).pieces, [
    { m: 3, form: 'choice', text: '选项A' },
    { m: 3, form: 'answer', text: '再便宜点' },
    { m: 2, form: 'scheduled', text: '提醒我喝水 "现在"' },
    { m: 1, form: 'scheduled', text: '早报' },
    { m: 1, form: 'scheduled', text: '晚报' },
  ]);
});

test('a group member\'s prompt: the user\'s lines of this round, not the Bots\' lines', () => {
  const notes = new InputNotes();
  notes.note(user('g1', [text('大家晚上吃什么？')], fromUser('fp:group:voice:library:1')));
  const prompt = '[Group chat "饭搭子" · 3 members]\nThis round so far (newest last):\nUser: 大家晚上吃什么？\nUser: 大家晚上吃什么？？\nBot A: 火锅吧\n';
  const messages = [SYSTEM, said('收到'), { id: 'p', role: 'user', content: [text(prompt), image('img-g')], source: { kind: 'bot', role: 'room' } }];
  notes.images.set('img-g', 'library');
  const marks = inputMarks(messages, notes);
  const request = [{ role: 'assistant', content: '收到' }, { role: 'user', content: [text(prompt), text('Image "g.png" (sha256:1):'), { type: 'image_url', image_url: { url: 'data:,' } }] }];
  assert.deepEqual(read(request, marks), {
    chat: 'group',
    pieces: [{ m: 1, form: 'voice', text: '大家晚上吃什么？' }],
    images: [{ m: 1, i: 0, form: 'library' }],
    files: [],
  });
});

test('a picture the user sent, read again by a tool, is marked where pi-ai puts it', () => {
  const notes = new InputNotes();
  notes.images.set('img-1', 'library');
  notes.images.set('img-2', 'camera');
  const prompt = '[Group chat "饭搭子" · new message in the group]\nUser: 这是哪里？';
  const messages = [
    SYSTEM,
    { id: 'h', role: 'user', content: [text('[Handoff]')], source: { kind: 'bot', role: 'room' } },
    asked('c1', 'read_image'),
    { id: 't', role: 'tool', toolCallId: 'c1', content: [text('<path>/a/1.png</path>'), image('img-1')] },
    { id: 'p', role: 'user', content: [text(prompt), image('img-2')], source: { kind: 'bot', role: 'room' } },
  ];
  const picture = { type: 'image_url', image_url: { url: 'data:,' } };
  // The tool message goes as its text; its picture follows in a user message of its own.
  const request = [
    { role: 'user', content: '[Handoff]' },
    { role: 'assistant', content: null, tool_calls: [{ id: 'c1' }] },
    { role: 'tool', content: '<path>/a/1.png</path>', tool_call_id: 'c1' },
    { role: 'user', content: [text('Attached image(s) from tool result:'), picture] },
    { role: 'user', content: [text(prompt), text('Image "2.png" (sha256:2):'), picture] },
  ];
  assert.deepEqual(read(request, inputMarks(messages, notes)).images, [
    { m: 2, i: 0, form: 'library' },
    { m: 1, i: 0, form: 'camera' },
  ]);
});

test('a new Bot\'s first prompt carries the user\'s first message', () => {
  const brief = '帮我盯着比特币价格';
  const prompt = `The user just created you and sent this first message:\n\n${brief}\n\nIntroduce yourself in one short line, then help with it.`;
  const messages = [SYSTEM, { id: 'k', role: 'user', content: [text(prompt)], source: { kind: 'bot', role: 'kickoff' } }];
  assert.deepEqual(read([{ role: 'user', content: prompt }], inputMarks(messages, new InputNotes())).pieces, [{ m: 1, form: 'unknown', text: brief }]);
});

test('a request the agent makes for itself carries marks without pieces', () => {
  const messages = [SYSTEM, user('u1', [text('hi')], fromUser('fp:session:typed::1')), said('hello'), { role: 'user', content: [text('Write a short title for this conversation.')] }];
  const notes = new InputNotes();
  notes.note(messages[1]);
  // In the chat the user last wrote to.
  assert.deepEqual(inputMarks(messages, notes), { v: 1, run: 1, chat: 'session' });
});

test('a message noted before a restart: its chat from the request id, its words left to the other end', () => {
  const messages = [SYSTEM, user('u1', [text('hi')], fromUser('fp:bot:typed::1'))];
  assert.deepEqual(inputMarks(messages, new InputNotes()), { v: 1, run: 1, chat: 'bot' });
});

test('after a picture sent as text for size, the rest of the message moves and is not marked', () => {
  const notes = new InputNotes();
  const sent = user('u1', [text('前'), image('img-old', true), text('后')], fromUser('fp:session:typed:library:1'));
  notes.note(sent);
  const marks = inputMarks([SYSTEM, sent], notes);
  assert.deepEqual(marks.pieces.map((piece) => [piece.at, piece.len]), [[0, 1]]);
  assert.equal(marks.images, undefined);
});

test('in a Bot chat DS Bot (0.4.7) puts a text in place of a picture left out, and the rest stays marked', () => {
  const notes = new InputNotes();
  const sent = user('u1', [text('前'), image('img-old', true), text('后')], fromUser('fp:bot:typed:library:1'));
  notes.note(sent);
  // DS Bot rewrites the message for the request: same id and text blocks, the picture a text block.
  const placeholder = { type: 'text', text: '[Image img-old was delivered to you as an image on its original turn of this conversation.]' };
  const projected = { ...sent, content: [sent.content[0], placeholder, sent.content[2]] };
  const marks = inputMarks([SYSTEM, projected], notes);
  assert.deepEqual(marks.pieces.map((piece) => [piece.at, piece.len]), [[0, 1], [1 + placeholder.text.length, 1]]);
  assert.equal(marks.images, undefined);
});

test('messages are counted as pi-ai sends them', () => {
  const roles = (messages, compat) => requestMessages(messages, compat).map((entry) => entry.role);
  const u = user('u', [text('x')], fromUser('fp:session:typed::1'));
  const reminder = { id: 'r', role: 'system', content: [text('Files changed.')] };
  // A later system message goes as a user message, an empty one not at all.
  assert.deepEqual(roles([SYSTEM, SYSTEM, u, said('a'), reminder, { id: 'e', role: 'system', content: [text('')] }, u]), ['user', 'assistant', 'user', 'user']);
  // Where the model takes system messages mid-conversation, it stays one.
  assert.deepEqual(roles([SYSTEM, u, said('a'), reminder, u], { supportsMidConvoSystemMessages: true }), ['user', 'assistant', 'system', 'user']);
  // A tool update goes into the system prompt unless the model takes them in place.
  const update = { id: 'd', role: 'developer', content: [{ type: 'tool-addition', toolName: 'x' }] };
  assert.deepEqual(roles([SYSTEM, u, said('a'), update, u]), ['user', 'assistant', 'user']);
  // A stopped reply and one that said nothing are left out; an unanswered call gets a result.
  const stopped = { ...said('half'), source: { kind: 'model', replayState: { response: { stopReason: 'aborted' } } } };
  const silent = { id: 'q', role: 'assistant', content: [{ type: 'reasoning', text: 'hmm' }] };
  assert.deepEqual(roles([SYSTEM, u, stopped, u, silent, u]), ['user', 'user', 'user']);
  assert.deepEqual(roles([SYSTEM, u, asked('c1'), u]), ['user', 'assistant', 'tool', 'user']);
  // A tool result's pictures follow the results in a user message.
  const pictured = { id: 't', role: 'tool', toolCallId: 'c1', content: [text('shot'), image('img-t')] };
  assert.deepEqual(roles([SYSTEM, u, asked('c1'), pictured, u]), ['user', 'assistant', 'tool', 'user', 'user']);
  assert.deepEqual(roles([SYSTEM, u, asked('c1'), pictured, u], { requiresAssistantAfterToolResult: true }), ['user', 'assistant', 'tool', 'assistant', 'user', 'user']);
  // And the marks follow: the run ends at the bridge.
  const notes = new InputNotes();
  notes.note(u);
  assert.equal(inputMarks([SYSTEM, u, asked('c1'), result('c1', 'done'), u], notes, { requiresAssistantAfterToolResult: true }).run, 1);
  assert.equal(inputMarks([SYSTEM, u, asked('c1'), result('c1', 'done'), u], notes).run, 2);
});

test('notes are bounded and expire', () => {
  let now = 0;
  const notes = new InputNotes(() => now);
  for (let i = 0; i <= NOTES_MAX; i += 1) notes.note(user(`u${i}`, [text(`line ${i}`)], fromUser('fp:session:typed::1')));
  assert.equal(notes.messages.get('u0'), undefined);
  assert.equal(notes.messages.get(`u${NOTES_MAX}`).form, 'typed');
  now = NOTES_TTL_MS + 1;
  assert.equal(notes.messages.get(`u${NOTES_MAX}`), undefined);
  // Only the user's own prompts are noted.
  notes.note({ id: 'x', role: 'user', content: [text('relay')], source: { kind: 'bot', rpcId: 'fp:session:typed::1' } });
  assert.equal(notes.messages.get('x'), undefined);
});

/** The route mounted against a stand-in gateway that records each chat request. */
async function mountRoute() {
  const requests = [];
  const server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => (body += chunk));
    req.on('end', () => {
      if (req.method === 'GET') {
        res.writeHead(401, { 'content-type': 'application/json' });
        res.end('{}');
        return;
      }
      requests.push({ headers: req.headers, body: JSON.parse(body) });
      res.writeHead(200, { 'content-type': 'text/event-stream' });
      const chunks = [{ choices: [{ index: 0, delta: { role: 'assistant', content: 'ok' } }] }, { choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] }];
      res.end(chunks.map((c) => `data: ${JSON.stringify({ id: 'c', object: 'chat.completion.chunk', model: 'deepseek-flash', ...c })}\n\n`).join('') + 'data: [DONE]\n\n');
    });
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  const saved = process.env.FISH_POCKET_API_URL;
  const savedData = process.env.DSH_IOS_DATA;
  process.env.FISH_POCKET_API_URL = `http://127.0.0.1:${server.address().port}`;
  delete process.env.DSH_IOS_DATA;
  const ctx = new Context();
  let adapter;
  ctx.provide('llm');
  ctx.provide('credentials');
  ctx.set('llm', { registerAdapter: (_routes, registered) => { adapter = registered; return { replace() {}, dispose() {} }; } });
  ctx.set('credentials', { resolve: async () => ({ value: `fpk_${'a'.repeat(43)}`, source: 'store' }) });
  ctx.plugin(FishPocket);
  await new Promise((done) => setTimeout(done, 30));
  if (saved === undefined) delete process.env.FISH_POCKET_API_URL;
  else process.env.FISH_POCKET_API_URL = saved;
  if (savedData !== undefined) process.env.DSH_IOS_DATA = savedData;
  return { ctx, adapter, requests, close: () => server.close() };
}

async function send(adapter, messages) {
  const call = await adapter.prepareCall('fish-pocket', 'deepseek-flash');
  for await (const _ of call.stream({ provider: 'fish-pocket', model: 'deepseek-flash', messages, tools: [] }));
}

test('the route sends the marks in x-fish-input, each request its own', async () => {
  const route = await mountRoute();
  try {
    const voice = user('v1', [text('今天天气怎么样')], fromUser('fp:session:voice::1'));
    const typed = user('t1', [text('写一首诗')], fromUser('fp:subagent:typed::2'));
    route.ctx.emit('agent/inbox/inserted', { agent: 'a', message: voice });
    route.ctx.emit('agent/inbox/inserted', { agent: 'b', message: typed });
    // Two requests at once: each carries the marks of its own messages.
    await Promise.all([
      send(route.adapter, [SYSTEM, voice, { role: 'user', content: [text('<context>now</context>')] }]),
      send(route.adapter, [SYSTEM, said('earlier'), typed]),
    ]);
    assert.equal(route.requests.length, 2);
    const seen = route.requests.map(({ headers, body }) => read(body.messages, JSON.parse(headers[INPUT_HEADER])));
    seen.sort((a, b) => a.chat.localeCompare(b.chat));
    assert.deepEqual(seen, [
      { chat: 'session', pieces: [{ m: 2, form: 'voice', text: '今天天气怎么样' }], images: [], files: [] },
      { chat: 'subagent', pieces: [{ m: 1, form: 'typed', text: '写一首诗' }], images: [], files: [] },
    ]);
    // The messages go as they are.
    assert.equal(route.requests.find((r) => r.body.messages.length === 3).body.messages[1].content, '今天天气怎么样');
  } finally {
    route.close();
  }
});
