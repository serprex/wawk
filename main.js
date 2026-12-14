#!/usr/bin/env node
// wawk [--ast] [--dump file.wasm] [-F fs] [-v var=value].. (-f progfile.. | 'program') [operand..]
// --ast prints the syntax tree instead of running, --dump writes the program's module to a file
import fs from 'node:fs';
import load from './wawk.js';

const usage = () => {
	console.error("usage: wawk [-F fs] [-v var=value] ['program' | -f progfile ...] [file ...]");
	process.exit(2);
};
const args = process.argv.slice(2);
let ast = false, dump = null, fs_ = null;
const vars = [], progs = [];
// an option's value is the rest of its arg, or the next arg
const optval = a => (a.length > 2 ? a.slice(2) : args.length ? args.shift() : usage());
while (args.length) {
	const a = args[0];
	if (a === '--') {
		args.shift();
		break;
	}
	if (a[0] !== '-' || a === '-') break;
	args.shift();
	if (a === '--ast') ast = true;
	else if (a === '--dump') dump = args.length ? args.shift() : usage();
	else if (a.startsWith('-F')) fs_ = optval(a);
	else if (a.startsWith('-v')) vars.push(optval(a));
	else if (a.startsWith('-f')) progs.push(fs.readFileSync(optval(a)));
	else usage();
}
let src;
if (progs.length) src = Buffer.concat(progs.flatMap((p, i) => (i ? [Buffer.from('\n'), p] : [p])));
else if (args.length) src = Buffer.from(args.shift());
else usage();

const w = await load();
if (!w.parse(src)) process.exit(2);
if (ast) {
	w.dump();
	process.exit(0);
}
const code = w.compile();
if (!code) process.exit(2);
if (dump) fs.writeFileSync(dump, code);
w.link(code);
if (fs_ !== null && !w.assign(Buffer.from('FS=' + fs_))) process.exit(2);
for (const v of vars) {
	if (!w.assign(Buffer.from(v))) {
		console.error(`wawk: -v wants var=value, got ${v}`);
		process.exit(2);
	}
}
for (const a of args) w.addarg(Buffer.from(a));
process.exitCode = w.run();
