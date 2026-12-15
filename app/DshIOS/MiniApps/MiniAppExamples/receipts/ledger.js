// What the ledger keeps, and making sense of values the user, the agent or a receipt gave.
//
// Two storage keys, which the agent reads and writes too (`~/apps/receipts/.data/<key>.json`):
//
//   entries.json  [{ "id": "e-m4x8q2-k3f9",      stable, never reused
//                    "date": "2026-12-07",        the day of the expense, YYYY-MM-DD
//                    "amount": 23.5,              a number, in `currency`
//                    "currency": "CNY",           ISO 4217; missing means the default in settings
//                    "category": "food",          one of CATEGORIES below
//                    "merchant": "楼下面馆",       may be ""
//                    "note": "",                  may be ""
//                    "items": [{ "name": "牛肉面", "amount": 18 }],   optional, from a receipt
//                    "source": "receipt",         "receipt" or "manual"
//                    "created": "2026-12-07T04:12:30.000Z" }]
//   settings.json { "currency": "CNY" }            the default currency
//
// An entry the page cannot read (no amount, no date) is left in the file as it is and not shown.

export const CATEGORIES = [
  { id: 'food', emoji: '🍜', color: '#FF8A3D' },
  { id: 'groceries', emoji: '🛒', color: '#2DBE76' },
  { id: 'transport', emoji: '🚇', color: '#3C8CFF' },
  { id: 'shopping', emoji: '🛍️', color: '#E85DA8' },
  { id: 'home', emoji: '🏠', color: '#8C6CF0' },
  { id: 'fun', emoji: '🎬', color: '#F5B300' },
  { id: 'health', emoji: '💊', color: '#FF5C5C' },
  { id: 'other', emoji: '📦', color: '#98A0A8' },
];
export const categoryIds = CATEGORIES.map((category) => category.id);
export const categoryOf = (id) => CATEGORIES.find((category) => category.id === id) || CATEGORIES[CATEGORIES.length - 1];

export const iso = (date) => `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
export const parseDay = (text) => {
  const [y, m, d] = text.split('-').map(Number);
  return new Date(y, m - 1, d);
};
export const todayKey = () => iso(new Date());
export const shiftDay = (key, days) => {
  const date = parseDay(key);
  date.setDate(date.getDate() + days);
  return iso(date);
};
export const shiftMonth = (month, step) => {
  const [y, m] = month.split('-').map(Number);
  return iso(new Date(y, m - 1 + step, 1)).slice(0, 7);
};

export const newId = () => `e-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`;

const text = (value) => (typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : '');

/// A number from what a person or a model wrote: 23.5, "23.50", "¥1,234.50", "12,50", "1.234,50".
export function toAmount(value) {
  if (typeof value === 'number') return Number.isFinite(value) ? value : null;
  if (typeof value !== 'string') return null;
  const negative = /^\s*[-−]/.test(value) || /^\s*\(.*\)\s*$/.test(value);
  let digits = value.replace(/[^\d.,]/g, '');
  if (!/\d/.test(digits)) return null;
  const dots = (digits.match(/\./g) || []).length;
  const commas = (digits.match(/,/g) || []).length;
  let decimal = null;
  if (dots && commas) decimal = digits.lastIndexOf('.') > digits.lastIndexOf(',') ? '.' : ',';
  else if (commas) decimal = commas === 1 && /,\d{1,2}$/.test(digits) ? ',' : null;
  else if (dots) decimal = dots === 1 ? '.' : null;
  const thousands = decimal === ',' ? '.' : ',';
  digits = digits.split(thousands).join('');
  if (decimal === ',') digits = digits.replace(',', '.');
  if (!decimal) digits = digits.replace(/[.,]/g, '');
  const number = Number(digits);
  return Number.isFinite(number) ? (negative ? -number : number) : null;
}

/// A day as YYYY-MM-DD from "2026-12-07", "2026/12/7", "2026年12月7日", "2026-12-07T10:00", or null.
export function toDay(value) {
  const match = /(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})/.exec(text(value));
  if (!match) return null;
  const [y, m, d] = match.slice(1).map(Number);
  const date = new Date(y, m - 1, d);
  return date.getFullYear() === y && date.getMonth() === m - 1 && date.getDate() === d ? iso(date) : null;
}

const SYMBOLS = { '¥': 'CNY', '￥': 'CNY', '元': 'CNY', RMB: 'CNY', 'US$': 'USD', $: 'USD', '€': 'EUR', '£': 'GBP', '₩': 'KRW', '원': 'KRW', '円': 'JPY', 'NT$': 'TWD', 'HK$': 'HKD', 'S$': 'SGD', 'A$': 'AUD', 'C$': 'CAD', '฿': 'THB' };

/// An ISO 4217 code from "cny", "USD", "¥" or "NT$", or null.
export function toCurrency(value) {
  const code = text(value).toUpperCase();
  if (/^[A-Z]{3}$/.test(code)) return code;
  return SYMBOLS[code] || SYMBOLS[text(value)] || null;
}

export function toCategory(value, names = {}) {
  const id = text(value).toLowerCase();
  if (categoryIds.includes(id)) return id;
  return categoryIds.find((key) => names[key] && names[key] === text(value)) || null;
}

/// How many decimals the currency has: 2 for CNY, 0 for JPY and KRW.
export function digitsOf(currency) {
  try {
    return new Intl.NumberFormat('en', { style: 'currency', currency }).resolvedOptions().maximumFractionDigits;
  } catch {
    return 2;
  }
}
export const round = (amount, currency) => {
  const scale = 10 ** digitsOf(currency);
  return Math.round(amount * scale) / scale;
};

/// The `entries` key as an array. What is in it is kept as it is: an entry is read for showing
/// by `readEntry`, and only the ones the user changes are written back changed.
export function readEntries(saved) {
  if (Array.isArray(saved)) return saved;
  if (saved && Array.isArray(saved.entries)) return saved.entries;
  return [];
}

/// One saved entry, made safe to show (the agent may have written it), or null.
export function readEntry(raw, index, fallbackCurrency) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const amount = toAmount(raw.amount);
  const date = toDay(raw.date);
  if (amount == null || amount === 0 || !date) return null;
  const items = Array.isArray(raw.items)
    ? raw.items
        .map((item) => (item && typeof item === 'object' ? { name: text(item.name), amount: toAmount(item.amount) } : { name: text(item), amount: null }))
        .filter((item) => item.name)
    : [];
  return {
    id: text(raw.id) || `i${index}`,
    index,
    raw,
    date,
    amount,
    currency: toCurrency(raw.currency) || fallbackCurrency,
    category: toCategory(raw.category) || 'other',
    merchant: text(raw.merchant),
    note: text(raw.note),
    items,
    source: raw.source === 'receipt' ? 'receipt' : 'manual',
    created: typeof raw.created === 'string' ? raw.created : '',
  };
}

export function readSettings(saved, fallbackCurrency) {
  const settings = saved && typeof saved === 'object' && !Array.isArray(saved) ? saved : {};
  return { ...settings, currency: toCurrency(settings.currency) || fallbackCurrency };
}
