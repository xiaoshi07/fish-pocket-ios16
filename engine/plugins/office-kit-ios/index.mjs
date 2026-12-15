// ctx.officeKit for iOS. The stock service runs LibreOffice Kit, which has no iOS build (ios.patch.yml
// turns it off), but the presets' tool-office stays registered and comes on whenever a skill named
// `office` loads. DS Bot ships one and tells the model that is how a document the user sent gets read,
// so without a service every office_render call failed with "The document converter is unavailable."
//
// What iOS can do without LibreOffice:
// - PDF: CoreGraphics draws its pages (native/image/pdf.c).
// - Word, Excel and PowerPoint (doc, docx, xls, xlsx, ppt, pptx): iOS's own document viewer, the one
//   behind the Files app's preview, opens them in a hidden web view and the app turns that into a PDF
//   (the `office` native capability, app/DshIOS/Office/OfficeRenderer.swift); its pages are then drawn
//   like any PDF's. office_render shows them, and office_convert saves that PDF when asked for `pdf`.
//   The viewer lays a Word file out by itself: page breaks and margins are the document's, but where a
//   page ends is not always where Word ends it, and headers and footers show once.
// Everything else fails as `unavailable`, which tool-office turns into "tell the user": OpenDocument
// files, conversion to anything but PDF, and recalculation. The stock service also serves the web UI's
// Office preview over Remote, which stays off as before.
//
// Selection rules, limits and messages follow the stock service: `pages` for documents and slides,
// `sheet` and an A1 `range` for workbooks, a worksheet larger than one image's limits split into
// several images as LibreOffice splits it.
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { inflateRawSync } from 'node:zlib';
import { Service } from '@deepseek-ai/cordis';
import { dshHomePath } from '@deepseek-ai/dsh-home-paths';
import { OfficeKitError } from '@deepseek-ai/dsh-office-kit';
import { imageBinding } from '../../shims/dsh-image.mjs';
import { capabilities, invoke } from '../ios-native/binding.mjs';

/** The stock engine's resolution when a call names none. */
export const DEFAULT_DPI = 144;
/** The stock service's input limit; the whole document stays in memory while it is drawn. */
export const MAX_SOURCE_BYTES = 50 * 1024 * 1024;
/** The stock service's limit on a converted file. */
export const MAX_OUTPUT_BYTES = 100 * 1024 * 1024;
/** How long a converted file stays, as in the stock service. */
export const OUTPUT_RETENTION_MS = 24 * 60 * 60 * 1000;

/** What iOS's document viewer opens, by the family the PDF it makes is laid out for. */
export const SYSTEM_FORMATS = {
  doc: 'text', docx: 'text', xls: 'spreadsheet', xlsx: 'spreadsheet', ppt: 'presentation', pptx: 'presentation',
};

const PDF_ONLY = 'Only PDFs can be rendered on iOS; Word, Excel and PowerPoint files cannot be rendered, converted or recalculated here.';
const OPEN_DOCUMENT = 'OpenDocument files (odt, ods, odp) cannot be opened on iOS; Word, Excel, PowerPoint and PDF files can be rendered.';
const RECALCULATE = 'Formulas cannot be recalculated on iOS: that needs LibreOffice, which iOS does not have.';

const convertOnlyToPdf = (format) =>
  `On iOS, Word, Excel and PowerPoint files convert only to pdf; converting to ${format} needs LibreOffice, which iOS does not have.`;

/** Classified failure for what the image addon reports. */
function nativeFailure(cause) {
  if (cause?.message === 'invalid') return new OfficeKitError('invalid-document', 'The file is not a readable PDF.', { cause });
  if (cause?.message === 'locked') return new OfficeKitError('invalid-document', 'The PDF is password-protected.', { cause });
  return new OfficeKitError('failed', `The PDF could not be rendered: ${cause?.message ?? cause}`, { cause });
}

const VIEWER_CODES = new Set(['invalid-document', 'invalid-request', 'timeout', 'failed', 'unavailable', 'output-too-large']);

/** The app answers a failed `office.pdf` with `<code>: <sentence>`. */
function viewerFailure(cause) {
  const message = String(cause?.message ?? cause);
  const coded = /^([a-z-]+): ([\s\S]*)$/.exec(message);
  return coded && VIEWER_CODES.has(coded[1])
    ? new OfficeKitError(coded[1], coded[2], { cause })
    : new OfficeKitError('failed', `iOS could not draw the document: ${message}`, { cause });
}

/** The source's bytes, refused over the stock input limit. */
async function readSource(source, signal, what) {
  signal.throwIfAborted();
  const { bytes } = await source.read(signal, MAX_SOURCE_BYTES);
  if (bytes.byteLength > MAX_SOURCE_BYTES) {
    throw new OfficeKitError('input-too-large', `The ${what} is larger than ${MAX_SOURCE_BYTES} bytes.`);
  }
  return Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
}

/**
 * Draw a PDF's pages as PNG images within the request's limits, refusing a selection over them rather than
 * cutting it short, as the stock service does. Documents and slides select `pages`; a workbook's PDF has one
 * page per worksheet image, all of which are drawn and labelled by `labels`.
 * @param addon - the dsh_image addon.
 * @param data - the PDF.
 * @param request - an OfficeImagesRequest.
 * @param signal - caller cancellation, checked between pages.
 * @param sheets - for a workbook: `{ labels: [{sheet, range}] per PDF page, count: visible worksheets }`.
 * @returns an OfficeImagesResult.
 */
async function drawPages(addon, data, request, signal, sheets) {
  let sizes;
  try { sizes = await addon.pdfInfo(data); } catch (cause) { throw nativeFailure(cause); }
  const pageCount = sizes.length / 2;
  if (pageCount === 0) throw new OfficeKitError('invalid-document', 'The document contains no renderable pages.');

  const { maxImages, maxPixels, maxDimension, maxBytes } = request;
  let pages;
  if (sheets) {
    if (pageCount > maxImages) {
      throw new OfficeKitError('output-too-large',
        `The worksheets come to ${pageCount} images, more than the ${maxImages} one render returns; select a sheet and a smaller range.`);
    }
    pages = Array.from({ length: pageCount }, (_, i) => i + 1);
  } else {
    pages = request.pages ?? Array.from({ length: Math.min(pageCount, maxImages + 1) }, (_, i) => i + 1);
    if (pages.length > maxImages) {
      throw new OfficeKitError('output-too-large', `The selection has more than ${maxImages} pages, the most one render returns.`);
    }
    if (pages.some((page) => page > pageCount)) {
      throw new OfficeKitError('invalid-request', `Selected page lies outside the ${pageCount}-page document.`);
    }
  }
  const dpi = request.dpi ?? DEFAULT_DPI;
  // Every page is sized before any is drawn, so an oversized one fails the call at once.
  const planned = pages.map((page) => {
    const points = { width: sizes[(page - 1) * 2], height: sizes[(page - 1) * 2 + 1] };
    if (!(points.width > 0 && points.height > 0)) throw new OfficeKitError('invalid-document', `Page ${page} cannot be read.`);
    const width = Math.ceil(points.width * dpi / 72 - 1e-9);
    const height = Math.ceil(points.height * dpi / 72 - 1e-9);
    if (width > maxDimension || height > maxDimension || width * height > maxPixels) {
      throw new OfficeKitError('output-too-large',
        `${sheets ? 'A worksheet image' : `Page ${page}`} at ${dpi} DPI is ${width}x${height} pixels, above the ${maxDimension}-pixel side or ${maxPixels}-pixel limit.`);
    }
    return { page, width, height };
  });

  const images = [];
  let total = 0;
  for (const { page, width, height } of planned) {
    signal.throwIfAborted();
    let png;
    try { png = await addon.pdfPage(data, page, width, height); } catch (cause) { throw nativeFailure(cause); }
    total += png.byteLength;
    if (total > maxBytes) {
      throw new OfficeKitError('output-too-large', `The rendered images total more than ${maxBytes} bytes.`);
    }
    const label = sheets ? sheets.labels[page - 1] ?? {} : { page };
    images.push({ png, width, height, ...label });
  }
  return { images, pageCount: sheets ? sheets.count : pageCount, dpi, missingFonts: [] };
}

/**
 * Render the selected pages of a PDF as PNG images.
 * @param addon - the dsh_image addon.
 * @param request - an OfficeImagesRequest for a PDF.
 * @param signal - caller cancellation.
 */
export async function renderPdf(addon, request, signal = new AbortController().signal) {
  return drawPages(addon, await readSource(request.source, signal, 'PDF'), request, signal);
}

// -- What the viewer cannot see in the document --------------------------------------------------------

/** One file out of a zip (docx and xlsx are zips), as text, or null. No Zip64: such a file is just not read. */
export function zipText(bytes, name, limit = 64 * 1024 * 1024) {
  const buf = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let end = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65_557); i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) { end = i; break; }
  }
  if (end < 0) return null;
  const count = buf.readUInt16LE(end + 10);
  let at = buf.readUInt32LE(end + 16);
  for (let n = 0; n < count && at + 46 <= buf.length; n++) {
    if (buf.readUInt32LE(at) !== 0x02014b50) return null;
    const method = buf.readUInt16LE(at + 10);
    const compressed = buf.readUInt32LE(at + 20);
    const size = buf.readUInt32LE(at + 24);
    const nameLength = buf.readUInt16LE(at + 28);
    const local = buf.readUInt32LE(at + 42);
    const entry = buf.toString('utf8', at + 46, at + 46 + nameLength);
    at += 46 + nameLength + buf.readUInt16LE(at + 30) + buf.readUInt16LE(at + 32);
    if (entry !== name) continue;
    if (size > limit || local + 30 > buf.length || buf.readUInt32LE(local) !== 0x04034b50) return null;
    const start = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
    const data = buf.subarray(start, start + compressed);
    try {
      if (method === 0) return data.toString('utf8');
      if (method === 8) return inflateRawSync(data, { maxOutputLength: limit }).toString('utf8');
    } catch {}
    return null;
  }
  return null;
}

const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };

/** The attributes of one XML start tag, prefixes kept (`r:id`). */
function attributes(tag) {
  const out = {};
  for (const [, key, value] of tag.matchAll(/([\w:.-]+)="([^"]*)"/g)) {
    out[key] = value.replace(/&(#x[0-9a-f]+|#\d+|\w+);/gi, (whole, code) => code[0] === '#'
      ? String.fromCodePoint(code[1] === 'x' || code[1] === 'X' ? parseInt(code.slice(2), 16) : Number(code.slice(1)))
      : ENTITIES[code] ?? whole);
  }
  return out;
}

const truthy = (value) => value === '1' || value === 'true';

/**
 * An xlsx's worksheets in order, with which are hidden and which of their rows and columns are: the viewer
 * leaves all three out of what it shows, so an A1 range only maps onto its table with these. Null when the
 * workbook cannot be read this way (an xls, a damaged file).
 */
export function workbookSheets(bytes) {
  const book = zipText(bytes, 'xl/workbook.xml');
  if (book === null) return null;
  const targets = new Map();
  for (const tag of (zipText(bytes, 'xl/_rels/workbook.xml.rels') ?? '').match(/<Relationship\b[^>]*>/g) ?? []) {
    const { Id, Target } = attributes(tag);
    if (Id && Target) targets.set(Id, Target);
  }
  return (book.match(/<sheet\b[^>]*>/g) ?? []).map((tag) => {
    const sheet = attributes(tag);
    const relation = Object.entries(sheet).find(([key]) => key.endsWith(':id'))?.[1];
    const target = targets.get(relation);
    const part = target === undefined ? null
      : target.startsWith('/') ? target.slice(1) : path.posix.normalize(`xl/${target}`);
    const xml = part === null ? '' : zipText(bytes, part) ?? '';
    const rows = new Set();
    for (const tag of xml.match(/<row\b[^>]*>/g) ?? []) {
      const row = attributes(tag);
      if (truthy(row.hidden) && Number(row.r) > 0) rows.add(Number(row.r));
    }
    const columns = new Set();
    for (const tag of xml.match(/<col\b[^>]*>/g) ?? []) {
      const col = attributes(tag);
      if (!truthy(col.hidden)) continue;
      for (let c = Number(col.min); c <= Math.min(Number(col.max), 16_384); c++) columns.add(c);
    }
    return { name: sheet.name ?? '', hidden: sheet.state === 'hidden' || sheet.state === 'veryHidden', rows, columns };
  });
}

/** The `w:val` of a size element (half-points) in `xml`, as points, or null. */
function halfPoints(xml) {
  const value = Number(attributes(/<w:sz\b[^>]*>/.exec(xml ?? '')?.[0] ?? '')['w:val']);
  return value > 0 ? value / 2 : null;
}

/**
 * What the viewer does not take from a docx: its first section's page size (it shows the width but not where a
 * page ends) and the size of text with none of its own, which the viewer sets at 18 for reading on a phone and
 * Word takes from the default paragraph style. Empty when the file cannot be read this way (a .doc).
 * @returns `{ pageSize?: {width, height}, fontSize? }` in points.
 */
export function documentFacts(bytes) {
  const facts = {};
  const tag = /<w:pgSz\b[^>]*>/.exec(zipText(bytes, 'word/document.xml') ?? '')?.[0];
  if (tag) {
    const size = attributes(tag);
    const width = Number(size['w:w']) / 20, height = Number(size['w:h']) / 20;
    if (width > 0 && height > 0) facts.pageSize = { width, height };
  }
  const styles = zipText(bytes, 'word/styles.xml');
  if (styles !== null) {
    const normal = [...styles.matchAll(/<w:style\b([^>]*)>([\s\S]*?)<\/w:style>/g)].find(([, head]) => {
      const style = attributes(head);
      return style['w:type'] === 'paragraph' && truthy(style['w:default']);
    });
    const defaults = /<w:rPrDefault>[\s\S]*?<\/w:rPrDefault>/.exec(styles)?.[0];
    // Word's own default is 10 point when neither says.
    facts.fontSize = halfPoints(/<w:rPr>[\s\S]*?<\/w:rPr>/.exec(normal?.[2] ?? '')?.[0]) ?? halfPoints(defaults) ?? 10;
  }
  return facts;
}

/** An A1 rectangle, one-based and ordered, or null when `text` is not one. */
export function parseRange(text) {
  const match = /^\$?([A-Z]{1,3})\$?([1-9]\d{0,6})(?::\$?([A-Z]{1,3})\$?([1-9]\d{0,6}))?$/i.exec(text.trim());
  if (!match) return null;
  const column = (letters) => [...letters.toUpperCase()].reduce((n, letter) => n * 26 + letter.charCodeAt(0) - 64, 0);
  const [c1, r1] = [column(match[1]), Number(match[2])];
  const [c2, r2] = match[3] ? [column(match[3]), Number(match[4])] : [c1, r1];
  return { top: Math.min(r1, r2), left: Math.min(c1, c2), bottom: Math.max(r1, r2), right: Math.max(c1, c2) };
}

/** The A1 name of a parsed range, as LibreOffice labels a worksheet image: `B1:F8`. */
export function rangeName({ top, left, bottom, right }) {
  const letters = (n) => (n > 26 ? letters(Math.floor((n - 1) / 26)) : '') + String.fromCharCode(65 + ((n - 1) % 26));
  return `${letters(left)}${top}:${letters(right)}${bottom}`;
}

/** First and last shown line of `from`..`to`, as positions in the viewer's table (zero-based), or null. */
function shownLines(from, to, hidden) {
  let first = from, last = to;
  while (first <= last && hidden.has(first)) first++;
  while (last >= first && hidden.has(last)) last--;
  if (first > last) return null;
  const before = (line) => [...hidden].filter((h) => h < line).length;
  return [first - 1 - before(first), last - 1 - before(last)];
}

/**
 * A1 range → rows and columns of the viewer's table, skipping the sheet's hidden rows and columns.
 * @param range - parsed A1 rectangle.
 * @param sheet - the worksheet's hidden lines, or undefined when they are not known (an xls).
 */
export function tableCells(range, sheet) {
  const rows = shownLines(range.top, range.bottom, sheet?.rows ?? new Set());
  const columns = shownLines(range.left, range.right, sheet?.columns ?? new Set());
  if (rows === null || columns === null) return null;
  return { top: rows[0], bottom: rows[1], left: columns[0], right: columns[1] };
}

// -- Converted files ------------------------------------------------------------------------------------

/** Directory name for one owner, independent of characters the owner id may contain (the stock layout). */
const ownerDirectory = (owner) => `session-${createHash('sha256').update(owner).digest('hex').slice(0, 24)}`;

/**
 * office_convert's files: each in its own directory under its owner's, as the stock service keeps them;
 * deleted after a day, when their Session ends, and (left from an earlier run) at the next start.
 */
export class OutputFiles {
  timers = new Set();

  constructor(root, retentionMs = OUTPUT_RETENTION_MS) {
    this.root = root;
    this.retentionMs = retentionMs;
    this.sweep = this.sweepExpired();
  }

  async save(owner, name, data) {
    await this.sweep;
    const directory = path.join(this.root, ownerDirectory(owner), randomUUID());
    const file = path.join(directory, path.basename(name));
    await fs.mkdir(directory, { recursive: true, mode: 0o700 });
    await fs.writeFile(file, data, { flag: 'wx', mode: 0o600 });
    const timer = setTimeout(() => {
      this.timers.delete(timer);
      fs.rm(directory, { recursive: true, force: true }).catch(() => {});
    }, this.retentionMs);
    timer.unref?.();
    this.timers.add(timer);
    return file;
  }

  release(owner) {
    return fs.rm(path.join(this.root, ownerDirectory(owner)), { recursive: true, force: true }).catch(() => {});
  }

  async sweepExpired() {
    const owners = await fs.readdir(this.root, { withFileTypes: true }).catch(() => []);
    for (const owner of owners) {
      if (!owner.isDirectory() || !/^session-[0-9a-f]{24}$/.test(owner.name)) continue;
      const base = path.join(this.root, owner.name);
      for (const entry of await fs.readdir(base, { withFileTypes: true }).catch(() => [])) {
        const directory = path.join(base, entry.name);
        const info = await fs.stat(directory).catch(() => null);
        if (entry.isDirectory() && info && Date.now() - info.mtimeMs > this.retentionMs) {
          await fs.rm(directory, { recursive: true, force: true }).catch(() => {});
        }
      }
    }
  }

  dispose() {
    for (const timer of this.timers) clearTimeout(timer);
    this.timers.clear();
  }
}

// -- The service ----------------------------------------------------------------------------------------

/**
 * Have iOS's document viewer turn a document into a PDF. The source is copied into a folder of its own,
 * which is all the viewer may read, and the PDF is written next to it.
 * @param viewer - `(args) => reply` for the `office.pdf` native capability.
 * @param bytes - the document.
 * @param extension - its format, which the viewer goes by.
 * @param options - `{ pageSize, fontSize, sheet, cells, tile }`, see OfficeRenderer.Options in the app.
 * @returns `{ pdf, reply }`.
 */
export async function convertWithSystem(viewer, bytes, extension, options, signal) {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'office-'));
  try {
    const input = path.join(directory, `document.${extension}`);
    const output = path.join(directory, 'document.pdf');
    await fs.writeFile(input, bytes);
    signal.throwIfAborted();
    let reply;
    try {
      reply = await viewer({ input, output, kind: SYSTEM_FORMATS[extension], ...options });
    } catch (cause) { throw viewerFailure(cause); }
    signal.throwIfAborted();
    const pdf = await fs.readFile(output).catch((cause) => {
      throw new OfficeKitError('failed', 'iOS did not produce the PDF.', { cause });
    });
    if (pdf.byteLength > MAX_OUTPUT_BYTES) {
      throw new OfficeKitError('output-too-large', `The PDF is larger than ${MAX_OUTPUT_BYTES} bytes.`);
    }
    return { pdf, reply };
  } finally {
    await fs.rm(directory, { recursive: true, force: true }).catch(() => {});
  }
}

/** The worksheet the request names, checked against the workbook's own list when there is one. */
function checkedSheet(sheets, name) {
  if (name === undefined || sheets === null) return undefined;
  const sheet = sheets.find((candidate) => candidate.name === name);
  if (sheet === undefined) throw new OfficeKitError('invalid-request', `No worksheet is named "${name}".`);
  if (sheet.hidden) throw new OfficeKitError('invalid-request', `Worksheet "${name}" is hidden; iOS renders only visible worksheets.`);
  return sheet;
}

/**
 * Render a Word, Excel or PowerPoint file through iOS's document viewer.
 * @param addon - the dsh_image addon.
 * @param viewer - the `office.pdf` native capability.
 * @param request - an OfficeImagesRequest for doc, docx, xls, xlsx, ppt or pptx.
 */
export async function renderWithSystem(addon, viewer, request, signal = new AbortController().signal) {
  const { extension } = request;
  const bytes = await readSource(request.source, signal, 'document');
  if (SYSTEM_FORMATS[extension] !== 'spreadsheet') {
    const { pdf } = await convertWithSystem(viewer, bytes, extension, extension === 'docx' ? documentFacts(bytes) : {}, signal);
    return drawPages(addon, pdf, request, signal);
  }
  const sheets = extension === 'xlsx' ? workbookSheets(bytes) : null;
  const sheet = checkedSheet(sheets, request.sheet);
  let range, cells;
  if (request.range !== undefined) {
    range = parseRange(request.range);
    if (range === null) throw new OfficeKitError('invalid-request', 'range must be an A1 rectangle such as A1:H40.');
    cells = tableCells(range, sheet);
    if (cells === null) throw new OfficeKitError('invalid-request', 'Every row or every column of the range is hidden.');
  }
  const tile = { dpi: request.dpi ?? DEFAULT_DPI, maxDimension: request.maxDimension, maxPixels: request.maxPixels };
  const { pdf, reply } = await convertWithSystem(viewer, bytes, extension, {
    ...request.sheet === undefined ? {} : { sheet: request.sheet }, ...cells ? { cells } : {}, tile,
  }, signal);
  // With one visible worksheet the viewer shows no names: it is the one the workbook lists, or the one asked for.
  const only = sheets?.filter((candidate) => !candidate.hidden);
  const unnamed = only?.length === 1 ? only[0].name : request.sheet;
  const labels = (reply.pages ?? []).map((page) => {
    const name = page.sheet ?? unnamed;
    return { ...name === undefined ? {} : { sheet: name }, ...range ? { range: rangeName(range) } : {} };
  });
  return drawPages(addon, pdf, request, signal, { labels, count: (reply.sheets ?? []).length || 1 });
}

export class IosOfficeKit extends Service {
  // Not a #private field: cordis hands callers a Proxy of the service, and private fields do not pass through it.
  tail = Promise.resolve();

  /**
   * @param addon - the dsh_image addon.
   * @param viewer - the `office.pdf` native capability, or null where there is none (a Mac).
   * @param outputDirectory - where converted files go; tool-office checks it resolves inside the filesystem.
   */
  constructor(ctx, addon, viewer = null, outputDirectory = dshHomePath('office-kit', 'outputs')) {
    super(ctx, 'officeKit');
    this.addon = addon;
    this.viewer = viewer;
    this.outputDirectory = outputDirectory;
    this.outputs = new OutputFiles(outputDirectory);
    ctx.on('session/disposed', (session) => { void this.outputs.release(session.id); });
    ctx.effect(() => () => this.outputs.dispose());
  }

  /** One document at a time: the engine lives inside the app's memory limit, and office_render may run in parallel. */
  queued(work) {
    const run = this.tail.then(work);
    this.tail = run.catch(() => {});
    return run;
  }

  unsupported(extension) {
    if (this.viewer === null) return PDF_ONLY;
    return SYSTEM_FORMATS[extension] === undefined ? OPEN_DOCUMENT : null;
  }

  /**
   * Render pages, slides or worksheet areas as PNG images.
   * @param request - an OfficeImagesRequest.
   * @param signal - caller cancellation.
   */
  async renderImages(request, signal = new AbortController().signal) {
    if (request.extension === 'pdf') return this.queued(() => renderPdf(this.addon, request, signal));
    const refusal = this.unsupported(request.extension);
    if (refusal) throw new OfficeKitError('unavailable', refusal);
    return this.queued(() => renderWithSystem(this.addon, this.viewer, request, signal));
  }

  /**
   * Convert a Word, Excel or PowerPoint file to PDF; every other conversion fails as unavailable.
   * @param request - an OfficeConversionRequest.
   * @param signal - caller cancellation.
   */
  async convertTo(request, signal = new AbortController().signal) {
    const refusal = this.unsupported(request.extension) ?? (request.format === 'pdf' ? null : convertOnlyToPdf(request.format));
    if (refusal) throw new OfficeKitError('unavailable', refusal);
    return this.queued(async () => {
      const bytes = await readSource(request.source, signal, 'document');
      const facts = request.extension === 'docx' ? documentFacts(bytes) : {};
      const { pdf } = await convertWithSystem(this.viewer, bytes, request.extension, facts, signal);
      let pageCount;
      try { pageCount = (await this.addon.pdfInfo(pdf)).length / 2; } catch (cause) { throw nativeFailure(cause); }
      signal.throwIfAborted();
      const file = await this.outputs.save(request.output.owner, request.output.name, pdf);
      return { path: file, bytes: pdf.byteLength, pageCount, missingFonts: [] };
    });
  }

  async convert() { throw new OfficeKitError('unavailable', 'The Office preview is not available on iOS.'); }

  async recalculate() { throw new OfficeKitError('unavailable', RECALCULATE); }
}

/** The `office.pdf` native capability, or null in a build without it. */
function systemViewer() {
  return capabilities()?.office?.includes('pdf') ? (args) => invoke('office', 'pdf', args) : null;
}

export default function OfficeKitIos(ctx) {
  const addon = imageBinding();
  if (addon === null) {
    ctx.logger.debug('no dsh_image addon; office_render stays unavailable');
    return;
  }
  const viewer = systemViewer();
  ctx.plugin(class extends IosOfficeKit {
    constructor(serviceCtx) { super(serviceCtx, addon, viewer); }
  });
}
