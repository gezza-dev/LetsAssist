#!/usr/bin/env node
// Development-only exports from one SVG master; no runtime dependencies.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawnSync } = require('node:child_process');
const sharp = require('sharp');
const root = path.resolve(__dirname, '..');
const source = path.join(root, 'src/gui/assets/app-icon/letsassist.svg');
const out = path.resolve(process.argv.slice(2).find(arg => !arg.startsWith('--')) || path.join(root, 'artifacts/app-icon'));
const windowsSizes = [16, 20, 24, 32, 40, 48, 64, 72, 80, 96, 128, 160, 192, 256];
const macSlots = [16, 32, 128, 256, 512];
const sizes = [...new Set([...windowsSizes, ...macSlots.flatMap(n => [n, 2 * n])])].sort((a, b) => a - b);
const sha256 = data => crypto.createHash('sha256').update(data).digest('hex');

// Small ICO entries use the classic 32-bit DIB plus a 1-bit transparency mask.
// The 256-pixel entry uses PNG compression. Both carry full alpha transparency.
function dib(size, rgba) {
  const maskStride = Math.ceil(size / 32) * 4;
  const pixels = size * size * 4;
  const result = Buffer.alloc(40 + pixels + maskStride * size);
  result.writeUInt32LE(40, 0);
  result.writeInt32LE(size, 4);
  result.writeInt32LE(size * 2, 8);
  result.writeUInt16LE(1, 12);
  result.writeUInt16LE(32, 14);
  result.writeUInt32LE(pixels + maskStride * size, 20);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const src = (y * size + x) * 4;
      const dst = 40 + ((size - 1 - y) * size + x) * 4;
      result[dst] = rgba[src + 2];
      result[dst + 1] = rgba[src + 1];
      result[dst + 2] = rgba[src];
      result[dst + 3] = rgba[src + 3];
      if (rgba[src + 3] === 0) {
        result[40 + pixels + (size - 1 - y) * maskStride + (x >> 3)] |= 0x80 >> (x & 7);
      }
    }
  }
  return result;
}

async function preview(pngs) {
  const width = 1200;
  const height = 820;
  const displaySizes = [16, 24, 32, 48, 64, 128];
  const labels = displaySizes.map((n, i) => `<text x="${150 + i * 180}" y="505" text-anchor="middle">${n} px</text>`).join('');
  const board = Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}">
    <rect width="1200" height="820" fill="#f2f4f7"/>
    <g font-family="Arial, sans-serif" fill="#1f2937">
      <text x="600" y="56" text-anchor="middle" font-size="30" font-weight="bold">LetsAssist — vector master</text>
      <text x="600" y="460" text-anchor="middle" font-size="20">Native pixel sizes · light / dark background</text>
      <g font-size="17">${labels}</g>
    </g>
    <rect x="30" y="530" width="1140" height="130" rx="16" fill="#ffffff"/>
    <rect x="30" y="670" width="1140" height="130" rx="16" fill="#181c24"/>
  </svg>`);
  const images = [{ input: pngs.get(512), left: 420, top: 84 }];
  // Resizing the large sample is for presentation only. Every actual export
  // below was independently rasterized directly from the master SVG.
  images[0].input = await sharp(images[0].input).resize(360, 360).png().toBuffer();
  for (const [i, n] of displaySizes.entries()) {
    for (const y of [595, 735]) {
      images.push({ input: pngs.get(n), left: 150 + i * 180 - Math.floor(n / 2), top: y - Math.floor(n / 2) });
    }
  }
  await sharp(board).composite(images).png().toFile(path.join(out, 'Preview.png'));
  const cells = displaySizes.map(n => `<div class="sample"><span>${n} px</span><img src="PNG/letsassist-${n}.png" width="${n}" height="${n}" alt="LetsAssist ${n} px"></div>`).join('');
  fs.writeFileSync(path.join(out, 'Preview.html'), `<!doctype html><html lang="it"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>LetsAssist — icon sizes</title>
    <style>body{margin:32px;font:16px system-ui;color:#20252e;background:#eef1f5}h1{font-size:26px}section{display:flex;gap:12px;flex-wrap:wrap;padding:20px;border-radius:16px;margin:16px 0;background:white}.dark{background:#181c24;color:#f3f6fc}.sample{width:160px;height:170px;display:flex;flex-direction:column;align-items:center;gap:16px}span{font-size:14px}img{object-fit:contain;flex:none}.master{width:256px;height:256px}</style>
    <h1>LetsAssist — controllo delle icone</h1><img class="master" src="PNG/letsassist-512.png" alt="Icona LetsAssist">
    <p>Tenere lo zoom del browser al 100%. Le misure qui sotto sono pixel CSS; su Retina ogni pixel CSS può occupare più pixel fisici.</p>
    <section>${cells}</section><section class="dark">${cells}</section>
    <p>Le verifiche nel Dock/Finder e in Esplora file/barra delle applicazioni sui diversi computer restano da eseguire.</p></html>`);
}

(async () => {
  const svg = fs.readFileSync(source);
  fs.mkdirSync(path.join(out, 'PNG'), { recursive: true });
  fs.mkdirSync(path.join(out, 'Source'), { recursive: true });
  fs.mkdirSync(path.join(out, 'macOS', 'LetsAssist.iconset'), { recursive: true });
  fs.mkdirSync(path.join(out, 'Windows'), { recursive: true });
  fs.copyFileSync(source, path.join(out, 'Source', 'letsassist.svg'));
  const pngs = new Map();
  const raws = new Map();
  for (const n of sizes) {
    // Supersample the vector separately at each target size. Never upscale a
    // small bitmap or derive the smaller images from a generated raster master.
    const raster = sharp(svg, { density: 72 * n / 1024 * 4 }).resize(n, n).ensureAlpha();
    const raw = await raster.clone().raw().toBuffer();
    if (raw.length !== n * n * 4) throw new Error(`Unexpected pixels at ${n}`);
    const png = await raster.withMetadata({ density: 96 }).png({ compressionLevel: 9 }).toBuffer();
    pngs.set(n, png); raws.set(n, raw);
    fs.writeFileSync(path.join(out, 'PNG', `letsassist-${n}.png`), png);
  }
  for (const n of macSlots) {
    for (const scale of [1, 2]) {
      fs.writeFileSync(path.join(out, 'macOS', 'LetsAssist.iconset', `icon_${n}x${n}${scale === 2 ? '@2x' : ''}.png`), pngs.get(n * scale));
    }
  }
  if (process.platform === 'darwin') {
    const result = spawnSync('/usr/bin/iconutil', ['-c', 'icns', path.join(out, 'macOS', 'LetsAssist.iconset'), '-o', path.join(out, 'macOS', 'LetsAssist.icns')], { stdio: 'inherit' });
    if (result.status !== 0) throw new Error('iconutil failed');
  } else console.log('The iconset is ready; run iconutil on macOS to assemble ICNS.');
  const header = Buffer.alloc(6 + windowsSizes.length * 16);
  header.writeUInt16LE(1, 2); header.writeUInt16LE(windowsSizes.length, 4);
  const entries = [];
  let offset = header.length;
  for (const [index, n] of windowsSizes.entries()) {
    const image = n === 256 ? pngs.get(n) : dib(n, raws.get(n));
    const p = 6 + index * 16;
    header[p] = header[p + 1] = n === 256 ? 0 : n;
    header.writeUInt16LE(1, p + 4); header.writeUInt16LE(32, p + 6);
    header.writeUInt32LE(image.length, p + 8); header.writeUInt32LE(offset, p + 12);
    offset += image.length; entries.push(image);
  }
  fs.writeFileSync(path.join(out, 'Windows', 'LetsAssist.ico'), Buffer.concat([header, ...entries]));
  await preview(pngs);
  if (process.platform === 'darwin') {
    // Finder otherwise enlarges 16/32px image data to its thumbnail size.
    // A high-resolution file icon improves browsing without altering exports.
    const result = spawnSync('/usr/bin/swift', [
      path.join(__dirname, 'set-app-icon-file-previews.swift'),
      path.join(out, 'PNG', 'letsassist-1024.png'),
      ...sizes.map(n => path.join(out, 'PNG', `letsassist-${n}.png`))
    ], { stdio: 'inherit' });
    if (result.status !== 0) throw new Error('Finder file previews failed');
  }
  const manifest = {
    source: 'Source/letsassist.svg', source_sha256: sha256(svg),
    renderer: { sharp: sharp.versions.sharp, librsvg: sharp.versions.rsvg },
    png_sizes: sizes, windows_sizes: windowsSizes,
    macos_slots: macSlots.flatMap(n => [1, 2].map(scale => ({ points: n, scale, pixels: n * scale }))),
    physical_computer_legibility_tests: 'pending',
    finder_file_previews: process.platform === 'darwin' ? {
      type: 'macOS custom file icon metadata',
      source: 'PNG/letsassist-1024.png',
      png_pixels_unchanged: true,
      note: 'Finder previews do not assess small-raster legibility. Use Preview.png or native-size viewing. Preserve resource forks and FinderInfo when packaging.'
    } : null,
    files_sha256: {}
  };
  for (const file of [path.join(out, 'Windows/LetsAssist.ico'), path.join(out, 'macOS/LetsAssist.icns'), ...sizes.map(n => path.join(out, 'PNG', `letsassist-${n}.png`))]) {
    if (fs.existsSync(file)) manifest.files_sha256[path.relative(out, file)] = sha256(fs.readFileSync(file));
  }
  fs.writeFileSync(path.join(out, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
  if (process.argv.includes('--update-project-assets')) {
    const icns = path.join(out, 'macOS/LetsAssist.icns');
    if (!fs.existsSync(icns)) throw new Error('Update project assets on macOS to generate both native formats.');
    // Lazarus loads its application ICO beside the Windows project file.
    // Copy bytes, not the Finder-specific browsing metadata of exported PNGs.
    fs.writeFileSync(path.join(root, 'src/gui/LetsAssist.ico'), fs.readFileSync(path.join(out, 'Windows/LetsAssist.ico')));
    fs.writeFileSync(path.join(root, 'src/gui/assets/app-icon/LetsAssist.icns'), fs.readFileSync(icns));
    fs.writeFileSync(path.join(root, 'src/gui/assets/app-icon/native-icons.json'), JSON.stringify({
      source_sha256: manifest.source_sha256,
      files_sha256: {
        'src/gui/LetsAssist.ico': manifest.files_sha256['Windows/LetsAssist.ico'],
        'src/gui/assets/app-icon/LetsAssist.icns': manifest.files_sha256['macOS/LetsAssist.icns']
      }
    }, null, 2) + '\n');
  }
  console.log(`Generated SVG-based PNGs, ICNS/iconset, ICO and light/dark previews in ${out}`);
})().catch(error => { console.error(error); process.exitCode = 1; });
