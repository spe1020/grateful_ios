// Writes community_cases.json: signed events and what the website's own code
// does with them, so CommunityCore can be compared with it. Run it inside a
// gratefulday checkout (see README.md). Test keys only; nothing is published.
import { writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { finalizeEvent, getPublicKey, nip19 } from 'nostr-tools';
import { TAGGED_HASHTAGS, MAX_HASHTAGS, filterTaggedNotes } from '@/lib/taggedFeedUtils';
import { mergeFeedEvents } from '@/lib/communityFeedUtils';
import { CURATED_EMOJIS, aggregateReactions } from '@/lib/reactionUtils';
import { isNip10Reply, resolveThreadRoot } from '@/lib/nip10';
import { splitTrailingPunctuation } from '@/lib/mediaUtils';

const key = (name: string) => new Uint8Array(createHash('sha256').update(`grateful-day-ios-community-${name}`).digest());
const pub = (name: string) => getPublicKey(key(name));
const sign = (who: string, kind: number, created_at: number, tags: string[][], content: string) =>
  JSON.parse(JSON.stringify(finalizeEvent({ kind, created_at, tags, content }, key(who))));
const hex = (n: number) => n.toString(16).padStart(64, '0');
const t = (...tags: string[]) => tags.map((x) => ['t', x]);
const T = 1_797_000_000;

// Which notes get in. Every note carries one of the website's tags, because
// the website leaves that check to the relay.
const notes = [
  sign('a', 1, T + 1, t('grateful'), 'grateful for the sun'),
  sign('a', 1, T + 2, t('grateful'), ''),
  sign('a', 1, T + 3, t('grateful'), '   \n\t '),
  sign('a', 1, T + 4, t('blessed', ...Array.from({ length: MAX_HASHTAGS - 1 }, (_, i) => `x${i}`)), 'exactly the limit'),
  sign('a', 1, T + 5, t('blessed', ...Array.from({ length: MAX_HASHTAGS }, (_, i) => `x${i}`)), 'one over the limit'),
  sign('b', 1, T + 6, [...t('thankful'), ['e', hex(1)]], 'a tagged reply'),
  sign('b', 1, T + 7, [...t('grateful'), ['e', hex(1)]], ' '),
  ...TAGGED_HASHTAGS.map((tag, i) => sign('c', 1, T + 20 + i, t(tag), `tagged ${tag}`)),
];
const untaggedReply = sign('b', 1, T + 8, [['e', hex(1)]], 'an untagged reply');
const entry = sign('d', 36669, T + 10, [['d', '2026-12-11'], ['published_at', '1796968800'], ['day', '345']], 'A journal entry.');

// Threads.
const ROOT = notes[0].id;
const OTHER = hex(2);
const replyShapes: Record<string, string[][]> = {
  'root marker': [['e', ROOT, '', 'root', pub('a')]],
  'reply marker only': [['e', ROOT, '', 'reply', pub('a')]],
  'root and reply': [['e', ROOT, 'wss://r', 'root', pub('a')], ['e', OTHER, '', 'reply', pub('b')]],
  'mention only': [['e', ROOT, '', 'mention']],
  'mention beside another root': [['e', OTHER, '', 'root'], ['e', ROOT, '', 'mention']],
  'unmarked': [['e', ROOT]],
  'unmarked, two notes': [['e', ROOT], ['e', OTHER]],
  'unmarked with a key in the fourth place': [['e', ROOT, 'wss://r', 'f'.repeat(64)]],
  'no e tags': [['p', pub('a')]],
};
const replies = Object.entries(replyShapes).map(([name, tags], i) => {
  const event = sign('b', 1, T + 100 + i, tags, name);
  return { name, event, isReply: isNip10Reply(event, ROOT), root: resolveThreadRoot(event)?.id ?? null };
});

// Reactions to the first note.
const react = (who: string, content: string, i: number) => sign(who, 7, T + 200 + i, [['e', ROOT], ['p', pub('a')], ['k', '1']], content);
const reactions = [
  react('a', '🙏', 0), react('b', '🙏', 1), react('a', '🙏', 2), react('c', ' 🙏 ', 3), react('c', '✨', 4),
  react('d', '👍', 5), react('d', '😂', 6), react('e', '+', 7), react('f', '', 8), react('g', '-', 9),
  react('h', '❤', 10), react('i', '❤️', 11), react('j', ':custom:', 12), react('k', '🤗', 13),
];
const totals = aggregateReactions(reactions);

const urls = ['https://a.example/x.', 'https://a.example/x?!', 'https://a.example/x', 'https://a.example/(x)', 'https://a.example/x…', 'https://a.example/a.b,c;'];
const id = hex(7), pk = pub('a');
const references = [
  { written: nip19.npubEncode(pk), profile: pk },
  { written: nip19.nprofileEncode({ pubkey: pk, relays: ['wss://one.example', 'wss://two.example'] }), profile: pk },
  { written: nip19.noteEncode(id), event: id },
  { written: nip19.neventEncode({ id, relays: ['wss://one.example'], author: pk, kind: 1 }), event: id },
  { written: nip19.naddrEncode({ kind: 36669, pubkey: pk, identifier: '2026-12-11', relays: ['wss://one.example'] }), address: `36669:${pk}:2026-12-11` },
  { written: nip19.naddrEncode({ kind: 30023, pubkey: pk, identifier: '' }), address: `30023:${pk}:` },
];

writeFileSync(process.argv[2], JSON.stringify({
  _about: `Computed with the website's own code, gratefulday @ ${process.env.GD_WEB_COMMIT}. See scripts/fixtures/community.ts.`,
  websiteTags: TAGGED_HASHTAGS,
  maxHashtags: MAX_HASHTAGS,
  notes: [...notes, untaggedReply],
  included: filterTaggedNotes([...notes, untaggedReply]).map((e) => e.id),
  entry,
  merged: mergeFeedEvents([entry], [...notes, untaggedReply]).map((e) => e.id),
  replies,
  reactions,
  reactionEmoji: CURATED_EMOJIS,
  reactionCounts: CURATED_EMOJIS.map((e) => totals.counts[e]),
  otherReactions: totals.otherCount,
  punctuation: urls.map((raw) => ({ raw, ...splitTrailingPunctuation(raw) })),
  references,
}, null, 1) + '\n');
