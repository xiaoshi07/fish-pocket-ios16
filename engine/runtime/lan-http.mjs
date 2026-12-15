// Plain-http connectors on the local network.
//
// ds-bot takes an added connector (an MCP server at an address) only over https, plain http
// only on this machine. On a desktop that machine is where people run their own servers; on a
// phone it is not: the server is on the computer at home, reached at its LAN address, and
// rarely has a certificate. So for an added connector the engine also accepts plain http to a
// private address. Its built-in connectors and OAuth sign-in stay https only, as ds-bot has them.
//
// ds-bot checks in two places: when the connector is added (connectors/index.js
// `connector-add`) and when its gateway forwards each call upstream (connectors/gateway.js).
// Both are rewritten as the module loads (installModuleRedirects in module-redirects.mjs), so
// the package on disk stays as published. A ds-bot that no longer has the line it expects is
// left as it is and logs once: the connector then still needs https, nothing breaks.
// test/lan-http.test.mjs fails for the pinned version until the patch is brought up to date.

/** Whether `url` is plain http to this machine or a private address on its network. */
export function lanHttp(url) {
  let parsed;
  try {
    parsed = new URL(String(url));
  } catch {
    return false;
  }
  if (parsed.protocol !== 'http:') return false;
  const host = parsed.hostname.replace(/^\[|\]$/g, '').toLowerCase();
  if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) return true;
  const v4 = host.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/);
  if (v4) {
    const [a, b] = [Number(v4[1]), Number(v4[2])];
    return a === 127 // loopback
      || a === 10
      || (a === 172 && b >= 16 && b <= 31)
      || (a === 192 && b === 168)
      || (a === 169 && b === 254) // link-local
      || (a === 100 && b >= 64 && b <= 127); // shared address space: Tailscale and the like
  }
  if (!host.includes(':')) return false;
  // IPv6: loopback, unique local (fc00::/7), link-local (fe80::/10).
  return host === '::1' || /^f[cd][0-9a-f]{0,2}:/.test(host) || /^fe[89ab][0-9a-f]?:/.test(host);
}

const HELPER = new URL(import.meta.url).href;
const IMPORT = `import { lanHttp as __iosLanHttp } from ${JSON.stringify(HELPER)};\n`;

/** The ds-bot files rewritten, by the end of their URL, with the exact text replaced in each. */
export const PATCHES = [
  {
    file: '/ds-bot/src/host/connectors/index.js',
    from: "insecure(url) && !/^http:\\/\\/(localhost|127\\.)/i.test(url)",
    to: 'insecure(url) && !__iosLanHttp(url)',
  },
  {
    file: '/ds-bot/src/host/connectors/gateway.js',
    from: "const loopbackHttp = url => /^http:\\/\\/(127\\.|localhost|::1)/i.test(String(url))",
    to: 'const loopbackHttp = url => __iosLanHttp(url)',
  },
];

const warned = new Set();

/** `source` of the module at `url`, patched if it is one of PATCHES; otherwise unchanged. */
export function patchSource(url, source, warn = (message) => console.warn(message)) {
  const patch = PATCHES.find((p) => url.endsWith(p.file));
  if (patch === undefined) return source;
  const text = typeof source === 'string' ? source : Buffer.from(source).toString('utf8');
  if (!text.includes(patch.from)) {
    if (!warned.has(patch.file)) {
      warned.add(patch.file);
      warn(`[lan-http] ${patch.file} has changed; local-network http connectors stay off`);
    }
    return source;
  }
  return IMPORT + text.replace(patch.from, patch.to);
}
