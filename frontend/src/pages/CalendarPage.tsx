import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  AlertCircle,
  Calendar as CalendarIcon,
  ChevronLeft,
  ChevronRight,
  Plus,
  Shield,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { calendarApi, dutyApi } from '../api/endpoints';
import { DutyHandoverModal } from '../components/duty/DutyHandoverModal';
import { useAuth } from '../context/AuthContext';
import { useBranding } from '../context/BrandingContext';
import type { CalendarTask, DutyCalendarEntry } from '../types';
import { PRIORITY_CONFIG, getInitials } from '../utils/taskHelpers';

export interface CalendarPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

type CalendarViewMode = 'month' | 'week' | 'day';

const WEEKDAY_LABELS = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
const MONTH_NAMES = [
  'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь',
  'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь',
];

function toIsoDate(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, '0');
  const d = String(date.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function addDays(date: Date, days: number): Date {
  const copy = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  copy.setDate(copy.getDate() + days);
  return copy;
}

function startOfWeekMonday(date: Date): Date {
  const copy = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const dayOfWeek = (copy.getDay() + 6) % 7; // Пн = 0 ... Вс = 6
  copy.setDate(copy.getDate() - dayOfWeek);
  return copy;
}

function getMonthGridDays(anchor: Date): Date[] {
  const firstOfMonth = new Date(anchor.getFullYear(), anchor.getMonth(), 1);
  const gridStart = startOfWeekMonday(firstOfMonth);
  const days: Date[] = [];
  for (let i = 0; i < 42; i += 1) {
    days.push(addDays(gridStart, i));
  }
  return days;
}

function getWeekDays(anchor: Date): Date[] {
  const monday = startOfWeekMonday(anchor);
  return Array.from({ length: 7 }, (_, i) => addDays(monday, i));
}

export const CalendarPage: React.FC<CalendarPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const navigate = useNavigate();
  const { hasPermission, canAccessDuty: roleCanAccessDuty } = useAuth();
  const { dutyModuleEnabled } = useBranding();
  const canAccessDuty = dutyModuleEnabled && roleCanAccessDuty;
  const canEditDeadline = hasPermission('task:edit');
  const canCreateTask = hasPermission('task:create');

  const [viewMode, setViewMode] = useState<CalendarViewMode>('month');
  const [anchorDate, setAnchorDate] = useState<Date>(() => {
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate());
  });
  const [includeClosed, setIncludeClosed] = useState(false);
  const [showDutyLayer, setShowDutyLayer] = useState(false);
  const [tasks, setTasks] = useState<CalendarTask[]>([]);
  const [dutyEntries, setDutyEntries] = useState<DutyCalendarEntry[]>([]);
  const [selectedHandoverId, setSelectedHandoverId] = useState<number | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  // Drag-and-drop состояние
  const [draggingTaskId, setDraggingTaskId] = useState<number | null>(null);
  const [dragOverIsoDate, setDragOverIsoDate] = useState<string | null>(null);

  const todayIso = useMemo(() => toIsoDate(new Date()), []);

  // Вычисляем видимые дни и диапазон запроса к API
  const visibleDays = useMemo<Date[]>(() => {
    if (viewMode === 'month') return getMonthGridDays(anchorDate);
    // В режимах "Неделя" и "День" показываем 7 дней текущей недели
    return getWeekDays(anchorDate);
  }, [viewMode, anchorDate]);

  const dateFrom = toIsoDate(visibleDays[0]);
  const dateTo = toIsoDate(visibleDays[visibleDays.length - 1]);

  const loadCalendar = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const [tasksData, dutyData] = await Promise.all([
        calendarApi.getTasks({
          date_from: dateFrom,
          date_to: dateTo,
          include_closed: includeClosed,
        }),
        canAccessDuty && showDutyLayer
          ? dutyApi.getCalendar(dateFrom, dateTo)
          : Promise.resolve<DutyCalendarEntry[]>([]),
      ]);
      setTasks(tasksData);
      setDutyEntries(dutyData);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить задачи для календаря.'));
    } finally {
      setIsLoading(false);
    }
  }, [dateFrom, dateTo, includeClosed, canAccessDuty, showDutyLayer]);

  useEffect(() => {
    loadCalendar();
  }, [loadCalendar, refreshKey]);

  // Группировка задач строго по дате дедлайна (YYYY-MM-DD)
  const tasksByDate = useMemo(() => {
    const map = new Map<string, CalendarTask[]>();
    for (const task of tasks) {
      const list = map.get(task.deadline) ?? [];
      list.push(task);
      map.set(task.deadline, list);
    }
    return map;
  }, [tasks]);

  // Слой суточных дежурств по видимым дням календаря
  const dutyByDate = useMemo(() => {
    const map = new Map<string, DutyCalendarEntry[]>();
    if (!canAccessDuty || !showDutyLayer || dutyEntries.length === 0) return map;
    const parseUtc = (iso: string) => {
      const normalized = iso.endsWith('Z') || iso.includes('+') ? iso : `${iso}Z`;
      return new Date(normalized);
    };
    const now = new Date();
    for (const entry of dutyEntries) {
      const start = parseUtc(entry.shift_started_at);
      const end = entry.shift_ended_at ? parseUtc(entry.shift_ended_at) : now;
      if (Number.isNaN(start.getTime()) || Number.isNaN(end.getTime())) continue;
      for (const day of visibleDays) {
        const dayStart = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 0, 0, 0, 0);
        const dayEnd = new Date(day.getFullYear(), day.getMonth(), day.getDate(), 23, 59, 59, 999);
        if (start <= dayEnd && end >= dayStart) {
          const iso = toIsoDate(day);
          const list = map.get(iso) ?? [];
          list.push(entry);
          map.set(iso, list);
        }
      }
    }
    return map;
  }, [canAccessDuty, showDutyLayer, dutyEntries, visibleDays]);

  const handleDutyEntryClick = (entry: DutyCalendarEntry) => {
    if (entry.id !== null) {
      setSelectedHandoverId(entry.id);
    } else {
      navigate('/duty');
    }
  };

  // Навигация по периодам
  const handlePrev = () => {
    setAnchorDate((prev) => {
      if (viewMode === 'month') {
        return new Date(prev.getFullYear(), prev.getMonth() - 1, 1);
      }
      if (viewMode === 'week') {
        return addDays(prev, -7);
      }
      return addDays(prev, -1);
    });
  };

  const handleNext = () => {
    setAnchorDate((prev) => {
      if (viewMode === 'month') {
        return new Date(prev.getFullYear(), prev.getMonth() + 1, 1);
      }
      if (viewMode === 'week') {
        return addDays(prev, 7);
      }
      return addDays(prev, 1);
    });
  };

  const handleToday = () => {
    const now = new Date();
    setAnchorDate(new Date(now.getFullYear(), now.getMonth(), now.getDate()));
  };

  const periodTitle = useMemo(() => {
    if (viewMode === 'month') {
      return `${MONTH_NAMES[anchorDate.getMonth()]} ${anchorDate.getFullYear()}`;
    }
    if (viewMode === 'week') {
      const first = visibleDays[0];
      const last = visibleDays[6];
      return `${first.toLocaleDateString('ru-RU', { day: '2-digit', month: 'short' })} — ${last.toLocaleDateString('ru-RU', { day: '2-digit', month: 'short', year: 'numeric' })}`;
    }
    return anchorDate.toLocaleDateString('ru-RU', {
      weekday: 'long',
      day: 'numeric',
      month: 'long',
      year: 'numeric',
    });
  }, [viewMode, anchorDate, visibleDays]);

  // =========================================================================
  // Drag-and-drop переноса дедлайна задачи на другую дату
  // =========================================================================
  const handleDragStart = (e: React.DragEvent, task: CalendarTask) => {
    if (!canEditDeadline) {
      e.preventDefault();
      return;
    }
    e.dataTransfer.effectAllowed = 'move';
    e.dataTransfer.setData('text/plain', String(task.id));
    setDraggingTaskId(task.id);
    setError(null);
  };

  const handleDragEnd = () => {
    setDraggingTaskId(null);
    setDragOverIsoDate(null);
  };

  const handleDragOverDate = (e: React.DragEvent, isoDate: string) => {
    if (!canEditDeadline || draggingTaskId === null) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = 'move';
    if (dragOverIsoDate !== isoDate) {
      setDragOverIsoDate(isoDate);
    }
  };

  const handleDropOnDate = async (e: React.DragEvent, targetIsoDate: string) => {
    e.preventDefault();
    const taskId = draggingTaskId;
    handleDragEnd();
    if (!canEditDeadline || taskId === null) return;
    const task = tasks.find((t) => t.id === taskId);
    if (!task || task.deadline === targetIsoDate) return;

    const previousTasks = tasks;
    setTasks((prev) =>
      prev.map((t) =>
        t.id === taskId
          ? {
              ...t,
              deadline: targetIsoDate,
              is_overdue: !t.status.is_closed && targetIsoDate < todayIso,
            }
          : t
      )
    );
    try {
      const updated = await calendarApi.quickUpdateDeadline(taskId, targetIsoDate);
      setTasks((prev) => prev.map((t) => (t.id === taskId ? updated : t)));
    } catch (err) {
      setTasks(previousTasks);
      setError(extractApiErrorMessage(err, 'Не удалось перенести дату дедлайна задачи.'));
    }
  };

  const selectedDayIso = toIsoDate(anchorDate);
  const selectedDayTasks = tasksByDate.get(selectedDayIso) ?? [];

  return (
    <div className="flex min-h-full flex-col space-y-5 pb-6">
      {/* Заголовок и кнопки */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Календарь дедлайнов
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Задачи отображаются строго по дате дедлайна.{' '}
            {canEditDeadline
              ? 'Перетащите задачу на другой день для быстрого переноса срока.'
              : 'Перенос сроков доступен пользователям с правом редактирования задач'}
          </p>
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      {/* Панель управления: Навигация + Переключатель Месяц / Неделя / День */}
      <div className="card-surface flex flex-wrap items-center justify-between gap-4 px-5 py-3.5">
        <div className="flex items-center gap-2.5">
          <button type="button" onClick={handleToday} className="btn-secondary h-10 px-4">
            Сегодня
          </button>
          <div className="flex items-center gap-1">
            <button
              type="button"
              onClick={handlePrev}
              aria-label="Предыдущий период"
              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
            >
              <ChevronLeft className="h-5 w-5" />
            </button>
            <button
              type="button"
              onClick={handleNext}
              aria-label="Следующий период"
              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
            >
              <ChevronRight className="h-5 w-5" />
            </button>
          </div>
          <h2 className="ml-2 text-lg font-semibold capitalize text-neutral-900 dark:text-white">
            {periodTitle}
          </h2>
        </div>
        <div className="flex flex-wrap items-center gap-3">
          {canAccessDuty && (
            <label className="flex h-10 cursor-pointer select-none items-center gap-2 rounded-xl border border-indigo-200/80 bg-indigo-50/50 px-3.5 text-sm font-medium text-indigo-800 hover:bg-indigo-50 dark:border-indigo-900/60 dark:bg-indigo-950/30 dark:text-indigo-300 dark:hover:bg-indigo-950/50">
              <input
                type="checkbox"
                checked={showDutyLayer}
                onChange={(e) => setShowDutyLayer(e.target.checked)}
                className="h-4 w-4 rounded border-indigo-300 text-indigo-600 focus:ring-indigo-500"
              />
              <Shield className="h-3.5 w-3.5" />
              <span>Дежурства</span>
            </label>
          )}
          <label className="flex h-10 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-3.5 text-sm font-medium text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
            <input
              type="checkbox"
              checked={includeClosed}
              onChange={(e) => setIncludeClosed(e.target.checked)}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Показывать закрытые</span>
          </label>
          {/* Сегментированный переключатель Месяц / Неделя / День */}
          <div className="flex items-center gap-1 rounded-xl bg-surface-lightMuted p-1 dark:bg-surface-darkSubtle">
            {(
              [
                { key: 'month', label: 'Месяц' },
                { key: 'week', label: 'Неделя' },
                { key: 'day', label: 'День' },
              ] as const
            ).map((item) => (
              <button
                key={item.key}
                type="button"
                onClick={() => setViewMode(item.key)}
                className={[
                  'h-9 rounded-lg px-4 text-sm font-medium transition-colors',
                  viewMode === item.key
                    ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                    : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                ].join(' ')}
              >
                {item.label}
              </button>
            ))}
          </div>
        </div>
      </div>

      {error && (
        <div className="flex items-center justify-between gap-3 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <div className="flex items-center gap-2.5">
            <AlertCircle className="h-5 w-5 shrink-0" />
            <span>{error}</span>
          </div>
          <button
            type="button"
            onClick={() => setError(null)}
            className="flex h-8 w-8 items-center justify-center rounded-lg hover:bg-red-100 dark:hover:bg-red-900/50"
          >
            <X className="h-4 w-4" />
          </button>
        </div>
      )}

      {/* Основная сетка календаря */}
      {isLoading ? (
        <div className="card-surface flex flex-1 items-center justify-center py-24 text-sm text-neutral-500 dark:text-neutral-400">
          Загрузка календаря...
        </div>
      ) : viewMode === 'month' ? (
        <div className="card-surface overflow-x-auto">
          <div className="flex min-w-[840px] flex-col">
          <div className="grid grid-cols-7 border-b border-neutral-200/80 bg-neutral-50/80 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
            {WEEKDAY_LABELS.map((dayName, idx) => (
              <div
                key={dayName}
                className={[
                  'px-3 py-2.5 text-center text-xs font-semibold uppercase tracking-wide',
                  idx >= 5
                    ? 'text-neutral-400 dark:text-neutral-500'
                    : 'text-neutral-600 dark:text-neutral-300',
                ].join(' ')}
              >
                {dayName}
              </div>
            ))}
          </div>
          <div className="grid grid-cols-7 auto-rows-[minmax(132px,auto)] divide-x divide-y divide-neutral-200/70 dark:divide-neutral-800">
            {visibleDays.map((day) => {
              const iso = toIsoDate(day);
              const isCurrentMonth = day.getMonth() === anchorDate.getMonth();
              const isToday = iso === todayIso;
              const isDropOver = dragOverIsoDate === iso;
              const dayTasks = tasksByDate.get(iso) ?? [];
              return (
                <div
                  key={iso}
                  onDragOver={(e) => handleDragOverDate(e, iso)}
                  onDrop={(e) => handleDropOnDate(e, iso)}
                  className={[
                    'flex min-h-[124px] flex-col p-2 transition-colors',
                    isDropOver
                      ? 'bg-accent/10 ring-2 ring-inset ring-accent dark:bg-accent-dark/15 dark:ring-accent-dark'
                      : isCurrentMonth
                        ? 'bg-white dark:bg-surface-dark'
                        : 'bg-neutral-50/80 dark:bg-surface-darkMuted/70',
                  ].join(' ')}
                >
                  <div className="mb-1.5 flex items-center justify-between">
                    <button
                      type="button"
                      onClick={() => {
                        setAnchorDate(day);
                        setViewMode('day');
                      }}
                      className={[
                        'flex h-7 w-7 items-center justify-center rounded-full text-xs font-semibold tabular-nums transition-colors',
                        isToday
                          ? 'bg-accent text-white dark:bg-accent-dark'
                          : isCurrentMonth
                            ? 'text-neutral-800 hover:bg-neutral-100 dark:text-neutral-200 dark:hover:bg-neutral-800'
                            : 'text-neutral-400 hover:bg-neutral-200/60 dark:text-neutral-500 dark:hover:bg-neutral-800',
                      ].join(' ')}
                    >
                      {day.getDate()}
                    </button>
                    {dayTasks.length > 0 && (
                      <span className="text-[11px] font-medium tabular-nums text-neutral-400">
                        {dayTasks.length}
                      </span>
                    )}
                  </div>
                  <div className="max-h-[135px] flex-1 space-y-1.5 overflow-y-auto">
                    {(dutyByDate.get(iso) ?? []).map((entry, dIdx) => (
                      <button
                        key={`duty-${entry.id ?? 'active'}-${dIdx}`}
                        type="button"
                        onClick={() => handleDutyEntryClick(entry)}
                        title={`Дежурный: ${entry.user.full_name} (${entry.status === 'active' ? 'текущая смена' : 'открыть карточку передачи'})`}
                        className="flex w-full items-center gap-1.5 rounded-lg border border-indigo-200/80 bg-indigo-50/90 px-2 py-1 text-left text-[11px] font-semibold text-indigo-800 transition-colors hover:bg-indigo-100 dark:border-indigo-800/70 dark:bg-indigo-950/50 dark:text-indigo-200 dark:hover:bg-indigo-900/50"
                      >
                        <Shield className="h-3 w-3 shrink-0" />
                        <span className="truncate">{entry.user.full_name}</span>
                      </button>
                    ))}
                    {dayTasks.map((task) => (
                      <div
                        key={task.id}
                        draggable={canEditDeadline}
                        onDragStart={(e) => handleDragStart(e, task)}
                        onDragEnd={handleDragEnd}
                        onClick={() => onSelectTask(task.id)}
                        title={`${task.title} • ${task.assignee?.full_name ?? 'Не назначен'} • ${task.status.name}`}
                        className={[
                          'cursor-pointer rounded-lg border px-2 py-1.5 text-xs transition-all',
                          draggingTaskId === task.id ? 'opacity-40' : '',
                          task.status.is_closed
                            ? 'border-neutral-200/70 bg-neutral-50 text-neutral-500 line-through dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400'
                            : task.is_overdue
                              ? 'border-red-200 bg-red-50/90 text-red-800 hover:border-red-300 dark:border-red-900/70 dark:bg-red-950/40 dark:text-red-200'
                              : 'border-neutral-200/90 bg-white text-neutral-800 hover:border-neutral-300 dark:border-neutral-700/80 dark:bg-surface-darkSubtle dark:text-neutral-100',
                        ].join(' ')}
                      >
                        <div className="flex items-center gap-1.5">
                          <span
                            className="h-2 w-2 shrink-0 rounded-full"
                            style={{ backgroundColor: task.task_type.color_hex }}
                          />
                          <span className="truncate font-medium">{task.title}</span>
                        </div>
                      </div>
                    ))}
                  </div>
                </div>
              );
            })}
          </div>
          </div>
        </div>
      ) : viewMode === 'week' ? (
        <div className="card-surface overflow-x-auto">
          <div className="grid min-w-[840px] grid-cols-7 divide-x divide-neutral-200/80 dark:divide-neutral-800">
          {visibleDays.map((day, idx) => {
            const iso = toIsoDate(day);
            const isToday = iso === todayIso;
            const isDropOver = dragOverIsoDate === iso;
            const dayTasks = tasksByDate.get(iso) ?? [];
            return (
              <div
                key={iso}
                onDragOver={(e) => handleDragOverDate(e, iso)}
                onDrop={(e) => handleDropOnDate(e, iso)}
                className={[
                  'flex min-h-[520px] max-h-[72vh] flex-col transition-colors',
                  isDropOver
                    ? 'bg-accent/10 ring-2 ring-inset ring-accent dark:bg-accent-dark/15 dark:ring-accent-dark'
                    : 'bg-white dark:bg-surface-dark',
                ].join(' ')}
              >
                <button
                  type="button"
                  onClick={() => {
                    setAnchorDate(day);
                    setViewMode('day');
                  }}
                  className="flex flex-col items-center border-b border-neutral-200/80 bg-neutral-50/70 py-3.5 transition-colors hover:bg-neutral-100/70 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:hover:bg-neutral-800"
                >
                  <span className="text-xs font-semibold uppercase text-neutral-500 dark:text-neutral-400">
                    {WEEKDAY_LABELS[idx]}
                  </span>
                  <span
                    className={[
                      'mt-1.5 flex h-9 w-9 items-center justify-center rounded-full text-sm font-semibold tabular-nums',
                      isToday ? 'bg-accent text-white dark:bg-accent-dark' : 'text-neutral-900 dark:text-white',
                    ].join(' ')}
                  >
                    {day.getDate()}
                  </span>
                </button>
                <div className="flex-1 space-y-2.5 overflow-y-auto p-2.5">
                  {(dutyByDate.get(iso) ?? []).map((entry, dIdx) => (
                    <button
                      key={`wduty-${entry.id ?? 'active'}-${dIdx}`}
                      type="button"
                      onClick={() => handleDutyEntryClick(entry)}
                      className="flex w-full items-center gap-2 rounded-xl border border-indigo-200/80 bg-indigo-50/90 px-2.5 py-2 text-left text-xs font-semibold text-indigo-800 transition-colors hover:bg-indigo-100 dark:border-indigo-800/70 dark:bg-indigo-950/50 dark:text-indigo-200"
                    >
                      <Shield className="h-3.5 w-3.5 shrink-0" />
                      <span className="truncate">Деж.: {entry.user.full_name}</span>
                    </button>
                  ))}
                  {dayTasks.length === 0 ? (
                    <div className="py-6 text-center text-xs text-neutral-400 dark:text-neutral-500">
                      Нет задач
                    </div>
                  ) : (
                    dayTasks.map((task) => {
                      const prio = PRIORITY_CONFIG[task.priority];
                      return (
                        <div
                          key={task.id}
                          draggable={canEditDeadline}
                          onDragStart={(e) => handleDragStart(e, task)}
                          onDragEnd={handleDragEnd}
                          onClick={() => onSelectTask(task.id)}
                          className={[
                            'cursor-pointer rounded-xl border p-3 transition-all',
                            draggingTaskId === task.id ? 'opacity-40' : '',
                            task.is_overdue
                              ? 'border-red-200 bg-red-50/70 dark:border-red-900/60 dark:bg-red-950/30'
                              : 'border-neutral-200/90 bg-white hover:border-neutral-300 dark:border-neutral-700/80 dark:bg-surface-darkSubtle',
                          ].join(' ')}
                        >
                          <div className="mb-1.5 flex items-center justify-between gap-1.5">
                            <span
                              className="inline-flex max-w-[115px] items-center gap-1 truncate rounded-md px-1.5 py-0.5 text-[11px] font-medium"
                              style={{
                                backgroundColor: `${task.task_type.color_hex}18`,
                                color: task.task_type.color_hex,
                              }}
                            >
                              <span
                                className="h-1.5 w-1.5 shrink-0 rounded-full"
                                style={{ backgroundColor: task.task_type.color_hex }}
                              />
                              <span className="truncate">{task.task_type.name}</span>
                            </span>
                            <span
                              className={['h-2 w-2 shrink-0 rounded-full', prio.dotClass].join(' ')}
                              title={`Приоритет: ${prio.label}`}
                            />
                          </div>
                          <div
                            className={[
                              'mb-2 line-clamp-2 text-xs font-semibold leading-snug',
                              task.status.is_closed
                                ? 'text-neutral-500 line-through dark:text-neutral-400'
                                : 'text-neutral-900 dark:text-white',
                            ].join(' ')}
                          >
                            {task.title}
                          </div>
                          <div className="flex items-center justify-between gap-1 text-[11px] text-neutral-500 dark:text-neutral-400">
                            <span className="truncate">{task.assignee?.full_name ?? 'Не назначен'}</span>
                          </div>
                        </div>
                      );
                    })
                  )}
                </div>
              </div>
            );
          })}
          </div>
        </div>
      ) : (
        /* Режим «День»: верхняя полоса 7 дней недели (drop-цели для переноса) + подробный список дня */
        <div className="flex flex-1 flex-col space-y-4">
          <div className="card-surface grid grid-cols-7 gap-2 p-3">
            {visibleDays.map((day, idx) => {
              const iso = toIsoDate(day);
              const isSelected = iso === selectedDayIso;
              const isToday = iso === todayIso;
              const isDropOver = dragOverIsoDate === iso;
              const count = (tasksByDate.get(iso) ?? []).length;
              return (
                <button
                  key={iso}
                  type="button"
                  onClick={() => setAnchorDate(day)}
                  onDragOver={(e) => handleDragOverDate(e, iso)}
                  onDrop={(e) => handleDropOnDate(e, iso)}
                  className={[
                    'flex flex-col items-center rounded-xl border py-2.5 transition-colors',
                    isDropOver
                      ? 'border-accent bg-accent/15 ring-2 ring-accent dark:border-accent-dark dark:bg-accent-dark/20'
                      : isSelected
                        ? 'border-accent bg-accent text-white dark:border-accent-dark dark:bg-accent-dark'
                        : 'border-neutral-200/80 bg-neutral-50/70 text-neutral-800 hover:bg-neutral-100 dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800',
                  ].join(' ')}
                >
                  <span className="text-[11px] font-semibold uppercase opacity-80">
                    {WEEKDAY_LABELS[idx]}
                  </span>
                  <span className="mt-0.5 text-base font-semibold tabular-nums">
                    {day.getDate()}
                    {isToday && !isSelected ? ' •' : ''}
                  </span>
                  <span className="mt-0.5 text-[11px] opacity-80">Задач: {count}</span>
                </button>
              );
            })}
          </div>
          <div className="card-surface max-h-[65vh] min-h-[320px] overflow-y-auto p-6">
            {(dutyByDate.get(selectedDayIso) ?? []).length > 0 && (
              <div className="mb-4 space-y-2">
                {(dutyByDate.get(selectedDayIso) ?? []).map((entry, dIdx) => (
                  <button
                    key={`dduty-${entry.id ?? 'active'}-${dIdx}`}
                    type="button"
                    onClick={() => handleDutyEntryClick(entry)}
                    className="flex w-full items-center justify-between gap-3 rounded-2xl border border-indigo-200/90 bg-indigo-50/80 px-5 py-3 text-left text-sm font-semibold text-indigo-900 transition-colors hover:bg-indigo-100/80 dark:border-indigo-800/70 dark:bg-indigo-950/40 dark:text-indigo-200"
                  >
                    <span className="flex items-center gap-2.5">
                      <Shield className="h-4 w-4 shrink-0" />
                      <span>Дежурный: {entry.user.full_name}</span>
                    </span>
                    <span className="text-xs font-medium opacity-80">
                      {entry.id !== null ? 'Открыть карточку передачи' : 'Текущая смена'}
                    </span>
                  </button>
                ))}
              </div>
            )}
            {selectedDayTasks.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-20 text-center">
                <CalendarIcon className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
                <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
                  На этот день дедлайнов нет
                </p>
                <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
                  Выберите другой день на панели сверху или создайте новую задачу
                </p>
              </div>
            ) : (
              <div className="space-y-3">
                {selectedDayTasks.map((task) => {
                  const prio = PRIORITY_CONFIG[task.priority];
                  return (
                    <div
                      key={task.id}
                      draggable={canEditDeadline}
                      onDragStart={(e) => handleDragStart(e, task)}
                      onDragEnd={handleDragEnd}
                      onClick={() => onSelectTask(task.id)}
                      className="flex cursor-pointer items-center justify-between gap-4 rounded-2xl border border-neutral-200/90 bg-white px-5 py-4 transition-colors hover:bg-neutral-50 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:hover:bg-neutral-800/70"
                    >
                      <div className="flex min-w-0 items-center gap-3.5">
                        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                          {task.assignee ? getInitials(task.assignee.full_name) : '?'}
                        </div>
                        <div className="min-w-0">
                          <div className="flex items-center gap-2.5">
                            <span
                              className="inline-flex shrink-0 items-center gap-1.5 rounded-md px-2 py-0.5 text-xs font-medium"
                              style={{
                                backgroundColor: `${task.task_type.color_hex}18`,
                                color: task.task_type.color_hex,
                              }}
                            >
                              <span
                                className="h-1.5 w-1.5 rounded-full"
                                style={{ backgroundColor: task.task_type.color_hex }}
                              />
                              {task.task_type.name}
                            </span>
                            <span className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                              {task.title}
                            </span>
                          </div>
                          <div className="mt-1 text-xs text-neutral-500 dark:text-neutral-400">
                            Исполнитель: {task.assignee?.full_name ?? 'Не назначен'} • Статус: {task.status.name}
                          </div>
                        </div>
                      </div>
                      <div className="flex shrink-0 items-center gap-2.5">
                        <span
                          className={[
                            'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium',
                            prio.badgeClass,
                          ].join(' ')}
                        >
                          <span className={['h-1.5 w-1.5 rounded-full', prio.dotClass].join(' ')} />
                          {prio.label}
                        </span>
                        {task.is_overdue && (
                          <span className="rounded-lg bg-red-50 px-2.5 py-1 text-xs font-semibold text-red-700 dark:bg-red-950/60 dark:text-red-300">
                            Просрочено
                          </span>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            )}
          </div>
        </div>
      )}

      {canAccessDuty && (
        <DutyHandoverModal
          isOpen={selectedHandoverId !== null}
          handoverId={selectedHandoverId}
          onClose={() => setSelectedHandoverId(null)}
          onChanged={loadCalendar}
        />
      )}
    </div>
  );
};
