import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const appDir = path.join(root, 'app');
const flutter = process.env.FLUTTER_BIN || 'flutter';
const flutterCmd = flutter.includes(' ') ? `"${flutter}"` : flutter;

execSync(
  `${flutterCmd} build web --release --no-web-resources-cdn --no-wasm-dry-run`,
  { cwd: appDir, stdio: 'inherit', shell: true },
);

const outWeb = path.join(root, 'web');
fs.rmSync(outWeb, { recursive: true, force: true });
fs.cpSync(path.join(appDir, 'build', 'web'), outWeb, { recursive: true });

// The app is served from a custom app:// protocol; a service worker is not
// available there and would only add noise. Strip its registration.
const bootstrap = path.join(outWeb, 'flutter_bootstrap.js');
if (fs.existsSync(bootstrap)) {
  let text = fs.readFileSync(bootstrap, 'utf8');
  text = text.replace(/serviceWorkerSettings:\s*\{[\s\S]*?\}/, '');
  fs.writeFileSync(bootstrap, text);
}
fs.rmSync(path.join(outWeb, 'flutter_service_worker.js'), { force: true });

console.log('web/ updated');
