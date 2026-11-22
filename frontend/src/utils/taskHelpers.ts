import { getTaskStartDate } from '../types';
import type { Task, TaskPriority } from '../types';

export interface PriorityMeta {
  label: string;
  badgeClass: string;
  dotClass: string;
}

export const PRIORITY_CONFIG: Record<TaskPriority, PriorityMeta> = {
  low: {
    label: 'Низкий',
    badgeClass: 'bg-neutral-100 text-neutral-600 dark:bg-neutral-800 dark:text-neutral-300',
    dotClass: 'bg-neutral-400',
  },
  medium: {
    label: 'Средний',
    badgeClass: 'bg-sky-50 text-sky-700 dark:bg-sky-950/60 dark:text-sky-300',
    dotClass: 'bg-sky-500',
  },
  high: {
    label: 'Высокий',
    badgeClass: 'bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300',
    dotClass: 'bg-amber-500',
  },
  critical: {
    label: 'Критический',
    badgeClass: 'bg-red-50 text-red-700 dark:bg-red-950/60 dark:text-red-300',
    dotClass: 'bg-red-500',
  },
};

export const PRIORITY_OPTIONS: Array<{ value: TaskPriority; label: string }> = [
  { value: 'low', label: 'Низкий' },
  { value: 'medium', label: 'Средний' },
  { value: 'high', label: 'Высокий' },
  { value: 'critical', label: 'Критический' },
];

export function getInitials(fullName: string): string {
  const parts = fullName.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
}

/**
 * Извлекает фамилию для алфавитной группировки (первое слово в ФИО).
 */
export function extractSurname(fullName: string): string {
  const trimmed = fullName.trim();
  if (!trimmed) return 'Без фамилии';
  return trimmed.split(/\s+/)[0];
}

/**
 * Форматирует YYYY-MM-DD в ДД.ММ.ГГГГ.
 */
export function formatDeadlineDate(dateStr: string): string {
  const [year, month, day] = dateStr.split('-');
  if (!year || !month || !day) return dateStr;
  return `${day}.${month}.${year}`;
}

/**
 * Бизнес-правило: дата начала задачи всегда равна дате создания (created_at).
 */
export function formatTaskStartDate(task: Pick<Task, 'created_at'>): string {
  const date = getTaskStartDate(task);
  if (Number.isNaN(date.getTime())) return '—';
  return date.toLocaleDateString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
  });
}

export interface DeadlineVisualMeta {
  formatted: string;
  isOverdue: boolean;
  isToday: boolean;
  isSoon: boolean;
  label: string;
  badgeClass: string;
}

/**
 * Вычисляет визуальное состояние дедлайна (просрочена / сегодня / скоро / норма).
 */
export function getDeadlineMeta(deadline: string, isClosed: boolean): DeadlineVisualMeta {
  const formatted = formatDeadlineDate(deadline);
  const now = new Date();
  const todayUtc = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
  const [y, m, d] = deadline.split('-').map(Number);
  const targetUtc = Date.UTC(y, (m || 1) - 1, d || 1);
  const diffDays = Math.round((targetUtc - todayUtc) / (1000 * 60 * 60 * 24));

  if (isClosed) {
    return {
      formatted,
      isOverdue: false,
      isToday: false,
      isSoon: false,
      label: formatted,
      badgeClass: 'bg-neutral-100 text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400',
    };
  }
  if (diffDays < 0) {
    return {
      formatted,
      isOverdue: true,
      isToday: false,
      isSoon: false,
      label: `${formatted} (просрочено)`,
      badgeClass:
        'bg-red-50 text-red-700 border border-red-200/80 dark:bg-red-950/50 dark:text-red-300 dark:border-red-900/60',
    };
  }
  if (diffDays === 0) {
    return {
      formatted,
      isOverdue: false,
      isToday: true,
      isSoon: true,
      label: `${formatted} (сегодня)`,
      badgeClass:
        'bg-amber-50 text-amber-800 border border-amber-200/80 dark:bg-amber-950/50 dark:text-amber-300 dark:border-amber-900/60',
    };
  }
  if (diffDays <= 2) {
    return {
      formatted,
      isOverdue: false,
      isToday: false,
      isSoon: true,
      label: formatted,
      badgeClass: 'bg-amber-50/70 text-amber-700 dark:bg-amber-950/40 dark:text-amber-300',
    };
  }
  return {
    formatted,
    isOverdue: false,
    isToday: false,
    isSoon: false,
    label: formatted,
    badgeClass: 'bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-300',
  };
}

/**
 * Сравнение двух задач по дедлайну (по возрастанию), затем по ID.
 */
export function compareTasksByDeadline(a: Task, b: Task): number {
  const cmp = a.deadline.localeCompare(b.deadline);
  if (cmp !== 0) return cmp;
  return a.id - b.id;
}
