// Runs wawk in the browser. The input textarea is stdin, stdout & stderr go to the output div.
// Files live in memory for one run, commands can't run
import load from './wawk.js';

const enc = new TextEncoder();
const $ = id => document.getElementById(id);

const concat = chunks => {
	const r = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0));
	let i = 0;
	for (const c of chunks) r.set(c, (i += c.length) - c.length);
	return r;
};

// runs src on stdin, both Uint8Arrays. Gives [fd, bytes] for each write to stdout or stderr, & the exit status
export async function run(src, stdin) {
	const out = [];
	// fd -> { data, pos } for reads, { name, chunks } for writes
	const files = new Map([[0, { data: stdin, pos: 0 }]]);
	// name -> bytes written to it, so a later read can get them
	const saved = new Map();
	let nfd = 3;
	const w = await load({
		write(fd, b) {
			if (fd <= 2) out.push([fd, b.slice()]);
			else files.get(fd)?.chunks.push(b.slice());
		},
		read(fd, b) {
			const f = files.get(fd);
			if (!f?.data) return -1;
			const n = Math.min(b.length, f.data.length - f.pos);
			b.set(f.data.subarray(f.pos, f.pos + n));
			f.pos += n;
			return n;
		},
		open(name, kind) {
			if (kind === 0) {
				if (name === '-' || name === '/dev/stdin') return 0;
				if (!saved.has(name)) return -1;
				files.set(nfd, { data: saved.get(name), pos: 0 });
			} else if (kind === 1 || kind === 2) {
				files.set(nfd, { name, chunks: kind === 2 && saved.has(name) ? [saved.get(name)] : [] });
				saved.set(name, new Uint8Array());
			} else return -1;
			return nfd++;
		},
		close(fd) {
			const f = files.get(fd);
			if (fd > 2 && f) {
				files.delete(fd);
				if (f.chunks) saved.set(f.name, concat(f.chunks));
			}
			return 0;
		},
		system: () => -1,
		env: () => new Uint8Array(),
	});
	let status = 2;
	if (w.parse(src)) {
		const code = w.compile();
		if (code) {
			w.link(code);
			status = w.run();
		}
	}
	return { out, status };
}

$('out').textContent = '';
$('run').onclick = async () => {
	const div = $('out');
	div.textContent = '';
	$('status').textContent = 'running';
	try {
		const { out, status } = await run(enc.encode($('code').value), enc.encode($('input').value));
		// join runs of the same fd so multibyte text split across writes decodes whole
		for (let i = 0; i < out.length; ) {
			const fd = out[i][0], run = [];
			while (i < out.length && out[i][0] === fd) run.push(out[i++][1]);
			const span = document.createElement('span');
			if (fd === 2) span.className = 'err';
			span.textContent = new TextDecoder().decode(concat(run));
			div.append(span);
		}
		$('status').textContent = 'exit ' + status;
	} catch (e) {
		div.append(Object.assign(document.createElement('span'), { className: 'err', textContent: String(e) }));
		$('status').textContent = '';
	}
};
