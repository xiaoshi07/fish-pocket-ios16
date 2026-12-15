// office_render on iOS: the presets' tool-office runs against office-kit-ios,
// which draws PDF pages with CoreGraphics (native/image/pdf.c) in place of the
// LibreOffice service iOS cannot run, and has iOS's own document viewer turn
// Word, Excel and PowerPoint files into a PDF first (the `office` native
// capability; a stand-in here writes the PDF the app would). DS Bot's `office`
// skill turns the tool on and tells the model to read a document the user sent
// with it; before the stand-in every call failed with "The document converter
// is unavailable."
// Needs a host build of the image addon (scripts/build-image-addon.sh).
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { Context } from '@deepseek-ai/cordis';
import * as toolOffice from '@deepseek-ai/dsh-tool-office';
import OfficeKitIos, {
  IosOfficeKit, OutputFiles, documentFacts, parseRange, rangeName, renderPdf, tableCells, workbookSheets, zipText,
} from '../plugins/office-kit-ios/index.mjs';
import { imageBinding } from '../shims/dsh-image.mjs';

const require = createRequire(import.meta.url);
const sharp = require(new URL('../node_modules/sharp/./dist/index.cjs', import.meta.url).pathname);
const addon = imageBinding();
const skip = addon === null ? 'image addon not built (scripts/build-image-addon.sh)' : false;

/**
 * A PDF with one page per spec, each a 200 x 100 pt media box: red left half, blue right half, and a green square
 * in the top-left corner, so a wrong rotation or crop shows in the corners.
 */
function pdf(pages) {
  const objects = [];
  const add = (body) => objects.push(body);
  const catalog = add(null);
  const tree = add(null);
  const kids = pages.map(({ rotate = 0, crop, media = [0, 0, 200, 100] }) => {
    const content = '1 0 0 rg 0 0 100 100 re f 0 0 1 rg 100 0 100 100 re f 0 1 0 rg 0 80 20 20 re f';
    const stream = add(`<< /Length ${content.length} >>\nstream\n${content}\nendstream`);
    return add(`<< /Type /Page /Parent ${tree} 0 R /MediaBox [${media.join(' ')}]${crop ? ` /CropBox [${crop.join(' ')}]` : ''} /Rotate ${rotate} /Contents ${stream} 0 R >>`);
  });
  objects[catalog - 1] = `<< /Type /Catalog /Pages ${tree} 0 R >>`;
  objects[tree - 1] = `<< /Type /Pages /Kids [${kids.map((kid) => `${kid} 0 R`).join(' ')}] /Count ${kids.length} >>`;
  let out = '%PDF-1.4\n';
  const offsets = objects.map((body, i) => {
    const at = out.length;
    out += `${i + 1} 0 obj\n${body}\nendobj\n`;
    return at;
  });
  const xref = out.length;
  out += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${offsets.map((at) => `${String(at).padStart(10, '0')} 00000 n \n`).join('')}`;
  out += `trailer\n<< /Size ${objects.length + 1} /Root ${catalog} 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, 'latin1');
}

const doc = pdf([{}, { rotate: 90 }, { rotate: 270 }, { crop: [100, 0, 200, 100] }, { rotate: 180 }]);

async function corners(png) {
  const { data, info } = await sharp(png).raw().toBuffer({ resolveWithObject: true });
  const name = { '255,0,0': 'red', '0,0,255': 'blue', '0,255,0': 'green' };
  const at = (x, y) => {
    const i = (y * info.width + x) * info.channels;
    return name[[data[i], data[i + 1], data[i + 2]].join(',')] ?? [data[i], data[i + 1], data[i + 2]].join(',');
  };
  const [r, b] = [info.width - 4, info.height - 4];
  return { size: `${info.width}x${info.height}`, tl: at(3, 3), tr: at(r, 3), bl: at(3, b), br: at(r, b) };
}

const limits = { maxImages: 20, maxPixels: 8_388_608, maxDimension: 8192, maxBytes: 32 * 1024 * 1024 };
const source = (bytes) => ({ key: 'k', version: '1', bytes: bytes.byteLength, read: async () => ({ bytes, version: '1' }) });

test('pages come out the way a viewer shows them: rotation and crop box applied', { skip }, async () => {
  const result = await renderPdf(addon, { extension: 'pdf', source: source(doc), ...limits, dpi: 72 });
  assert.equal(result.pageCount, 5);
  assert.equal(result.dpi, 72);
  assert.deepEqual(result.missingFonts, []);
  assert.deepEqual(await Promise.all(result.images.map(({ png }) => corners(png))), [
    { size: '200x100', tl: 'green', tr: 'blue', bl: 'red', br: 'blue' },
    { size: '100x200', tl: 'red', tr: 'green', bl: 'blue', br: 'blue' },
    { size: '100x200', tl: 'blue', tr: 'blue', bl: 'green', br: 'red' },
    { size: '100x100', tl: 'blue', tr: 'blue', bl: 'blue', br: 'blue' },
    { size: '200x100', tl: 'blue', tr: 'red', bl: 'blue', br: 'green' },
  ]);
  assert.deepEqual(result.images.map(({ page, width, height }) => [page, width, height]),
    [[1, 200, 100], [2, 100, 200], [3, 100, 200], [4, 100, 100], [5, 200, 100]]);
});

test('the stock selection rules: pages outside the document, too many, too large; default 144 DPI', { skip }, async () => {
  const one = await renderPdf(addon, { extension: 'pdf', source: source(doc), ...limits, pages: [2] });
  assert.deepEqual(one.images.map(({ page, width, height }) => [page, width, height]), [[2, 200, 400]]);
  assert.equal(one.dpi, 144);
  await assert.rejects(renderPdf(addon, { extension: 'pdf', source: source(doc), ...limits, pages: [6] }),
    { code: 'invalid-request', message: 'Selected page lies outside the 5-page document.' });
  await assert.rejects(renderPdf(addon, { extension: 'pdf', source: source(doc), ...limits, maxImages: 4 }),
    { code: 'output-too-large' });
  await assert.rejects(renderPdf(addon, { extension: 'pdf', source: source(doc), ...limits, pages: [1], dpi: 600, maxDimension: 1000 }),
    { code: 'output-too-large', message: /Page 1 at 600 DPI is 1667x834 pixels/ });
  await assert.rejects(renderPdf(addon, { extension: 'pdf', source: source(doc), ...limits, maxBytes: 100 }),
    { code: 'output-too-large' });
  await assert.rejects(renderPdf(addon, { extension: 'pdf', source: source(Buffer.from('%PDF-1.4 not really')), ...limits }),
    { code: 'invalid-document', message: 'The file is not a readable PDF.' });
});

/**
 * tool-office applied to a stand-in host with the real service, as the presets mount it. Without `viewer` the
 * service is the one a build without the native capability gets (a Mac); with it, the app's document viewer.
 */
async function officeTools(t, { viewer, files: extra = [] } = {}) {
  const root = new Context();
  const outputs = fs.mkdtempSync(path.join(os.tmpdir(), 'office-kit-ios-'));
  t.after(() => fs.rmSync(outputs, { recursive: true, force: true }));
  const fork = viewer
    ? root.plugin(class extends IosOfficeKit { constructor(ctx) { super(ctx, addon, viewer, outputs); } })
    : root.plugin(OfficeKitIos);
  t.after(() => fork.dispose());
  await new Promise((resolve) => setImmediate(resolve));
  const kit = root.get('officeKit');
  assert.ok(kit, 'office-kit-ios provided no officeKit');

  const files = new Map([['/home/dsh/doc.pdf', doc], ['/home/dsh/notes.docx', Buffer.from('PK')], ...extra]);
  const tools = new Map();
  const services = {
    officeKit: kit,
    llm: { resolveModelInfo: async () => ({ inputModalities: ['text', 'image'] }) },
    attachments: {
      imageLimits: { maxImagesPerMessage: 20, maxImagePixels: 8_388_608, maxImageDimension: 8192, maxMessageImageBytes: 32 * 1024 * 1024, maxImageBytes: 8 * 1024 * 1024 },
      saveImages: async (list) => list.map((image, i) => ({ attachmentId: `a${i}`, mediaType: 'image/png', bytes: image.data.byteLength, width: 1, height: 1 })),
      isAttachmentError: () => false,
    },
  };
  const ctx = {
    on() {},
    get: (name) => services[name],
    tools: { register: (definition) => tools.set(definition.name, definition) },
    workingDirectory: { ensure: async () => '/home/dsh' },
    fs: {
      resolve: async (path) => ({ displayPath: path }),
      stat: async (target) => (files.has(target.displayPath) ? { type: 'file', version: '1', size: files.get(target.displayPath).byteLength } : undefined),
      readByteRange: async (target) => files.get(target.displayPath).subarray(0, 1),
      readBytes: async (target) => files.get(target.displayPath),
      processPath: (target) => target.displayPath,
      processPathFromHostPath: (path) => path,
    },
  };
  toolOffice.apply(ctx, toolOffice.Config({}));
  const agent = { session: { id: 's', requestHeader: () => ({ config: { provider: 'fish-pocket', model: 'deepseek-flash' } }) }, options: {} };
  const exec = { agent, signal: new AbortController().signal };
  return { call: (name, args) => tools.get(name).execute(args, exec), outputs };
}

test('office_render reads a PDF the user sent instead of reporting the converter unavailable', { skip }, async (t) => {
  const { call } = await officeTools(t);
  const value = await call('office_render', { input: '/home/dsh/doc.pdf', pages: [1, 2] });
  assert.equal(value.operation, 'render');
  assert.equal(value.pageCount, 5);
  assert.equal(value.dpi, 144);
  assert.deepEqual(value.images.map(({ page }) => page), [1, 2]);
});

test('Office files say plainly that only PDFs render here, with tool-office\'s "tell the user" hint', { skip }, async (t) => {
  const { call } = await officeTools(t);
  const unavailable = /Only PDFs can be rendered on iOS; Word, Excel and PowerPoint files cannot be rendered, converted or recalculated here\. Tell the user/;
  await assert.rejects(call('office_render', { input: '/home/dsh/notes.docx' }), { message: unavailable });
  // Not "converted files are not available when the workspace is on a remote host": the output directory resolves.
  await assert.rejects(call('office_convert', { input: '/home/dsh/notes.docx', format: 'pdf' }), { message: unavailable });
});

/** A zip of `entries` ({name: text}), stored uncompressed except the ones named in `deflate`. */
function zip(entries, deflate = []) {
  const { deflateRawSync } = require('node:zlib');
  const locals = [], centrals = [];
  let offset = 0;
  for (const [name, text] of Object.entries(entries)) {
    const raw = Buffer.from(text, 'utf8');
    const packed = deflate.includes(name) ? deflateRawSync(raw) : raw;
    const method = deflate.includes(name) ? 8 : 0;
    const file = Buffer.from(name, 'utf8');
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(method, 8);
    local.writeUInt32LE(packed.length, 18); local.writeUInt32LE(raw.length, 22); local.writeUInt16LE(file.length, 26);
    const central = Buffer.alloc(46);
    central.writeUInt32LE(0x02014b50, 0); central.writeUInt16LE(method, 10);
    central.writeUInt32LE(packed.length, 20); central.writeUInt32LE(raw.length, 24);
    central.writeUInt16LE(file.length, 28); central.writeUInt32LE(offset, 42);
    locals.push(local, file, packed);
    centrals.push(central, file);
    offset += 30 + file.length + packed.length;
  }
  const directory = Buffer.concat(centrals);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(centrals.length / 2, 8); end.writeUInt16LE(centrals.length / 2, 10);
  end.writeUInt32LE(directory.length, 12); end.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, directory, end]);
}

const workbook = zip({
  'xl/workbook.xml': '<workbook xmlns:r="r"><sheets><sheet name="汇总" sheetId="1" r:id="rId1"/>'
    + '<sheet name="Q&amp;A" sheetId="2" state="hidden" r:id="rId2"/><sheet name="明细" sheetId="3" r:id="rId3"/></sheets></workbook>',
  'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/>'
    + '<Relationship Id="rId2" Target="worksheets/sheet2.xml"/><Relationship Target="/xl/worksheets/sheet3.xml" Id="rId3"/></Relationships>',
  'xl/worksheets/sheet1.xml': '<worksheet><cols><col min="1" max="1" width="9"/></cols><sheetData><row r="1"/></sheetData></worksheet>',
  'xl/worksheets/sheet2.xml': '<worksheet/>',
  'xl/worksheets/sheet3.xml': '<worksheet><cols><col min="4" max="5" hidden="1"/><col min="7" max="7" hidden="true"/></cols>'
    + '<sheetData><row r="2" hidden="1"></row><row r="3"/><row r="7" spans="1:3" hidden="1"/><rowBreaks/></sheetData></worksheet>',
}, ['xl/worksheets/sheet3.xml']);

test('reads what the viewer leaves out: worksheets, hidden ones, hidden rows and columns, the page size', () => {
  const sheets = workbookSheets(workbook);
  assert.deepEqual(sheets.map(({ name, hidden }) => [name, hidden]), [['汇总', false], ['Q&A', true], ['明细', false]]);
  assert.deepEqual([...sheets[2].rows], [2, 7]);
  assert.deepEqual([...sheets[2].columns], [4, 5, 7]);
  assert.equal(workbookSheets(Buffer.from('not a zip')), null);
  assert.equal(zipText(workbook, 'missing.xml'), null);
  const docx = zip({
    'word/document.xml': '<w:document><w:sectPr><w:pgSz w:w="11906" w:h="16838" w:orient="portrait"/></w:sectPr></w:document>',
    'word/styles.xml': '<w:styles><w:docDefaults><w:rPrDefault><w:rPr><w:sz w:val="24"/></w:rPr></w:rPrDefault></w:docDefaults>'
      + '<w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"><w:rPr><w:sz w:val="40"/></w:rPr></w:style>'
      + '<w:style w:styleId="Normal" w:default="1" w:type="paragraph"><w:name w:val="Normal"/><w:rPr><w:sz w:val="21"/></w:rPr></w:style></w:styles>',
  });
  assert.deepEqual(documentFacts(docx), { pageSize: { width: 595.3, height: 841.9 }, fontSize: 10.5 });
  // No size on the default paragraph style: the document's default, then Word's own 10 point.
  const plain = zip({ 'word/styles.xml': '<w:styles><w:docDefaults><w:rPrDefault><w:rPr><w:sz w:val="22"/></w:rPr></w:rPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1"><w:rPr/></w:style></w:styles>' });
  assert.deepEqual(documentFacts(plain), { fontSize: 11 });
  assert.deepEqual(documentFacts(zip({ 'word/styles.xml': '<w:styles/>' })), { fontSize: 10 });
  assert.deepEqual(documentFacts(Buffer.from('PK')), {});
});

test('an A1 range maps onto the viewer\'s table without the hidden rows and columns', () => {
  assert.deepEqual(parseRange('b5:d20'), { top: 5, left: 2, bottom: 20, right: 4 });
  assert.deepEqual(parseRange('$H$40:A1'), { top: 1, left: 1, bottom: 40, right: 8 });
  assert.deepEqual(parseRange('C3'), { top: 3, left: 3, bottom: 3, right: 3 });
  assert.equal(parseRange('A:C'), null);
  assert.equal(rangeName(parseRange('ab10:c2')), 'C2:AB10');
  assert.equal(rangeName(parseRange('ZZ1')), 'ZZ1:ZZ1');
  const [, , sheet] = workbookSheets(workbook);
  // Rows 2 and 7 and columns D, E and G are not in the table: row 3 is its second row, column F its fourth.
  assert.deepEqual(tableCells(parseRange('A1:H8'), sheet), { top: 0, bottom: 5, left: 0, right: 4 });
  assert.deepEqual(tableCells(parseRange('D2:F3'), sheet), { top: 1, bottom: 1, left: 3, right: 3 });
  assert.equal(tableCells(parseRange('D1:E9'), sheet), null);
  assert.deepEqual(tableCells(parseRange('B2:C3')), { top: 1, bottom: 2, left: 1, right: 2 });
});

/** The app's viewer as the engine sees it: writes `pdf` where it is told and answers with `reply`. */
function viewerWriting(pdfBytes, reply, calls = []) {
  return async (args) => {
    calls.push({ ...args, source: fs.readFileSync(args.input) });
    fs.writeFileSync(args.output, pdfBytes);
    return reply;
  };
}

test('Word and PowerPoint pages come from the viewer\'s PDF, with the stock page rules', { skip }, async (t) => {
  const calls = [];
  const docx = zip({ 'word/document.xml': '<w:pgSz w:w="12240" w:h="15840"/>', 'word/styles.xml': '<w:styles/>' });
  const { call } = await officeTools(t, {
    viewer: viewerWriting(doc, { pages: 5 }, calls),
    files: [['/home/dsh/report.docx', docx], ['/home/dsh/deck.pptx', Buffer.from('PK slides')]],
  });
  const value = await call('office_render', { input: '/home/dsh/report.docx', pages: [2, 4], dpi: 72 });
  assert.equal(value.pageCount, 5);
  assert.deepEqual(value.images.map(({ page }) => page), [2, 4]);
  assert.equal(value.dpi, 72);
  assert.equal(calls[0].kind, 'text');
  assert.deepEqual(calls[0].pageSize, { width: 612, height: 792 });
  assert.equal(calls[0].fontSize, 10);
  assert.match(calls[0].input, /document\.docx$/);
  assert.deepEqual(calls[0].source, docx);
  // The copy the viewer read is gone again.
  assert.equal(fs.existsSync(path.dirname(calls[0].input)), false);

  await call('office_render', { input: '/home/dsh/deck.pptx' });
  assert.equal(calls[1].kind, 'presentation');
  assert.equal(calls[1].pageSize, undefined);
  await assert.rejects(call('office_render', { input: '/home/dsh/deck.pptx', pages: [6] }),
    { message: /Selected page lies outside the 5-page document/ });
});

test('worksheets: names, hidden sheets and ranges are checked here, images labelled by sheet', { skip }, async (t) => {
  const calls = [];
  const { call } = await officeTools(t, {
    viewer: viewerWriting(pdf([{}, {}, {}]), { sheets: ['汇总', '明细'], pages: [{ sheet: '汇总' }, { sheet: '明细' }, { sheet: '明细' }] }, calls),
    files: [['/home/dsh/book.xlsx', workbook], ['/home/dsh/old.xls', Buffer.from('xls')]],
  });
  const all = await call('office_render', { input: '/home/dsh/book.xlsx', dpi: 72 });
  assert.equal(all.pageCount, 2);
  assert.deepEqual(all.images.map(({ sheet, range, page }) => [sheet, range, page]),
    [['汇总', undefined, undefined], ['明细', undefined, undefined], ['明细', undefined, undefined]]);
  assert.equal(calls[0].kind, 'spreadsheet');
  // The viewer is told the limits, so a worksheet over them comes back as several pages that each fit.
  assert.deepEqual(calls[0].tile, { dpi: 72, maxDimension: 8192, maxPixels: 8_388_608 });

  const part = await call('office_render', { input: '/home/dsh/book.xlsx', sheet: '明细', range: 'b1:$f$8' });
  assert.deepEqual(calls[1].cells, { top: 0, bottom: 5, left: 1, right: 3 });
  assert.equal(calls[1].sheet, '明细');
  assert.deepEqual(part.images.map(({ range }) => range), ['B1:F8', 'B1:F8', 'B1:F8']);

  await assert.rejects(call('office_render', { input: '/home/dsh/book.xlsx', sheet: '明' }), { message: /No worksheet is named "明"/ });
  await assert.rejects(call('office_render', { input: '/home/dsh/book.xlsx', sheet: 'Q&A' }), { message: /Worksheet "Q&A" is hidden/ });
  await assert.rejects(call('office_render', { input: '/home/dsh/book.xlsx', sheet: '明细', range: 'A1-B2' }), { message: /A1 rectangle/ });
  await assert.rejects(call('office_render', { input: '/home/dsh/book.xlsx', sheet: '明细', range: 'D1:E9' }), { message: /hidden/ });
  assert.equal(calls.length, 2);

  // An xls has no list to check against: the viewer's answer stands.
  await call('office_render', { input: '/home/dsh/old.xls', sheet: 'Sheet1', range: 'A1:B2' });
  assert.deepEqual(calls[2].cells, { top: 0, bottom: 1, left: 0, right: 1 });
});

test('one visible worksheet: the viewer shows no name, the workbook\'s list supplies it', { skip }, async (t) => {
  const single = zip({
    'xl/workbook.xml': '<workbook><sheets><sheet name="大表" r:id="rId1"/><sheet name="旧" state="veryHidden" r:id="rId2"/></sheets></workbook>',
  });
  const { call } = await officeTools(t, {
    viewer: viewerWriting(pdf([{}]), { sheets: [null], pages: [{}] }), files: [['/home/dsh/one.xlsx', single]],
  });
  const value = await call('office_render', { input: '/home/dsh/one.xlsx' });
  assert.equal(value.pageCount, 1);
  assert.deepEqual(value.images.map(({ sheet }) => sheet), ['大表']);
});

test('too many worksheet images is refused, as LibreOffice refuses a selection over the limit', { skip }, async () => {
  const kit = Object.assign(Object.create(IosOfficeKit.prototype), { tail: Promise.resolve(), addon, viewer: viewerWriting(pdf([{}, {}, {}]), { sheets: ['A'], pages: [{}, {}, {}] }) });
  await assert.rejects(kit.renderImages({ extension: 'xls', source: source(Buffer.from('xls')), ...limits, maxImages: 2 }),
    { code: 'output-too-large', message: /3 images, more than the 2/ });
});

test('the viewer\'s failures keep their kind: timeout, invalid document', { skip }, async (t) => {
  const failing = (message) => async () => { throw new Error(message); };
  const { call } = await officeTools(t, {
    viewer: failing('timeout: iOS paused the document viewer while the app was in the background.'),
    files: [['/home/dsh/report.docx', Buffer.from('PK')]],
  });
  await assert.rejects(call('office_render', { input: '/home/dsh/report.docx' }),
    { message: /cannot render "\/home\/dsh\/report.docx": iOS paused the document viewer while the app was in the background\.$/ });
  const kit = Object.assign(Object.create(IosOfficeKit.prototype), { tail: Promise.resolve(), addon, viewer: failing('invalid-document: iOS could not open the file.') });
  await assert.rejects(kit.renderImages({ extension: 'docx', source: source(Buffer.from('PK')), ...limits }), { code: 'invalid-document' });
  kit.viewer = failing('something odd');
  await assert.rejects(kit.renderImages({ extension: 'docx', source: source(Buffer.from('PK')), ...limits }),
    { code: 'failed', message: 'iOS could not draw the document: something odd' });
});

test('office_convert saves the viewer\'s PDF; other formats, OpenDocument and recalculation stay unavailable', { skip }, async (t) => {
  const { call, outputs } = await officeTools(t, {
    viewer: viewerWriting(doc, { pages: 5 }),
    files: [['/home/dsh/report.docx', Buffer.from('PK')], ['/home/dsh/notes.odt', Buffer.from('PK')], ['/home/dsh/book.xlsx', workbook]],
  });
  const value = await call('office_convert', { input: '/home/dsh/report.docx', format: 'pdf' });
  assert.equal(value.format, 'pdf');
  assert.equal(value.pageCount, 5);
  assert.equal(value.bytes, doc.byteLength);
  assert.ok(value.file.startsWith(outputs + path.sep) && value.file.endsWith(`${path.sep}report.pdf`));
  assert.deepEqual(fs.readFileSync(value.file), doc);

  await assert.rejects(call('office_convert', { input: '/home/dsh/report.docx', format: 'txt' }),
    { message: /convert only to pdf; converting to txt needs LibreOffice, which iOS does not have\. Tell the user/ });
  await assert.rejects(call('office_render', { input: '/home/dsh/notes.odt' }), { message: /OpenDocument files .* cannot be opened on iOS/ });
  await assert.rejects(call('office_recalculate', { input: '/home/dsh/book.xlsx', format: 'xlsx' }), { message: /cannot be recalculated on iOS/ });
});

test('converted files leave with their Session and after their retention', async (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'office-outputs-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const store = new OutputFiles(root);
  t.after(() => store.dispose());
  const kept = await store.save('session/a', '../a.pdf', Buffer.from('a'));
  assert.equal(path.basename(kept), 'a.pdf');
  assert.ok(kept.startsWith(root + path.sep));
  const other = await store.save('b', 'b.pdf', Buffer.from('b'));
  await store.release('session/a');
  assert.equal(fs.existsSync(kept), false);
  assert.equal(fs.existsSync(other), true);

  const brief = new OutputFiles(root, 10);
  t.after(() => brief.dispose());
  const expiring = await brief.save('c', 'c.pdf', Buffer.from('c'));
  for (let i = 0; i < 200 && fs.existsSync(expiring); i++) await new Promise((resolve) => setTimeout(resolve, 10));
  assert.equal(fs.existsSync(expiring), false);

  // Left by an earlier run: swept at the next start once older than the retention.
  const leftover = path.join(root, `session-${'0'.repeat(24)}`, '8c1a5a76-2f0b-4b84-9d5e-3f4c3b4f2a11');
  fs.mkdirSync(leftover, { recursive: true });
  const old = new Date(Date.now() - 60_000);
  fs.utimesSync(leftover, old, old);
  await new OutputFiles(root, 1000).sweep;
  assert.equal(fs.existsSync(leftover), false);
});
