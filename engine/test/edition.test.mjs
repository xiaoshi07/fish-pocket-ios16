// The mainland China edition lists only the model and image services in mainland China
// (app/DshIOS/Core/Edition.swift, app/DshIOS/Models/ImageGen.swift). The lists are the
// app's; these checks keep them true as pi-ai and dsh-image-gen move: each service is
// still there, at an address in mainland China.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const engine = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const app = path.join(engine, '../app/DshIOS');

/** `Edition.mainlandModelProviders`: pi-ai catalog ids. */
function mainlandModelProviders() {
  const swift = fs.readFileSync(path.join(app, 'Core/Edition.swift'), 'utf8');
  const block = /mainlandModelProviders: Set<String> = \[([^\]]*)\]/.exec(swift)?.[1];
  assert.ok(block, 'Edition.mainlandModelProviders not found');
  return [...block.matchAll(/"([^"]+)"/g)].map((match) => match[1]);
}

/** `ImageGenProvider.inMainlandEdition`: dsh-image-gen provider ids. */
function mainlandImageProviders() {
  const swift = fs.readFileSync(path.join(app, 'Models/ImageGen.swift'), 'utf8');
  const cases = Object.fromEntries([...swift.matchAll(/^\s*case (\w+)(?: = "([^"]+)")?$/gm)].map((match) => [match[1], match[2] ?? match[1]]));
  const block = /var inMainlandEdition: Bool \{ \[([^\]]*)\]/.exec(swift)?.[1];
  assert.ok(block, 'ImageGenProvider.inMainlandEdition not found');
  return [...block.matchAll(/\.(\w+)/g)].map((match) => cases[match[1]]);
}

const imagePlugin = () => fs.readFileSync(path.join(engine, 'node_modules/dsh-image-gen/lib/index.js'), 'utf8');

test('every mainland model provider is still in the pi-ai catalog, at a mainland address', async () => {
  const { builtinProviders, getBuiltinModels } = await import('@earendil-works/pi-ai/providers/all');
  const ids = new Set(builtinProviders().map((provider) => provider.id));
  // The last three are one endpoint for everyone, served from mainland China to users there.
  const mainland = /(^|\.)(deepseek\.com|minimaxi\.com|moonshot\.cn|bigmodel\.cn)$|cn-beijing|token-plan-cn\.|^api\.(kimi\.com|xiaomimimo\.com|ant-ling\.com)$/;
  const listed = mainlandModelProviders();
  assert.ok(listed.length > 0);
  for (const id of listed) {
    assert.ok(ids.has(id), `${id} left the pi-ai catalog: update Edition.mainlandModelProviders`);
    const host = new URL(getBuiltinModels(id)[0].baseUrl).host;
    assert.match(host, mainland, `${id} now serves from ${host}: check it is still in mainland China`);
  }
});

test('every image provider the mainland edition lists is still in dsh-image-gen', () => {
  const offered = /const IMAGE_PROVIDERS = \[([^\]]*)\]/.exec(imagePlugin())?.[1];
  assert.ok(offered, 'dsh-image-gen IMAGE_PROVIDERS not found');
  const listed = mainlandImageProviders();
  assert.ok(listed.length > 0);
  for (const provider of listed) {
    assert.ok(provider, 'an ImageGenProvider case in inMainlandEdition was not found');
    assert.ok(offered.includes(`"${provider}"`), `${provider} left dsh-image-gen`);
  }
});

test('every mainland image service still defaults to a mainland address', () => {
  const source = imagePlugin();
  // The others it lists reach only an address the user gives: OpenAI compatible channels and ComfyUI.
  const ownAddress = ['openai-compat', 'comfyui'];
  const defaults = {
    seedream: /DEFAULT_SEEDREAM_BASE_URL = "([^"]+)"/,
    dashscope: /DEFAULT_DASHSCOPE_ENDPOINT = "([^"]+)"/,
    zhipu: /DEFAULT_ZHIPU_BASE_URL = "([^"]+)"/,
  };
  const mainland = /(^|\.)(volces\.com|aliyuncs\.com|bigmodel\.cn)$/;
  for (const provider of mainlandImageProviders().filter((id) => !ownAddress.includes(id))) {
    assert.ok(defaults[provider], `${provider}: add where dsh-image-gen keeps its default address`);
    const url = defaults[provider].exec(source)?.[1];
    assert.ok(url, `${provider}: default address not found in dsh-image-gen`);
    assert.match(new URL(url).host, mainland, `${provider} now defaults to ${url}: check it is still in mainland China`);
  }
});
