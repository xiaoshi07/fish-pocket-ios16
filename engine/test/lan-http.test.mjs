import test from 'node:test';
import assert from 'node:assert/strict';
import dns from 'node:dns/promises';
import fs from 'node:fs';
import http from 'node:http';
import { installModuleRedirects } from '../runtime/module-redirects.mjs';
import { PATCHES, lanHttp, patchSource } from '../runtime/lan-http.mjs';

test('plain http is taken only to this machine and private addresses', () => {
  for (const url of [
    'http://localhost:3000/mcp', 'http://127.0.0.1:8080', 'http://nas.localhost/mcp', 'http://nas.local:9000/mcp',
    'http://10.0.0.5/mcp', 'http://172.16.0.1', 'http://172.31.255.255', 'http://192.168.1.20:3000/mcp',
    'http://169.254.10.1', 'http://100.64.0.1', 'http://100.127.1.1', 'http://[::1]:3000', 'http://[fd12:3456::1]/mcp',
    'http://[fe80::1]/mcp',
  ]) assert.equal(lanHttp(url), true, url);
  for (const url of [
    'https://192.168.1.20/mcp', 'http://example.com/mcp', 'http://10.evil.example/mcp', 'http://localhost.evil.example',
    'http://192.168.1.20.example.com', 'http://172.32.0.1', 'http://100.128.0.1', 'http://8.8.8.8', 'http://[2001:db8::1]/mcp',
    'ftp://192.168.1.20', 'not a url', undefined,
  ]) assert.equal(lanHttp(url), false, String(url));
});

test("the pinned ds-bot still has every line the patch replaces", () => {
  for (const patch of PATCHES) {
    const file = new URL(`../node_modules${patch.file}`, import.meta.url);
    const text = fs.readFileSync(file, 'utf8');
    assert.ok(text.includes(patch.from), `${patch.file} changed: bring runtime/lan-http.mjs up to date`);
    const patched = patchSource(file.href, text);
    assert.ok(patched.includes(patch.to) && !patched.includes(patch.from));
  }
});

test('a ds-bot that changed is left as it is, with one warning', () => {
  const warnings = [];
  const source = 'export const other = 1\n';
  const url = 'file:///x/node_modules/ds-bot/src/host/connectors/index.js';
  assert.equal(patchSource(url, source, (m) => warnings.push(m)), source);
  assert.equal(patchSource(url, source, (m) => warnings.push(m)), source);
  assert.equal(warnings.length, 1);
  assert.equal(patchSource('file:///x/other.js', 'x'), 'x');
});

test("ds-bot's connector gateway forwards to a plain-http server on the local network", async (t) => {
  // nas.localhost stands for a LAN name: ds-bot itself only lets plain http through to
  // localhost and 127.x, and it resolves to this machine without a network.
  const address = await dns.lookup('nas.localhost').catch(() => undefined);
  if (address === undefined) return t.skip('nas.localhost does not resolve here');
  installModuleRedirects();
  const upstream = http.createServer((req, res) => {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ jsonrpc: '2.0', id: 1, result: { reached: true } }));
  });
  await new Promise((resolve) => upstream.listen(0, address.address, resolve));
  const { createGateway } = await import('ds-bot/src/host/connectors/gateway.js').catch(() =>
    import(new URL('../node_modules/ds-bot/src/host/connectors/gateway.js', import.meta.url).href));
  const gateway = createGateway({
    credential: () => ({ url: `http://nas.localhost:${upstream.address().port}/mcp`, headers: {} }),
    readOnly: () => false,
  });
  await gateway.listen();
  try {
    const response = await fetch(gateway.urlFor('home'), {
      method: 'POST',
      headers: { ...gateway.headers(), 'content-type': 'application/json', accept: 'application/json' },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'ping' }),
    });
    const body = await response.text();
    assert.equal(response.status, 200, body);
    assert.match(body, /"reached":true/);
  } finally {
    await gateway.close();
    upstream.close();
  }
});
