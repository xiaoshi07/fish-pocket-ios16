// Reading a receipt: the photo goes to the agent with a request for one JSON object, and the
// answer is read leniently, since a model may wrap it in a code block or add a sentence.
import { flash } from './flash.js';
import { t } from './i18n.js';
import { categoryIds, toAmount, toCategory, toCurrency, toDay } from './ledger.js';

/// Whether the agent can be asked here, or why not: null when it can.
export function receiptBlocker() {
  const fp = window.fishpocket;
  if (!fp) return 'outside';
  const [major, minor] = String(fp.version || '1.0').split('.').map(Number);
  if (major < 1 || (major === 1 && (minor || 0) < 1)) return 'tooOld';
  if (!fp.canUse('agent.start') || !fp.canUse('agent.reply')) return 'notHere';
  return null;
}

/// Sends the photo: `{session}` once the agent has it. The answer comes from `answerOf`, which
/// a page opened again later can call too: reading a receipt can take a minute.
export async function sendReceipt(photo, { today, currency }) {
  const prompt = t.prompt({ today, currency, ids: categoryIds, names: t.categories });
  return window.fishpocket.agent.start(prompt, { images: [photo], ...(await flash()) });
}

/// The answer in `session`: `{session, reply}`. `onProgress` is told when it starts coming.
export function answerOf(session, { onProgress }) {
  return window.fishpocket.agent.reply(session, { onProgress });
}

/// A small copy of the photo to keep while the agent reads it, for a page opened again meanwhile.
export async function thumbnailOf(photo) {
  const bitmap = await createImageBitmap(photo);
  const scale = Math.min(1, 480 / Math.max(bitmap.width, bitmap.height));
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(bitmap.width * scale);
  canvas.height = Math.round(bitmap.height * scale);
  canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  bitmap.close?.();
  return canvas.toDataURL('image/jpeg', 0.7);
}

/// What was saved of a reading still going: `{session, started, thumb}`, or null.
export function readPending(saved) {
  if (!saved || typeof saved !== 'object' || typeof saved.session !== 'string' || !saved.session) return null;
  return {
    session: saved.session,
    started: Number.isFinite(saved.started) ? saved.started : Date.now(),
    thumb: typeof saved.thumb === 'string' && saved.thumb.startsWith('data:image/') ? saved.thumb : null,
  };
}

/// What the reply says:
/// - `{draft, complete: true}`: an amount was found; the rest may still be blank.
/// - `{draft, complete: false}`: nothing usable, or no amount; `draft` holds whatever was found.
/// - `{notReceipt: true, reason}`: the agent said the photo is not a receipt.
export function readReply(reply, { today, currency }) {
  const found = findObject(String(reply || ''));
  const blank = { amount: null, currency, date: today, category: 'other', merchant: '', note: '', items: [] };
  if (!found) return { draft: blank, complete: false, anything: false };
  const pick = (...keys) => {
    for (const key of keys) if (found[key] != null && found[key] !== '') return found[key];
    return undefined;
  };
  const rawTotal = pick('total', 'amount', 'total_amount', 'totalAmount', 'paid', 'sum');
  const amount = toAmount(rawTotal);
  if (found.error && (amount == null || amount <= 0)) {
    return { notReceipt: true, reason: typeof found.error === 'string' ? found.error.trim() : '', draft: blank, complete: false };
  }
  const words = (value) => (typeof value === 'string' ? value.trim() : '');
  const items = Array.isArray(found.items)
    ? found.items
        .slice(0, 60)
        .map((item) =>
          item && typeof item === 'object'
            ? { name: words(item.name ?? item.item ?? item.description), amount: toAmount(item.amount ?? item.price ?? item.total) }
            : { name: words(item), amount: null },
        )
        .filter((item) => item.name)
    : [];
  const draft = {
    amount: amount != null && amount > 0 ? amount : null,
    currency: toCurrency(pick('currency')) || (typeof rawTotal === 'string' && symbolCurrency(rawTotal)) || currency,
    date: toDay(pick('date')) || today,
    category: toCategory(pick('category'), t.categories) || 'other',
    merchant: words(pick('merchant', 'store', 'shop', 'vendor')),
    note: words(pick('note')),
    items,
  };
  return { draft, complete: draft.amount != null, anything: !!(draft.amount != null || draft.merchant || items.length) };
}

const symbolCurrency = (text) => {
  const symbol = /NT\$|HK\$|US\$|S\$|A\$|C\$|[¥￥€£₩$฿]|元|円|원/.exec(text);
  return symbol ? toCurrency(symbol[0]) : null;
};

/// The first JSON object in the text that looks like the answer: in a code block, the whole
/// text, or any `{…}` in it. Smart quotes and trailing commas are forgiven.
function findObject(text) {
  const candidates = [];
  for (const match of text.matchAll(/```[a-zA-Z]*\s*([\s\S]*?)```/g)) candidates.push(match[1]);
  candidates.push(text);
  for (let start = text.indexOf('{'); start >= 0; start = text.indexOf('{', start + 1)) {
    const end = closingBrace(text, start);
    if (end > start) candidates.push(text.slice(start, end + 1));
  }
  const objects = candidates.map(parse).filter(Boolean);
  const answer = (object) => ['total', 'amount', 'total_amount', 'totalAmount', 'error'].some((key) => key in object);
  return objects.find(answer) || objects[0] || null;
}

function parse(text) {
  const trimmed = text.trim();
  if (!trimmed) return null;
  for (const attempt of [trimmed, trimmed.replace(/[“”]/g, '"').replace(/,\s*([}\]])/g, '$1')]) {
    try {
      let value = JSON.parse(attempt);
      if (Array.isArray(value)) value = value[0];
      if (value && typeof value === 'object' && !Array.isArray(value)) return value;
    } catch {}
  }
  return null;
}

/// Where the `{` at `start` closes, minding strings; -1 if it does not.
function closingBrace(text, start) {
  let depth = 0;
  let quoted = false;
  for (let i = start; i < text.length; i++) {
    const char = text[i];
    if (quoted) {
      if (char === '\\') i++;
      else if (char === '"') quoted = false;
    } else if (char === '"') quoted = true;
    else if (char === '{') depth++;
    else if (char === '}' && --depth === 0) return i;
  }
  return -1;
}
