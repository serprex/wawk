// wawk.js's host for node, with files, commands & the environment. write gets what goes to stdout & stderr.
// Commands run to the end when started, as node can only wait on them that way: a command read by
// getline runs when opened & its output is kept, one printed to gets all its input when closed
import fs from 'node:fs';
import os from 'node:os';
import { spawnSync } from 'node:child_process';
import { Fail } from './wawk.js';

export function nodehost(write = (fd, bytes) => fs.writeSync(fd, bytes)) {
	// commands by handle, numbered from 1<<20 to stay clear of fds.
	// { cmd, chunks } for output to one, { out, pos, status } for input from one
	const pipes = new Map();
	let npipe = 1 << 20;
	// runs cmd in sh with input, or our stdin, & writes its output. Gives its exit status
	const sh = (cmd, input) => {
		const r = spawnSync('/bin/sh', ['-c', cmd], {
			input,
			stdio: [input === undefined ? 'inherit' : 'pipe', 'pipe', 'inherit'],
			maxBuffer: Infinity,
		});
		if (r.error) return { out: Buffer.alloc(0), status: -1 };
		const status = r.status ?? 256 + (os.constants.signals[r.signal] ?? 0);
		return { out: r.stdout, status };
	};
	return {
		// a failed write, such as EPIPE or a full disk, is an error, so the exit status is 2
		write(fd, b) {
			const p = pipes.get(fd);
			try {
				if (p) p.chunks.push(b.slice());
				else if (fd <= 2) write(fd, b.slice());
				else fs.writeSync(fd, b);
			} catch (e) {
				try {
					fs.writeSync(2, `wawk: write error: ${e.code ?? e.message}\n`);
				} catch {}
				throw new Fail();
			}
		},
		read(fd, b) {
			const p = pipes.get(fd);
			if (p) {
				const n = Math.min(b.length, p.out.length - p.pos);
				b.set(p.out.subarray(p.pos, p.pos + n));
				p.pos += n;
				return n;
			}
			try {
				return fs.readSync(fd, b);
			} catch (e) {
				if (e.code === 'EOF') return 0;
				if (e.code === 'EAGAIN') return fs.readSync(fd, b);
				return -1;
			}
		},
		open(name, kind) {
			if (kind === 3) {
				pipes.set(npipe, { cmd: name, chunks: [] });
				return npipe++;
			}
			if (kind === 4) {
				const r = sh(name);
				pipes.set(npipe, { out: r.out, pos: 0, status: r.status });
				return npipe++;
			}
			if (kind === 0 && (name === '-' || name === '/dev/stdin')) return 0;
			try {
				return fs.openSync(name, ['r', 'w', 'a'][kind]);
			} catch {
				return -1;
			}
		},
		close(fd) {
			const p = pipes.get(fd);
			if (p) {
				pipes.delete(fd);
				if (!p.chunks) return p.status;
				const r = sh(p.cmd, Buffer.concat(p.chunks));
				if (r.out.length) write(1, r.out);
				return r.status;
			}
			if (fd > 2) fs.closeSync(fd);
			return 0;
		},
		system(cmd) {
			const r = sh(cmd);
			if (r.out.length) write(1, r.out);
			return r.status;
		},
		env: () => Buffer.from(Object.entries(process.env).map(([k, v]) => `${k}=${v}\0`).join('')),
	};
}
