#!/usr/bin/env node
// Parses each test/parse/*.awk & compares the tree (or error) with the .ast beside it.
// Runs each test/run/*.awk through main.js, with the .in beside it as input, & compares its output with the .out.
// --bless writes the .ast & .out files instead
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import load from '../wawk.js';
import { nodehost } from '../hostio.js';

const bless = process.argv.includes('--bless');
let fails = 0;
// compares got with file f, or writes it when blessing
const check = (name, f, got) => {
	if (bless) {
		fs.writeFileSync(f, got);
	} else if (!fs.existsSync(f)) {
		console.log(`${name}: no ${path.basename(f)}, run with --bless\n${got}`);
		fails++;
	} else if (fs.readFileSync(f, 'utf8') !== got) {
		console.log(`${name}: differs\n${got}`);
		fails++;
	}
};

const dir = new URL('../test/parse/', import.meta.url).pathname;
let out = [];
const w = await load(nodehost((fd, bytes) => out.push(Buffer.from(bytes))));
for (const f of fs.readdirSync(dir).filter(f => f.endsWith('.awk')).sort()) {
	out = [];
	if (w.parse(fs.readFileSync(path.join(dir, f)))) w.dump();
	check(f, path.join(dir, f.replace(/\.awk$/, '.ast')), Buffer.concat(out).toString());
}

const rundir = new URL('../test/run/', import.meta.url).pathname;
const main = new URL('../main.js', import.meta.url).pathname;
for (const f of fs.readdirSync(rundir).filter(f => f.endsWith('.awk')).sort()) {
	const base = path.join(rundir, f.replace(/\.awk$/, ''));
	const args = [main, '-f', base + '.awk'];
	if (fs.existsSync(base + '.in')) args.push(base + '.in');
	const r = spawnSync(process.execPath, args, { input: '', encoding: 'utf8' });
	check(f, base + '.out', r.stdout + r.stderr);
}
if (fails) process.exit(1);
