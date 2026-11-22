import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Calendar,
  CheckCircle2,
  CheckSquare,
  Clock,
  Lock,
  Plus,
  Search,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { tasksApi } from '../api/endpoints';
import { useAuth } from '../context/AuthContext';
import type { Task } from '../types';
import {
  PRIORITY_CONFIG,
  compareTasksByDeadline,
  formatTaskStartDate,
  getDeadlineMeta,
} from '../utils/taskHelpers';

export interface MyTasksPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

type MyTasksTab = 'active' | 'overdue' | 'closed' | 'all';

export const MyTasksPage: React.FC<MyTasksPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { user, isAuthenticated, hasPermission } = useAuth();
  const canCreateTask = hasPermission('task:create');

  const [tasks, setTasks] = useState<Task[]>([]);
  const [activeTab, setActiveTab] = useState<MyTasksTab>('active');
  const [search, setSearch] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadMyTasks = useCallback(async () => {
    if (!user) return;
    setIsLoading(true);
    setError(null);
    try {
      const collected: Task[] = [];
      const pageSize = 200;
      let offset = 0;
      while (true) {
        const res = await tasksApi.list({
          assignee_id: user.id,
          limit: pageSize,
          offset,
        });
        collected.push(...res.items);
        if (collected.length >= res.total || res.items.length < pageSize) {
          break;
        }
        offset += pageSize;
      }
      collected.sort(compareTasksByDeadline);
      setTasks(collected);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить ваши задачи.'));
    } finally {
      setIsLoading(false);
    }
  }, [user]);

  useEffect(() => {
    loadMyTasks();
  }, [loadMyTasks, refreshKey]);

  // Счётчики по категориям
  const stats = useMemo(() => {
    let active = 0;
    let overdue = 0;
    let closed = 0;
    for (const task of tasks) {
      if (task.status.is_closed) {
        closed += 1;
      } else {
        active += 1;
        if (getDeadlineMeta(task.deadline, false).isOverdue) {
          overdue += 1;
        }
      }
    }
    return { all: tasks.length, active, overdue, closed };
  }, [tasks]);

  // Отфильтрованный список задач
  const visibleTasks = useMemo(() => {
    const query = search.trim().toLowerCase();
    return tasks.filter((task) => {
      if (activeTab === 'active' && task.status.is_closed) return false;
      if (activeTab === 'closed' && !task.status.is_closed) return false;
      if (
        activeTab === 'overdue' &&
        (task.status.is_closed || !getDeadlineMeta(task.deadline, false).isOverdue)
      ) {
        return false;
      }
      if (query) {
        const matchTitle = task.title.toLowerCase().includes(query);
        const matchType = task.task_type.name.toLowerCase().includes(query);
        const matchStatus = task.status.name.toLowerCase().includes(query);
        if (!matchTitle && !matchType && !matchStatus) return false;
      }
      return true;
    });
  }, [tasks, activeTab, search]);

  // Защита экрана: доступен только авторизованной учётной записи
  if (!isAuthenticated || !user) {
    return (
      <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
        <Lock className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
        <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
          Требуется авторизация
        </p>
        <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
          Раздел «Мои задачи» доступен только после входа в учётную запись.
        </p>
      </div>
    );
  }

  const tabs: Array<{ key: MyTasksTab; label: string; count: number }> = [
    { key: 'active', label: 'В работе', count: stats.active },
    { key: 'overdue', label: 'Просроченные', count: stats.overdue },
    { key: 'closed', label: 'Закрытые', count: stats.closed },
    { key: 'all', label: 'Все задачи', count: stats.all },
  ];

  return (
    <div className="space-y-5">
      {/* Шапка */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Мои задачи
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Исполнитель: {user.full_name}
          </p>
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      {/* Компактные карточки сводки */}
      <div className="grid grid-cols-3 gap-4">
        <div className="card-surface flex items-center justify-between px-5 py-4">
          <div>
            <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
              В работе
            </div>
            <div className="mt-1 text-2xl font-semibold tabular-nums text-neutral-900 dark:text-white">
              {stats.active}
            </div>
          </div>
          <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-200">
            <Clock className="h-5 w-5" />
          </div>
        </div>
        <div className="card-surface flex items-center justify-between px-5 py-4">
          <div>
            <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
              Просрочено
            </div>
            <div
              className={[
                'mt-1 text-2xl font-semibold tabular-nums',
                stats.overdue > 0
                  ? 'text-red-600 dark:text-red-400'
                  : 'text-neutral-900 dark:text-white',
              ].join(' ')}
            >
              {stats.overdue}
            </div>
          </div>
          <div
            className={[
              'flex h-11 w-11 items-center justify-center rounded-xl',
              stats.overdue > 0
                ? 'bg-red-50 text-red-600 dark:bg-red-950/50 dark:text-red-400'
                : 'bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-200',
            ].join(' ')}
          >
            <AlertCircle className="h-5 w-5" />
          </div>
        </div>
        <div className="card-surface flex items-center justify-between px-5 py-4">
          <div>
            <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
              Завершено
            </div>
            <div className="mt-1 text-2xl font-semibold tabular-nums text-emerald-600 dark:text-emerald-400">
              {stats.closed}
            </div>
          </div>
          <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-emerald-50 text-emerald-600 dark:bg-emerald-950/50 dark:text-emerald-400">
            <CheckCircle2 className="h-5 w-5" />
          </div>
        </div>
      </div>

      {/* Вкладки + поиск */}
      <div className="card-surface flex flex-wrap items-center justify-between gap-4 p-3.5">
        <div className="flex items-center gap-1.5 rounded-xl bg-surface-lightMuted p-1 dark:bg-surface-darkSubtle">
          {tabs.map((tab) => {
            const isSelected = activeTab === tab.key;
            return (
              <button
                key={tab.key}
                type="button"
                onClick={() => setActiveTab(tab.key)}
                className={[
                  'flex h-9 items-center gap-2 rounded-lg px-3.5 text-sm font-medium transition-colors',
                  isSelected
                    ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                    : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                ].join(' ')}
              >
                <span>{tab.label}</span>
                <span
                  className={[
                    'rounded-md px-1.5 py-0.5 text-xs tabular-nums',
                    isSelected
                      ? 'bg-neutral-100 text-neutral-800 dark:bg-neutral-800 dark:text-neutral-200'
                      : 'bg-neutral-200/70 text-neutral-600 dark:bg-neutral-800/80 dark:text-neutral-400',
                  ].join(' ')}
                >
                  {tab.count}
                </span>
              </button>
            );
          })}
        </div>
        <div className="relative w-80">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск среди моих задач..."
            className="input-base pl-10 pr-9"
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch('')}
              aria-label="Очистить поиск"
              className="absolute right-2.5 top-1/2 flex h-7 w-7 -translate-y-1/2 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {/* Перечень задач текущего пользователя */}
      {isLoading ? (
        <div className="space-y-3">
          {Array.from({ length: 4 }).map((_, i) => (
            <div
              key={i}
              className="h-20 animate-pulse rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark"
            />
          ))}
        </div>
      ) : visibleTasks.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <CheckCircle2 className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            В этом разделе задач нет
          </p>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Переключите вкладку или проверьте общую канбан-доску
          </p>
        </div>
      ) : (
        <div className="card-surface overflow-hidden">
          <div className="grid grid-cols-[1fr_190px_130px_110px_190px] gap-4 border-b border-neutral-200/80 bg-neutral-50/80 px-6 py-3 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
            <div>Задача</div>
            <div>Статус</div>
            <div>Приоритет</div>
            <div>Подзадачи</div>
            <div className="text-right">Дедлайн</div>
          </div>
          <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {visibleTasks.map((task) => {
              const priority = PRIORITY_CONFIG[task.priority];
              const deadlineMeta = getDeadlineMeta(task.deadline, task.status.is_closed);
              const startDateLabel = formatTaskStartDate(task);
              return (
                <div
                  key={task.id}
                  onClick={() => onSelectTask(task.id)}
                  role="button"
                  tabIndex={0}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' || e.key === ' ') {
                      e.preventDefault();
                      onSelectTask(task.id);
                    }
                  }}
                  className="grid cursor-pointer grid-cols-[1fr_190px_130px_110px_190px] items-center gap-4 px-6 py-4 transition-colors hover:bg-neutral-50 dark:hover:bg-neutral-800/50"
                >
                  {/* Тип + Заголовок + Постановщик + Дата начала */}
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
                    <div className="mt-1 flex items-center gap-2 text-xs text-neutral-500 dark:text-neutral-400">
                      <span>Постановщик: {task.author.full_name}</span>
                      <span>•</span>
                      <span>Начало: {startDateLabel}</span>
                    </div>
                  </div>
                  {/* Статус */}
                  <div>
                    <span className="inline-flex max-w-full items-center gap-2 truncate rounded-lg border border-neutral-200/80 bg-white px-2.5 py-1 text-xs font-medium text-neutral-700 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200">
                      <span
                        className="h-2 w-2 shrink-0 rounded-full"
                        style={{ backgroundColor: task.status.color_hex || '#64748B' }}
                      />
                      <span className="truncate">{task.status.name}</span>
                    </span>
                  </div>
                  {/* Приоритет */}
                  <div>
                    <span
                      className={[
                        'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium',
                        priority.badgeClass,
                      ].join(' ')}
                    >
                      <span className={['h-1.5 w-1.5 rounded-full', priority.dotClass].join(' ')} />
                      {priority.label}
                    </span>
                  </div>
                  {/* Прогресс чек-листа */}
                  <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                    {task.checklist_total > 0 ? (
                      <span
                        className={[
                          'inline-flex items-center gap-1.5 tabular-nums',
                          task.checklist_completed === task.checklist_total
                            ? 'text-emerald-600 dark:text-emerald-400'
                            : '',
                        ].join(' ')}
                      >
                        <CheckSquare className="h-3.5 w-3.5" />
                        {task.checklist_completed}/{task.checklist_total}
                      </span>
                    ) : (
                      <span>—</span>
                    )}
                  </div>
                  {/* Дедлайн */}
                  <div className="flex justify-end">
                    <span
                      className={[
                        'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium tabular-nums',
                        deadlineMeta.badgeClass,
                      ].join(' ')}
                    >
                      <Calendar className="h-3.5 w-3.5 shrink-0" />
                      {deadlineMeta.label}
                    </span>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}
    </div>
  );
};
