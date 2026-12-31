// Counts what is downloaded from the package repositories, then sends the package manager on
// to the file itself on GitHub Pages, which keeps no counts of its own.
//
// It stores totals only: a day, a format, a package, a version, an architecture and a number.
// No address, user agent or anything else about who asked is stored or logged.
//
// The site says what counts: its counted.json, which scripts/make-repos.sh writes, lists the
// one file each install fetches. Nothing else a stranger asks for can add a row.

/** What a package manager fetches to see whether there's anything new. */
const CHECKS = {
  '/apt/dists/stable/InRelease': ['apt', ''],
  '/rpm/x86_64/repodata/repomd.xml': ['dnf', 'x86_64'],
  '/rpm/aarch64/repodata/repomd.xml': ['dnf', 'aarch64'],
  '/arch/x86_64/kombuchelada.db': ['pacman', 'x86_64'],
  '/arch/aarch64/kombuchelada.db': ['pacman', 'aarch64'],
  '/flatpak/repo/summary.idx': ['flatpak', ''],
};
const MAY_BE_LISTED = /\.(deb|rpm|pkg\.tar\.zst|commitmeta)$/;

/** The site's list, as last read. A path means the same for good, so only an unknown one needs a newer list. */
let files = {};

async function listed(path, origin) {
  if (!Object.hasOwn(files, path)) {
    const answer = await fetch(`${origin}/counted.json`);
    if (!answer.ok) throw new Error(`counted.json: ${answer.status}`);
    files = await answer.json();
  }
  return Object.hasOwn(files, path) ? files[path] : undefined;
}

async function count(pathname, env) {
  const path = decodeURIComponent(pathname);
  let row;
  if (Object.hasOwn(CHECKS, path)) {
    const [format, arch] = CHECKS[path];
    row = ['check', format, '', '', arch];
  } else if (MAY_BE_LISTED.test(path)) {
    const file = await listed(path, env.ORIGIN);
    if (file) row = ['download', file.format, file.package, file.version, file.arch];
  }
  if (!row) return;
  const day = new Date().toISOString().slice(0, 10);
  await env.DB.prepare(
    `INSERT INTO counts (day, kind, format, package, version, arch, count) VALUES (?, ?, ?, ?, ?, ?, 1)
     ON CONFLICT DO UPDATE SET count = count + 1`,
  ).bind(day, ...row).run();
}

/** A download that is resumed was counted when it began. */
const begins = (request) => {
  const range = request.headers.get('Range');
  return request.method === 'GET' && (!range || /^bytes=0-/.test(range));
};

async function sameText(a, b) {
  const digest = (text) => crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return crypto.subtle.timingSafeEqual(await digest(a), await digest(b));
}

/** Every total, for whoever has the token. */
async function counts(request, env) {
  const asked = request.headers.get('Authorization') ?? '';
  if (!env.COUNTS_TOKEN || !(await sameText(asked, `Bearer ${env.COUNTS_TOKEN}`))) {
    return new Response('Not allowed\n', { status: 401 });
  }
  const { results } = await env.DB.prepare('SELECT * FROM counts ORDER BY day, kind, format, package, version, arch').all();
  return Response.json({ rows: results }, { headers: { 'Cache-Control': 'no-store' } });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.pathname === '/counts') return counts(request, env);
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return new Response('Not allowed\n', { status: 405, headers: { Allow: 'GET, HEAD' } });
    }
    // After the answer, so a count that fails or is slow never holds up an install.
    if (begins(request)) ctx.waitUntil(count(url.pathname, env).catch((error) => console.error('not counted:', error.message)));
    return new Response(null, {
      status: 302,
      headers: { Location: env.ORIGIN + url.pathname + url.search, 'Cache-Control': 'no-store' },
    });
  },
};
