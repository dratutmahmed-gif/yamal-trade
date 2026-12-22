const fs = require('fs');
const path = require('path');

const root = __dirname;
const source = fs.existsSync(path.join(root, 'TradePlus', 'index.html'))
  ? path.join(root, 'TradePlus')
  : root;
const output = path.join(root, 'dist');

if (!fs.existsSync(path.join(source, 'index.html'))) {
  console.error('Build failed: index.html was not found in the project root or ./TradePlus/.');
  process.exit(1);
}

fs.rmSync(output, { recursive: true, force: true });
fs.mkdirSync(output, { recursive: true });

for (const entry of fs.readdirSync(source, { withFileTypes: true })) {
  if (entry.name === 'dist' || entry.name === 'node_modules' || entry.name === '.git') continue;
  const from = path.join(source, entry.name);
  const to = path.join(output, entry.name);
  if (entry.isDirectory()) {
    fs.cpSync(from, to, { recursive: true });
  } else {
    fs.copyFileSync(from, to);
  }
}

console.log(`Trade+ static build complete: ${source} -> ${output}`);
