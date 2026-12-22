import test from 'node:test';
import assert from 'node:assert/strict';
import {
  buildGoogleCalendarUrl,
  calculateWeeklyAttendanceSummary,
  calculateWeeklyHomeworkSummary,
  cycleAttendanceStatus,
  cycleHomeworkStatus,
  isSafeHttpUrl,
  maskSurname,
  normalizeUrl,
  pickNextQuote,
  pickRandomStudent,
} from './portalLogic';
import type { PickerStudent, TrackedStudent, TurkishQuote } from '../types';

test('maskSurname masks surnames while preserving Turkish uppercase initials', () => {
  assert.equal(maskSurname('Ahmet', 'Kaya', true), 'Ahmet K***');
  assert.equal(maskSurname('Zeynep', 'işler', true), 'Zeynep İ***');
  assert.equal(maskSurname('Kerem', 'özkan', true), 'Kerem Ö***');
  assert.equal(maskSurname('Elif', 'Aydın', false), 'Elif Aydın');
  assert.equal(maskSurname('Defne', '', true), 'Defne');
});

test('isSafeHttpUrl and normalizeUrl block unsafe schemes', () => {
  assert.equal(isSafeHttpUrl('https://eba.gov.tr'), true);
  assert.equal(isSafeHttpUrl('http://example.com/oyun'), true);
  assert.equal(isSafeHttpUrl('javascript:alert(1)'), false);
  assert.equal(isSafeHttpUrl('data:text/html,<h1>x</h1>'), false);
  assert.equal(isSafeHttpUrl('not a url'), false);
  assert.equal(normalizeUrl('wordwall.net/tr/resource/123'), 'https://wordwall.net/tr/resource/123');
  assert.equal(normalizeUrl('javascript:void(0)'), '');
});

test('buildGoogleCalendarUrl creates a valid prefilled Google Calendar event link', () => {
  const url = buildGoogleCalendarUrl({
    title: 'Kesirler Çalışma Kağıdı',
    subject: 'Matematik',
    description: 'Sayfa 42-44 çözülecek.',
    dueDate: '2026-12-25',
    dueTime: '18:30',
  });
  const parsed = new URL(url);
  assert.equal(parsed.origin, 'https://calendar.google.com');
  assert.equal(parsed.pathname, '/calendar/render');
  assert.equal(parsed.searchParams.get('action'), 'TEMPLATE');
  assert.equal(parsed.searchParams.get('text'), '[Matematik] Kesirler Çalışma Kağıdı');
  assert.equal(parsed.searchParams.get('dates'), '20261225T183000/20261225T193000');
  assert.ok(parsed.searchParams.get('details')?.includes('Sayfa 42-44'));
});

test('pickRandomStudent prioritizes raised hands when onlyHandRaised is true', () => {
  const students: PickerStudent[] = [
    { id: '1', firstName: 'Ege', lastName: 'Kaya', studentNo: '101', handRaised: false, spokenCount: 0, lastPickedAt: null },
    { id: '2', firstName: 'Mira', lastName: 'Demir', studentNo: '102', handRaised: true, spokenCount: 0, lastPickedAt: null },
    { id: '3', firstName: 'Can', lastName: 'Yılmaz', studentNo: '103', handRaised: true, spokenCount: 0, lastPickedAt: null },
  ];

  const picked = pickRandomStudent(students, { onlyHandRaised: true, rng: () => 0 });
  assert.equal(picked?.id, '2');

  const noRepeat = pickRandomStudent(students, { onlyHandRaised: true, excludeIds: ['2'], rng: () => 0 });
  assert.equal(noRepeat?.id, '3');

  const noneRaised = students.map((s) => ({ ...s, handRaised: false }));
  assert.equal(pickRandomStudent(noneRaised, { onlyHandRaised: true, rng: () => 0.5 }), null);
  assert.equal(pickRandomStudent(noneRaised, { onlyHandRaised: false, rng: () => 0 })?.id, '1');
});

test('pickNextQuote avoids repeating the previous quote when alternatives exist', () => {
  const quotes: TurkishQuote[] = [
    { id: 'a', text: 'Söz 1', author: 'Yazar 1', work: 'Eser 1' },
    { id: 'b', text: 'Söz 2', author: 'Yazar 2', work: 'Eser 2' },
  ];
  assert.equal(pickNextQuote(quotes, 'a', () => 0).id, 'b');
  assert.equal(pickNextQuote(quotes, 'b', () => 0).id, 'a');
});

test('weekly attendance and homework summaries calculate accurate totals', () => {
  const students: TrackedStudent[] = [
    {
      id: 's1',
      firstName: 'Ahmet',
      lastName: 'Kaya',
      studentNo: '1',
      weeklyRecords: {
        '2026-W52': {
          attendance: { pzt: 'var', sal: 'var', car: 'yok', per: 'var', cum: 'izinli' },
          homework: 'yapildi',
          note: '',
        },
      },
    },
    {
      id: 's2',
      firstName: 'Zeynep',
      lastName: 'Yılmaz',
      studentNo: '2',
      weeklyRecords: {
        '2026-W52': {
          attendance: { pzt: 'var', sal: 'var', car: 'var', per: 'var', cum: 'var' },
          homework: 'eksik',
          note: '',
        },
      },
    },
  ];

  assert.deepEqual(calculateWeeklyAttendanceSummary(students, '2026-W52'), {
    var: 8,
    yok: 1,
    izinli: 1,
    rate: 80,
  });

  assert.deepEqual(calculateWeeklyHomeworkSummary(students, '2026-W52'), {
    yapildi: 1,
    eksik: 1,
    yapilmadi: 0,
    rate: 50,
  });

  assert.equal(cycleAttendanceStatus('var'), 'yok');
  assert.equal(cycleAttendanceStatus('yok'), 'izinli');
  assert.equal(cycleAttendanceStatus('izinli'), 'var');
  assert.equal(cycleHomeworkStatus('yapildi'), 'eksik');
  assert.equal(cycleHomeworkStatus('eksik'), 'yapilmadi');
  assert.equal(cycleHomeworkStatus('yapilmadi'), 'yapildi');
});
