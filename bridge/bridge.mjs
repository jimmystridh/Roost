// Streams bookmarks from bird as NDJSON: `login-ready` once the X login is read, then one page per line.
// Usage: node bridge.mjs <birdDir> [cursor]
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { normalizeTweet, toLine } from './normalize.mjs';

const [birdDir, startCursor] = process.argv.slice(2);
const PAGE_DELAY_MS = 350;

const emit = (message) =>
  new Promise((resolve) => process.stdout.write(toLine(message), resolve));

async function fail(code, message) {
  await emit({ type: 'error', code, message });
  process.exit(1);
}

const birdModule = (name) => import(pathToFileURL(join(birdDir, 'dist', 'lib', name)).href);

const isComplete = ({ cookies }) => cookies.authToken && cookies.ct0;

/** `cookieSource` is for bird 0.8, `allowChrome` and `allowFirefox` are for 0.1. */
async function readLogin(resolveCredentials) {
  const warnings = [];
  for (const browser of ['chrome', 'firefox', 'safari']) {
    try {
      const login = await resolveCredentials({
        cookieSource: browser,
        allowChrome: browser === 'chrome',
        allowFirefox: browser === 'firefox',
        chromeProfile: process.env.ROOST_CHROME_PROFILE || undefined,
      });
      if (isComplete(login)) return { cookies: login.cookies, warnings };
      warnings.push(...login.warnings);
    } catch (error) {
      warnings.push(error instanceof Error ? error.message : String(error));
    }
  }
  return { warnings };
}

if (!birdDir || !existsSync(join(birdDir, 'dist', 'lib', 'twitter-client-timelines.js'))) {
  await fail('bird-missing', `No built copy of bird found at ${birdDir}.`);
}

try {
  const [{ resolveCredentials }, { TwitterClientBase }, { withTimelines }] = await Promise.all([
    birdModule('cookies.js'),
    birdModule('twitter-client-base.js'),
    birdModule('twitter-client-timelines.js'),
  ]);

  const { cookies, warnings } = await readLogin(resolveCredentials);
  if (!cookies) {
    const denial = warnings.find((warning) => /EPERM|EACCES/.test(warning));
    if (denial) await fail('access-denied', denial);
    await fail('no-login', warnings[0] ?? 'No X login found in Chrome, Firefox or Safari.');
  }

  await emit({ type: 'login-ready' });

  const BookmarksClient = withTimelines(TwitterClientBase);
  const client = new BookmarksClient({ cookies, timeoutMs: 30_000 });

  let cursor = startCursor || undefined;
  do {
    const page = await client.getAllBookmarks({ includeRaw: true, maxPages: 1, cursor });
    if (!page.success) {
      const code = /HTTP 429/.test(page.error) ? 'rate-limited' : /HTTP 40[13]/.test(page.error) ? 'signed-out' : 'fetch-failed';
      await fail(code, page.error);
    }
    const bookmarks = page.tweets.map((tweet) => normalizeTweet(tweet._raw)).filter(Boolean);
    cursor = page.nextCursor;
    await emit({ type: 'page', bookmarks, nextCursor: cursor ?? null });
    if (cursor) await new Promise((resolve) => setTimeout(resolve, PAGE_DELAY_MS));
  } while (cursor);
} catch (error) {
  await fail('crashed', error instanceof Error ? error.message : String(error));
}
