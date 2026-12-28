const ENTITIES = { '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'" };
const MAX_PLAYBACK_BITRATE = 2_500_000;

const decodeEntities = (text) => text.replace(/&(?:amp|lt|gt|quot|#39);/g, (match) => ENTITIES[match]);

const unwrap = (result) => result?.tweet ?? result;

function pickVideo(variants = []) {
  const mp4 = variants
    .filter((v) => v.content_type === 'video/mp4' && v.url)
    .sort((a, b) => (b.bitrate ?? 0) - (a.bitrate ?? 0));
  return (mp4.find((v) => (v.bitrate ?? 0) <= MAX_PLAYBACK_BITRATE) ?? mp4.at(-1))?.url;
}

function normalizeMedia(item) {
  const size = item.original_info ?? { width: item.sizes?.large?.w, height: item.sizes?.large?.h };
  return {
    kind: item.type === 'photo' ? 'photo' : item.type === 'animated_gif' ? 'gif' : 'video',
    url: item.media_url_https,
    width: size.width || 16,
    height: size.height || 9,
    videoURL: pickVideo(item.video_info?.variants),
    durationMs: item.video_info?.duration_millis,
    alt: item.ext_alt_text,
  };
}

function cardValues(card) {
  const bindings = card?.legacy?.binding_values;
  if (!Array.isArray(bindings)) return {};
  return Object.fromEntries(
    bindings.map(({ key, value }) => [key, value?.string_value ?? value?.image_value?.url]),
  );
}

function normalizeLinks(entities, card, quotedId) {
  const values = cardValues(card);
  const cardURL = values.card_url ?? card?.rest_id;
  const seen = new Set();
  return entities.flatMap((entity) => {
    const url = entity.expanded_url;
    if (!url || seen.has(url) || (quotedId && url.includes(`/status/${quotedId}`))) return [];
    seen.add(url);
    const link = { url, display: entity.display_url ?? url };
    if (entity.url !== cardURL) return [link];
    return [
      {
        ...link,
        title: values.title,
        summary: values.description,
        imageURL: values.thumbnail_image_large ?? values.thumbnail_image,
      },
    ];
  });
}

/** One message per line. Unicode separators are legal in JSON but would split the line for the reader. */
export const toLine = (message) =>
  `${JSON.stringify(message).replace(/[\u0085\u2028\u2029]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`)}\n`;

export function normalizeTweet(input, depth = 1) {
  const raw = unwrap(input);
  const user = raw?.core?.user_results?.result;
  const username = user?.legacy?.screen_name ?? user?.core?.screen_name;
  if (!raw?.rest_id || !username) return null;

  const legacy = raw.legacy ?? {};
  const note = raw.note_tweet?.note_tweet_results?.result;
  const article = raw.article?.article_results?.result;
  const media = legacy.extended_entities?.media ?? legacy.entities?.media ?? [];
  const urlEntities = [...(legacy.entities?.urls ?? []), ...(note?.entity_set?.urls ?? [])];
  const quoted = depth > 0 ? normalizeTweet(raw.quoted_status_result?.result, depth - 1) : null;

  let text = decodeEntities(note?.text ?? legacy.full_text ?? '');
  for (const item of media) text = text.replaceAll(item.url, '');
  for (const entity of urlEntities) {
    const pointsAtQuote = quoted && entity.expanded_url?.includes(`/status/${quoted.id}`);
    text = text.replaceAll(entity.url, pointsAtQuote ? '' : (entity.expanded_url ?? entity.url));
  }
  if (article?.title) text = [article.title, article.plain_text ?? article.preview_text].filter(Boolean).join('\n\n');

  return {
    id: raw.rest_id,
    text: text.trim(),
    createdAt: Math.floor(Date.parse(legacy.created_at) / 1000) || 0,
    author: {
      username,
      name: user.legacy?.name ?? user.core?.name ?? username,
      avatarURL: user.legacy?.profile_image_url_https ?? user.avatar?.image_url,
    },
    likes: legacy.favorite_count ?? 0,
    media: media.filter((m) => m.media_url_https).map(normalizeMedia),
    links: normalizeLinks(urlEntities, raw.card, quoted?.id),
    ...(quoted ? { quoted } : {}),
  };
}
