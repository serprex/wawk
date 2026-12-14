// Runs processes side by side, for bench.js & suite.js
import { spawn } from "node:child_process";
import fs from "node:fs";

// Runs cmd, resolves to { t: wall seconds, out: stdout then stderr, stdout, stderr, ok: exited with 0 }
// opts go to spawn, but for stdin, a file to read as input (none if not given),
// & timeout, seconds before it's killed (10 minutes if not given)
export function run(cmd, args, { stdin, timeout = 600, ...opts } = {}) {
	return new Promise(resolve => {
		const fd = stdin ? fs.openSync(stdin, "r") : "ignore";
		const t0 = process.hrtime.bigint();
		const p = spawn(cmd, args, { ...opts, stdio: [fd, "pipe", "pipe"] });
		let out = "", err = "", ended = false;
		p.stdout.setEncoding("utf8").on("data", d => out += d);
		p.stderr.setEncoding("utf8").on("data", d => err += d);
		const timer = setTimeout(() => p.kill(), timeout * 1000);
		const end = code => {
			if (ended) return;
			ended = true;
			clearTimeout(timer);
			if (stdin) fs.closeSync(fd);
			resolve({ t: Number(process.hrtime.bigint() - t0) / 1e9, out: out + err, stdout: out, stderr: err, ok: code === 0, code });
		};
		p.on("error", () => end(null));
		p.on("close", end);
	});
}

// Calls job on each item, at most j at once
// done gets each item's result in item order, as soon as it & all before it are finished
export async function pool(items, j, job, done) {
	const res = [], have = [];
	let next = 0, shown = 0;
	async function worker() {
		while (next < items.length) {
			const i = next++;
			res[i] = await job(items[i]);
			have[i] = true;
			for (; have[shown]; shown++) done(res[shown]);
		}
	}
	await Promise.all(Array.from({ length: Math.min(j, items.length) }, worker));
}
