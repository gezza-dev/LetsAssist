#!/usr/bin/env node
// Development-only regeneration. The app reads these images from its .lfm;
// SVG files and Sharp are not runtime dependencies.
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const sharp = require('sharp');
const root = path.resolve(__dirname, '..');
const widths = [24, 36, 48, 72, 96, 144, 192];
// Preserve the indices referenced by the original Lazarus TToolButtons.
const icons = ['full-screen', 'file-transfer', 'control-actions', 'disconnect', 'display-settings'];
function resolution(width, rgba) {
  const bgra = Buffer.from(rgba);
  for (let i = 0; i < bgra.length; i += 4) {
    [bgra[i], bgra[i + 2]] = [bgra[i + 2], bgra[i]];
  }
  const compressed = zlib.deflateSync(bgra, { level: 9 });
  // Lazarus TImageList's Lz format: count, width, height, compressed size,
  // then contiguous TRGBAQuad (BGRA) data for each icon.
  const header = Buffer.alloc(22);
  header.write('Lz');
  header.writeUInt32LE(icons.length, 2);
  header.writeUInt32LE(width, 6);
  header.writeUInt32LE(width, 10);
  header.writeBigInt64LE(BigInt(compressed.length), 14);
  return Buffer.concat([header, compressed]);
}
function property(name, bytes) {
  const hex = bytes.toString('hex').toUpperCase();
  const lines = hex.match(/.{1,64}/g).map(line => '      ' + line).join('\n');
  return '    ' + name + ' = {\n' + lines + '\n    }';
}
(async () => {
  const images = [];
  for (const width of widths) {
    const rasters = [];
    for (const icon of icons) {
      const svg = fs.readFileSync(path.join(root, 'src/gui/assets/remote-toolbar', icon + '.svg'));
      const pixels = await sharp(svg, { density: 72 * width / 24 * 4 })
        .resize(width, width).ensureAlpha().raw().toBuffer();
      if (pixels.length !== width * width * 4) throw new Error('Unexpected image format');
      rasters.push(pixels);
    }
    images.push(resolution(width, Buffer.concat(rasters)));
  }
  const header = Buffer.alloc(6);
  header.write('Li');
  header.writeUInt32LE(images.length - 1, 2);
  const advanced = Buffer.concat([header, ...images.slice(1)]);
  const filename = path.join(root, 'src/gui/RemoteSessionForm.lfm');
  const source = fs.readFileSync(filename, 'utf8');
  const start = source.indexOf('  object ToolbarImages: TImageList');
  if (start < 0) throw new Error('Original ToolbarImages component missing');
  const before = source.slice(0, start);
  let component = source.slice(start);
  component = component.replace(/\n    BitmapAdv = \{[\s\S]*?\n    \}/, '');
  if (!/\n    Bitmap = \{[\s\S]*?\n    \}/.test(component)) throw new Error('Image data missing');
  component = component.replace(/    Bitmap = \{[\s\S]*?\n    \}/,
    property('Bitmap', images[0]) + '\n' + property('BitmapAdv', advanced));
  fs.writeFileSync(filename, before + component);
  console.log('Updated five toolbar icons at ' + widths.join('/') + ' physical pixels; logical size remains 24.');
})().catch(error => { console.error(error.message); process.exitCode = 1; });
