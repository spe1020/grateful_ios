// Rebuilds web's kind 1 share content with web's own libs (gratefulday main 9f632fb,
// DayDetailDialog.tsx handleShareToNostr template copied verbatim).
import { getDailyWisdom, getWisdomForDate } from '@/lib/wisdom';
import { getAffirmationForDay } from '@/lib/gratitudeUtils';
import { splitNotes } from '@/lib/entryNotes';

function dayOfYear(date: Date): number {
  const start = new Date(date.getFullYear(), 0, 0);
  return Math.floor((date.getTime() - start.getTime()) / 86400000);
}
function build(dateString: string, trimmedText: string) {
  const [y, m, d] = dateString.split('-').map(Number);
  const date = new Date(y, m - 1, d, 12);
  const day = { dayOfYear: dayOfYear(date) };
  const year = date.getFullYear();
  const quote = getDailyWisdom(date);
  const wisdom = getWisdomForDate(date);
  const affirmation = getAffirmationForDay(day.dayOfYear, year);
  const dayEmojis = ["☀️", "🌿", "🌅", "🌞", "🌻", "⭐️"];
  const dayEmoji = dayEmojis[(day.dayOfYear - 1) % dayEmojis.length];
  const notesBlock = splitNotes(trimmedText).map((note) => `🙏 ${note}`).join('\n\n');
  const noteContent = `Day ${day.dayOfYear} ${dayEmoji}

✨ ${wisdom?.provenance?.wording === 'adaptation' ? quote.text : `"${quote.text}"`}
— ${wisdom?.provenance?.wording === 'adaptation' ? 'After ' : ''}${quote.author}

💫 "${affirmation}"

${notesBlock}

https://gratefulday.space`;
  return { dateString, dayOfYear: day.dayOfYear, wording: wisdom?.provenance?.wording ?? null, id: wisdom?.id, content: noteContent };
}
const mode = process.argv[2];
if (mode === 'scan') {
  const seen = new Set<string>();
  for (let t = Date.UTC(2026, 11, 1); t < Date.UTC(2027, 11, 31); t += 86400000) {
    const ds = new Date(t).toISOString().slice(0, 10);
    const r = build(ds, 'x');
    if (!seen.has(String(r.wording))) { seen.add(String(r.wording)); console.log(ds, r.wording, r.id, r.dayOfYear); }
  }
} else {
  const notes = 'First note, with "quotes" and a \\ backslash.\n  second line of it  \n\n \n\t\nSecond note ✨\r\n\r\nThird\tnote';
  for (const ds of process.argv.slice(3)) console.log(JSON.stringify(build(ds, notes)));
}
