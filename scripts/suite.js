#!/usr/bin/env node
// Runs outside awk test suites from bench/private (scripts/setup-bench.js) & prints what fails, then a count per suite.
//   goawk     onetrue-awk's t.* on test.data & p.* on test.countries, against GoAWK's output/
//   gawk      the gawk tests GoAWK keeps, with .in as stdin, against .ok
//   bugs      onetrue-awk's bugs-fixed/, with .in as an operand, against .ok or .ok2
//   T         onetrue-awk's testdir/T.* shell tests, each in its own copy of onetrue/, passing if
//             they print no BAD, failed, diff or awk error lines
// When the .ok is another awk's error message, the test checks that wawk fails with an error message
// (not a crash or "isn't supported yet") after printing what the .ok has before the error.
// scripts/suite.patch changes some tests first, see its notes.
// Each test is its own process, killed after 10 seconds.
//   scripts/suite.js                 every suite
//   scripts/suite.js gawk t.fun      only these, a suite or a test name
//   scripts/suite.js -v              also show what failures printed & what was wanted
//   scripts/suite.js -j 4            run 4 at once (default: a cpu each)
//   scripts/suite.js --awk gawk      run another awk instead of wawk, to see what it fails too
import { fileURLToPath } from "node:url";
import path from "node:path";
import fs from "node:fs";
import os from "node:os";
import { execFileSync, spawnSync } from "node:child_process";
import { run, pool } from "./pool.js";

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const src = path.join(root, "bench", "private");

const argv = process.argv.slice(2);
let verbose = false, jobs = os.availableParallelism(), awk = null;
const names = [];
for (let i = 0; i < argv.length; i++) {
	if (argv[i] === "-v") verbose = true;
	else if (argv[i] === "-j") jobs = +argv[++i];
	else if (argv[i] === "--awk") awk = argv[++i];
	else names.push(argv[i]);
}
const [cmd, pre] = awk ? [awk, []] : [process.execPath, [path.join(root, "main.js")]];

// tests run from a copy of bench/private with suite.patch applied, as it changes some tests
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "wawk-suite-"));
const priv = path.join(tmp, "private");
for (const d of ["goawk", "onetrue"])
	if (fs.existsSync(path.join(src, d))) fs.cpSync(path.join(src, d), path.join(priv, d), { recursive: true });
if (fs.existsSync(priv)) {
	const r = spawnSync("patch", ["-s", "-p1", "-d", priv, "-i", path.join(root, "scripts", "suite.patch")], { encoding: "utf8" });
	if (r.status !== 0) throw new Error("suite.patch didn't apply\n" + (r.stdout || "") + (r.stderr || r.error || ""));
}

const sorted = s => s.split("\n").sort().join("\n");
const read = f => fs.existsSync(f) ? fs.readFileSync(f, "utf8") : null;

// the error lines GoAWK & onetrue-awk write, so a .ok that has one wants an error
const errline = /^(parse error at |format error: |invalid regex |NF set to negative|\.\.\/a\.out: )/m;

// each test is { suite, name, cwd, args, stdin, want: [ok texts], sort, stderr: whether stderr counts }
// or for T.* { suite, name, sh: script }
const tests = [];
const goawk = path.join(priv, "goawk");
if (fs.existsSync(goawk)) {
	// p.48b & t.randk print rand() numbers, t.printf2 wants what onetrue-awk does where GoAWK's output differs
	const skip = new Set(["p.48b", "t.randk", "t.printf2"]);
	// these print `for (k in a)` in its order
	const sort = new Set(["p.43", "t.in1", "t.in2", "t.intest2"]);
	for (const f of fs.readdirSync(goawk).filter(f => /^[tp]\./.test(f)).sort()) {
		if (skip.has(f) || f === "p.table") continue;
		tests.push({ suite: "goawk", name: f, cwd: goawk,
			args: ["-f", f, f[0] === "t" ? "test.data" : "test.countries"],
			want: [read(path.join(goawk, "output", f))], sort: sort.has(f), nul: true });
	}
	const gawk = path.join(goawk, "gawk");
	// GoAWK skips hex2, rscompat, rsstart2 & strtod as it differs from gawk on purpose,
	// & rand prints gawk's rand() numbers
	const gskip = new Set(["hex2", "rscompat", "rsstart2", "strtod", "rand"]);
	const gsort = new Set(["arryref2", "delargv", "delarpm2", "forref"]);
	for (const f of fs.readdirSync(gawk).filter(f => f.endsWith(".awk")).sort()) {
		const n = f.slice(0, -4);
		if (gskip.has(n)) continue;
		const stdin = path.join(gawk, n + ".in");
		tests.push({ suite: "gawk", name: n, cwd: gawk, args: ["-f", f],
			stdin: fs.existsSync(stdin) ? stdin : null,
			want: [read(path.join(gawk, n + ".ok"))], sort: gsort.has(n), stderr: true });
	}
}
const bugs = path.join(priv, "onetrue", "bugs-fixed");
if (fs.existsSync(bugs)) {
	for (const f of fs.readdirSync(bugs).filter(f => f.endsWith(".awk")).sort()) {
		const n = f.slice(0, -4);
		const args = ["-f", f];
		if (fs.existsSync(path.join(bugs, n + ".in"))) args.push(n + ".in");
		tests.push({ suite: "bugs", name: n, cwd: bugs, args,
			want: [read(path.join(bugs, n + ".ok")), read(path.join(bugs, n + ".ok2"))].filter(s => s !== null),
			stderr: true });
	}
}
const testdir = path.join(priv, "onetrue", "testdir");
if (fs.existsSync(testdir)) {
	for (const f of fs.readdirSync(testdir).filter(f => /^T\./.test(f)).sort())
		tests.push({ suite: "T", name: f, sh: f });
}
if (!tests.length) {
	fs.rmSync(tmp, { recursive: true, force: true });
	console.error("no suites in bench/private, run scripts/setup-bench.js");
	process.exit(1);
}

const todo = tests.filter(t => !names.length || names.includes(t.suite) || names.includes(t.name));

// T.* tests run ../a.out & ./echo, & write files next to themselves, so each gets a copy of onetrue/
// with a.out as a script that runs the awk under test
if (todo.some(t => t.sh))
	execFileSync("cc", ["-o", path.join(tmp, "echo"), path.join(testdir, "echo.c")]);
const q = s => "'" + s.replaceAll("'", "'\\''") + "'";
async function shtest(t) {
	const top = path.join(tmp, t.name), dir = path.join(top, "testdir");
	fs.cpSync(testdir, dir, { recursive: true });
	fs.copyFileSync(path.join(tmp, "echo"), path.join(dir, "echo"));
	fs.chmodSync(path.join(dir, "echo"), 0o755);
	fs.writeFileSync(path.join(top, "a.out"), `#!/bin/sh\nexec ${[cmd, ...pre].map(q).join(" ")} "$@"\n`, { mode: 0o755 });
	const r = await run("sh", [t.sh], { cwd: dir, timeout: 300, env: { ...process.env, awk: "../a.out" } });
	fs.rmSync(top, { recursive: true, force: true });
	// diff prints lines like 3c3, < a, > b & ---, cmp prints "differ".
	// Some tests print nothing when the awk fails, so its error messages count as failures too
	const bad = r.out.split("\n").filter(l =>
		/bad|fail|differ|^[<>] |^---$|^\d+(,\d+)?[acd]\d|^(wawk|gawk|awk|\.\.\/a\.out):|Error\b/i.test(l));
	return { t, r, got: bad.join("\n") + "\n", pass: r.code !== null && !bad.length };
}

const count = {};
await pool(todo, jobs, async t => {
	if (t.sh) return shtest(t);
	const r = await run(cmd, [...pre, ...t.args], { cwd: t.cwd, stdin: t.stdin, timeout: 10 });
	const err = t.want.find(w => errline.test(w));
	if (err !== undefined) {
		// what's wanted is the stdout before the error, & a failing exit with an error message
		const before = err.slice(0, err.search(errline));
		const msg = r.stderr && !/isn't supported yet|RuntimeError/.test(r.stderr);
		return { t, r, got: r.out, pass: r.code > 0 && msg && r.stdout === before };
	}
	let got = t.stderr ? r.out : r.stdout;
	// GoAWK's outputs write NUL bytes as <00>
	if (t.nul) got = got.replaceAll("\0", "<00>");
	const norm = t.sort ? sorted : s => s;
	return { t, r, got, pass: t.want.some(w => norm(w) === norm(got)) };
}, ({ t, r, got, pass }) => {
	const c = count[t.suite] ??= { pass: 0, all: 0 };
	c.all++;
	if (pass) {
		c.pass++;
		return;
	}
	const why = r.code === null ? "killed" : r.ok || t.stderr ? "differs" : `exit ${r.code}`;
	console.log(`${t.suite}/${t.name}: ${why}`);
	if (verbose) {
		if (t.sh) console.log(`--- failures\n${got}`);
		else console.log(`--- got\n${got}--- want\n${t.want[0] ?? "(no .ok)\n"}${t.stderr ? "" : r.stderr}`);
	}
});
fs.rmSync(tmp, { recursive: true, force: true });
for (const [s, c] of Object.entries(count)) console.log(`${s}: ${c.pass}/${c.all} pass`);
