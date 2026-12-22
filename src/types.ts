export type AttendanceStatus = 'var' | 'yok' | 'izinli';
export type HomeworkStatus = 'yapildi' | 'eksik' | 'yapilmadi';

export type DayKey = 'pzt' | 'sal' | 'car' | 'per' | 'cum';

export interface StudentWeekRecord {
  attendance: Record<DayKey, AttendanceStatus>;
  homework: HomeworkStatus;
  note: string;
}

export interface TrackedStudent {
  id: string;
  firstName: string;
  lastName: string;
  displayName?: string;
  studentNo: string;
  weeklyRecords: Record<string, StudentWeekRecord>;
}

export interface PickerStudent {
  id: string;
  firstName: string;
  lastName: string;
  displayName?: string;
  studentNo: string;
  handRaised: boolean;
  spokenCount: number;
  lastPickedAt: string | null;
}

export interface PortalGame {
  id: string;
  name: string;
  url: string;
  description: string;
  createdAt: string;
}

export interface HomeworkItem {
  id: string;
  title: string;
  subject: string;
  description: string;
  dueDate: string; // YYYY-MM-DD
  dueTime: string; // HH:mm
  weekKey: string;
  createdAt: string;
}

export interface LessonPlanAttachment {
  originalName: string;
  storedName: string;
  mimeType: string;
  size: number;
}

export interface LessonPlanItem {
  id: string;
  weekKey: string;
  subject: string;
  title: string;
  objectives: string;
  content: string;
  attachment: LessonPlanAttachment | null;
  createdAt: string;
}

export type ResourceKind = 'mesaj' | 'kaynak' | 'not';

export interface ResourceItem {
  id: string;
  kind: ResourceKind;
  title: string;
  content: string;
  url: string;
  pinned: boolean;
  createdAt: string;
}

export interface PortalData {
  className: string;
  teacherName: string;
  maskSurnames: boolean;
  games: PortalGame[];
  trackedStudents: TrackedStudent[];
  pickerStudents: PickerStudent[];
  homeworks: HomeworkItem[];
  lessonPlans: LessonPlanItem[];
  resources: ResourceItem[];
}

export interface AuthStatus {
  authenticated: boolean;
  username: string | null;
  configured: boolean;
  envConfigured: boolean;
}

export interface TurkishQuote {
  id: string;
  text: string;
  author: string;
  work: string;
}
