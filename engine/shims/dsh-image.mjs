// The dsh_image addon (native/image): ImageIO and CoreGraphics behind N-API,
// for the sharp stand-in (sharp.mjs) and the Office render stand-in
// (plugins/office-kit-ios). The app links it; engine tests on a Mac load the
// host build from scripts/build-image-addon.sh.
import { createRequire } from 'node:module';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const HOST_BUILD = fileURLToPath(new URL('../../vendor/image/dsh_image.node', import.meta.url));

let cached;

/**
 * The addon, or null when neither the linked binding nor a host build exists.
 * @returns `{ transform, pdfInfo, pdfPage }`.
 */
export function imageBinding() {
  if (cached !== undefined) return cached;
  try {
    cached = process._linkedBinding('dsh_image');
  } catch {
    const file = process.env.DSH_IMAGE_ADDON || HOST_BUILD;
    cached = fs.existsSync(file) ? createRequire(import.meta.url)(file) : null;
  }
  return cached;
}
