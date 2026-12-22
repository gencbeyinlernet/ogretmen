import type {
  AttendanceStatus,
  DayKey,
  HomeworkItem,
  HomeworkStatus,
  PickerStudent,
  TrackedStudent,
  TurkishQuote,
} from '../types';

export const DAYS: { key: DayKey; label: string; short: string }[] = [
  { key: 'pzt', label: 'Pazartesi', short: 'Pzt' },
  { key: 'sal', label: 'Salı', short: 'Sal' },
  { key: 'car', label: 'Çarşamba', short: 'Çar' },
  { key: 'per', label: 'Perşembe', short: 'Per' },
  { key: 'cum', label: 'Cuma', short: 'Cum' },
];

export const DEFAULT_WEEKS: { key: string; label: string }[] = [
  { key: '2026-W50', label: '7 – 11 Aralık 2026' },
  { key: '2026-W51', label: '14 – 18 Aralık 2026' },
  { key: '2026-W52', label: '21 – 25 Aralık 2026' },
  { key: '2026-W53', label: '28 Aralık 2026 – 1 Ocak 2027' },
];

export const CURRENT_WEEK_KEY = '2026-W52';

export function maskSurname(firstName: string, lastName: string, mask = true): string {
  const cleanFirst = firstName.trim();
  const cleanLast = lastName.trim();
  if (!cleanLast) return cleanFirst;
  if (!mask) return `${cleanFirst} ${cleanLast}`;
  // Respect Turkish locale uppercase for initial letter (e.g., i -> İ, ı -> I)
  const initial = cleanLast[0].toLocaleUpperCase('tr-TR');
  return `${cleanFirst} ${initial}***`;
}

export function isSafeHttpUrl(raw: string): boolean {
  const trimmed = raw.trim();
  if (!trimmed) return false;
  try {
    const parsed = new URL(trimmed);
    return parsed.protocol === 'https:' || parsed.protocol === 'http:';
  } catch {
    return false;
  }
}

export function normalizeUrl(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return '';
  if (/^https?:\/\//i.test(trimmed)) return trimmed;
  if (/^[a-z][a-z0-9+.-]*:/i.test(trimmed)) return '';
  return `https://${trimmed}`;
}

function pad2(n: number): string {
  return String(n).padStart(2, '0');
}

function formatGoogleDate(year: number, month: number, day: number, hour: number, minute: number): string {
  // Format as floating local datetime (YYYYMMDDTHHMMSS) so Google Calendar adds it in the student's own timezone
  return `${year}${pad2(month)}${pad2(day)}T${pad2(hour)}${pad2(minute)}00`;
}

export function buildGoogleCalendarUrl(hw: Pick<HomeworkItem, 'title' | 'subject' | 'description' | 'dueDate' | 'dueTime'>): string {
  const dateParts = (hw.dueDate || '2026-12-25').split('-').map(Number);
  const timeParts = (hw.dueTime || '18:00').split(':').map(Number);
  const year = dateParts[0] || 2026;
  const month = dateParts[1] || 12;
  const day = dateParts[2] || 25;
  const hour = Number.isFinite(timeParts[0]) ? timeParts[0] : 18;
  const minute = Number.isFinite(timeParts[1]) ? timeParts[1] : 0;

  const endDate = new Date(Date.UTC(year, month - 1, day, hour, minute) + 60 * 60 * 1000);
  const startStr = formatGoogleDate(year, month, day, hour, minute);
  const endStr = formatGoogleDate(
    endDate.getUTCFullYear(),
    endDate.getUTCMonth() + 1,
    endDate.getUTCDate(),
    endDate.getUTCHours(),
    endDate.getUTCMinutes()
  );

  const text = `${hw.subject ? `[${hw.subject}] ` : ''}${hw.title}`;
  const details = `${hw.description || 'Haftalık ödev teslim hatırlatıcısı.'}\n\nBurak Turgut Öğretmen Portalı üzerinden eklendi.`;

  const params = new URLSearchParams({
    action: 'TEMPLATE',
    text,
    dates: `${startStr}/${endStr}`,
    details,
  });

  return `https://calendar.google.com/calendar/render?${params.toString()}`;
}

export function pickRandomStudent(
  students: PickerStudent[],
  options: { onlyHandRaised?: boolean; excludeIds?: string[]; rng?: () => number } = {}
): PickerStudent | null {
  const { onlyHandRaised = true, excludeIds = [], rng = Math.random } = options;
  if (students.length === 0) return null;

  const excludeSet = new Set(excludeIds);
  let pool = students.filter((s) => !excludeSet.has(s.id));
  if (pool.length === 0) {
    pool = [...students];
  }

  if (onlyHandRaised) {
    const raisedPool = pool.filter((s) => s.handRaised);
    if (raisedPool.length > 0) {
      pool = raisedPool;
    } else {
      return null;
    }
  }

  const index = Math.floor(rng() * pool.length);
  return pool[Math.min(index, pool.length - 1)] ?? null;
}

export function pickNextQuote(
  quotes: TurkishQuote[],
  previousId: string | null,
  rng: () => number = Math.random
): TurkishQuote {
  if (quotes.length === 0) {
    return {
      id: 'empty',
      text: 'Okumak, düşünmenin ve keşfetmenin en güzel başlangıcıdır.',
      author: 'Türk Atasözü',
      work: '',
    };
  }
  if (quotes.length === 1) return quotes[0];
  const candidates = previousId ? quotes.filter((q) => q.id !== previousId) : quotes;
  const list = candidates.length > 0 ? candidates : quotes;
  const index = Math.floor(rng() * list.length);
  return list[Math.min(index, list.length - 1)];
}

export interface AttendanceSummary {
  var: number;
  yok: number;
  izinli: number;
  rate: number;
}

export function calculateWeeklyAttendanceSummary(
  students: TrackedStudent[],
  weekKey: string
): AttendanceSummary {
  let present = 0;
  let absent = 0;
  let excused = 0;

  for (const s of students) {
    const record = s.weeklyRecords[weekKey];
    if (!record) {
      present += DAYS.length;
      continue;
    }
    for (const day of DAYS) {
      const status: AttendanceStatus = record.attendance[day.key] ?? 'var';
      if (status === 'var') present += 1;
      else if (status === 'yok') absent += 1;
      else excused += 1;
    }
  }

  const total = present + absent + excused;
  const rate = total > 0 ? Math.round((present / total) * 100) : 100;
  return { var: present, yok: absent, izinli: excused, rate };
}

export interface HomeworkSummary {
  yapildi: number;
  eksik: number;
  yapilmadi: number;
  rate: number;
}

export function calculateWeeklyHomeworkSummary(
  students: TrackedStudent[],
  weekKey: string
): HomeworkSummary {
  let done = 0;
  let partial = 0;
  let missing = 0;

  for (const s of students) {
    const status: HomeworkStatus = s.weeklyRecords[weekKey]?.homework ?? 'yapilmadi';
    if (status === 'yapildi') done += 1;
    else if (status === 'eksik') partial += 1;
    else missing += 1;
  }

  const total = done + partial + missing;
  const rate = total > 0 ? Math.round((done / total) * 100) : 0;
  return { yapildi: done, eksik: partial, yapilmadi: missing, rate };
}

export function cycleAttendanceStatus(current: AttendanceStatus): AttendanceStatus {
  if (current === 'var') return 'yok';
  if (current === 'yok') return 'izinli';
  return 'var';
}

export function cycleHomeworkStatus(current: HomeworkStatus): HomeworkStatus {
  if (current === 'yapildi') return 'eksik';
  if (current === 'eksik') return 'yapilmadi';
  return 'yapildi';
}

export function formatTurkishDate(isoDate: string): string {
  const parts = isoDate.split('-').map(Number);
  if (parts.length !== 3 || parts.some((n) => !Number.isFinite(n))) return isoDate;
  const date = new Date(parts[0], parts[1] - 1, parts[2]);
  return new Intl.DateTimeFormat('tr-TR', {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  }).format(date);
}
