import assert from 'node:assert/strict';
import { test } from 'node:test';
import { normalizeTweet, toLine } from './normalize.mjs';

const user = (screen_name) => ({ user_results: { result: { legacy: { screen_name, name: screen_name.toUpperCase() } } } });
const tweet = (id, legacy, extra = {}) => ({
  rest_id: id,
  core: user('ada'),
  legacy: { created_at: 'Mon Dec 21 20:31:59 +0000 2026', full_text: '', ...legacy },
  ...extra,
});

test('expands links, strips media links and decodes entities', () => {
  const result = normalizeTweet(tweet('1', {
    full_text: 'a &amp; b &amp;lt; https://t.co/x https://t.co/pic',
    entities: { urls: [{ url: 'https://t.co/x', expanded_url: 'https://example.com/a', display_url: 'example.com/a' }] },
    extended_entities: { media: [{ type: 'photo', url: 'https://t.co/pic', media_url_https: 'https://pbs.twimg.com/a.jpg', original_info: { width: 10, height: 20 } }] },
  }));
  assert.equal(result.text, 'a & b &lt; https://example.com/a');
  assert.equal(result.media[0].height, 20);
  assert.equal(result.createdAt, 1797885119);
});

test('prefers the long-form note text and its own links', () => {
  const result = normalizeTweet(tweet('1', { full_text: 'short…' }, {
    note_tweet: { note_tweet_results: { result: { text: 'long https://t.co/n', entity_set: { urls: [{ url: 'https://t.co/n', expanded_url: 'https://note.dev' }] } } } },
  }));
  assert.equal(result.text, 'long https://note.dev');
  assert.deepEqual(result.links.map((l) => l.url), ['https://note.dev']);
});

test('quoted tweet is nested and its link removed', () => {
  const result = normalizeTweet(tweet('1', {
    full_text: 'look https://t.co/q',
    entities: { urls: [{ url: 'https://t.co/q', expanded_url: 'https://x.com/ada/status/2' }] },
  }, { quoted_status_result: { result: { tweet: tweet('2', { full_text: 'inner' }) } } }));
  assert.equal(result.text, 'look');
  assert.equal(result.quoted.text, 'inner');
  assert.deepEqual(result.links, []);
});

test('attaches card metadata to the matching link', () => {
  const result = normalizeTweet(tweet('1', {
    full_text: 'https://t.co/c',
    entities: { urls: [{ url: 'https://t.co/c', expanded_url: 'https://repo.dev' }] },
  }, { card: { rest_id: 'https://t.co/c', legacy: { binding_values: [{ key: 'title', value: { string_value: 'Repo' } }] } } }));
  assert.equal(result.links[0].title, 'Repo');
});

test('picks a playable bitrate and skips unavailable tweets', () => {
  const variant = (bitrate) => ({ content_type: 'video/mp4', bitrate, url: `https://v/${bitrate}` });
  const result = normalizeTweet(tweet('1', {
    extended_entities: { media: [{ type: 'video', url: 'u', media_url_https: 'p', video_info: { variants: [variant(10_000_000), variant(2_000_000), variant(500_000)] } }] },
  }));
  assert.equal(result.media[0].videoURL, 'https://v/2000000');
  assert.equal(normalizeTweet({ __typename: 'TweetTombstone' }), null);
});

test('unicode line separators cannot break a message in two', () => {
  const message = { text: 'a\u2028b\u2029c\u0085d' };
  assert.doesNotMatch(toLine(message).trimEnd(), /[\u0085\u2028\u2029]/);
  assert.deepEqual(JSON.parse(toLine(message)), message);
});
