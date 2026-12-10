// Generates Tests/GratefulDayCoreTests/Fixtures/streak_samples.json from web's
// own streak code (P377).
//
// Run from an empty folder (Node 23+, which strips TypeScript types):
//   git -C <gratefulday> show 3970dde:src/lib/streakUtils.ts | grep -v '^import' > streakUtils.ts
//   git -C <gratefulday> show 3970dde:src/lib/gratitudeUtils.ts \
//     | awk '/^export function (formatDateString|isValidDateString)/,/^}/' >> streakUtils.ts
//   sed -i '' 's/events: NostrEvent\[\]/events: any[]/; s/): NostrEvent\[\]/): any[]/; s/Map<string, NostrEvent>/Map<string, any>/' streakUtils.ts
//   cp <this file> gen.ts && TZ=America/Chicago node gen.ts > streak_samples.json
// The output was identical with TZ=America/Santiago (midnight DST).
import { calculateStreaks, shouldShowMilestoneHint, getNextMilestone, pickCelebration } from './streakUtils.ts';
// Deterministic pseudo-random day sets around DST changes and month/year ends.
let seed = 42;
const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
const fmt = (y: number, m: number, d: number) => `${y}-${String(m).padStart(2,'0')}-${String(d).padStart(2,'0')}`;
const anchors = ['2026-03-08','2026-11-01','2026-04-05','2026-10-04','2026-12-31','2028-02-29','2027-01-01'];
const cases: any[] = [];
for (const anchor of anchors) {
  for (let k = 0; k < 20; k++) {
    const [y,m,d] = anchor.split('-').map(Number);
    const dates: string[] = [];
    for (let i = -40; i <= 3; i++) {
      const dt = new Date(y, m-1, d); dt.setDate(dt.getDate()+i);
      if (rnd() < 0.8) dates.push(fmt(dt.getFullYear(), dt.getMonth()+1, dt.getDate()));
    }
    if (k % 5 === 0) dates.push('2026-02-30', '2026-13-01', 'abc');
    const t = new Date(y, m-1, d); t.setDate(t.getDate() + (k % 3) - 1);
    const today = fmt(t.getFullYear(), t.getMonth()+1, t.getDate());
    cases.push({ today, dates, result: calculateStreaks(new Set(dates.filter(s => /^\d{4}-\d{2}-\d{2}$/.test(s) && (()=>{const [a,b,c]=s.split('-').map(Number);const x=new Date(a,b-1,c);return x.getFullYear()===a&&x.getMonth()===b-1&&x.getDate()===c;})())), today) });
  }
}
const hints = [...Array(401).keys()].map(n => ({ current: n, hint: shouldShowMilestoneHint(n), next: getNextMilestone(n) }));
const picks = [...Array(401).keys()].map(n => ({ current: n, pick: pickCelebration({ total: 10, current: n, isCelebrated: () => false }) }));
console.log(JSON.stringify({ source: 'gratefulday origin/main 3970dde src/lib/streakUtils.ts', cases, hints, picks }));
