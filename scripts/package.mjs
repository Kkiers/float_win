import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { packager } from '@electron/packager';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

if (!fs.existsSync(path.join(root, 'web', 'index.html'))) {
  console.error('web/ is missing. Run `npm run build:web` first.');
  process.exit(1);
}
if (!fs.existsSync(path.join(root, 'engine', 'models', 'ggml-tiny.bin'))) {
  console.error('engine/models/ggml-tiny.bin is missing.');
  process.exit(1);
}

const appPaths = await packager({
  dir: root,
  out: path.join(root, 'dist'),
  name: 'Float',
  executableName: 'Float',
  platform: 'win32',
  arch: 'x64',
  overwrite: true,
  asar: false,
  prune: true,
  icon: path.join(root, 'assets', 'icon.ico'),
  appVersion: '1.0.0',
  ignore: [
    /^\/app($|\/)/,
    /^\/server($|\/)/,
    /^\/scripts($|\/)/,
    /^\/downloads($|\/)/,
    /^\/dist($|\/)/,
    /^\/\.git($|\/)/,
    /^\/\.github($|\/)/,
    /^\/\.gitignore$/,
    /^\/README\.md$/,
    /^\/package-lock\.json$/,
  ],
  win32metadata: {
    CompanyName: 'Kkiers',
    FileDescription: 'Float for Windows',
    ProductName: 'Float',
    OriginalFilename: 'Float.exe',
  },
});

console.log('Packaged:');
for (const p of appPaths) console.log(' ', p);
