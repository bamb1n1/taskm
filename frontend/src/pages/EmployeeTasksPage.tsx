import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Calendar,
  CheckSquare,
  ChevronDown,
  ChevronRight,
  Plus,
  Search,
  Users,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { tasksApi } from '../api/endpoints';
import { useAuth } from '../context/AuthContext';
import type { Task, UserShort } from '../types';
import {
  PRIORITY_CONFIG,
  compareTasksByDeadline,
  extractSurname,
  formatTaskStartDate,
  getDeadlineMeta,
  getInitials,
} from '../utils/taskHelpers';

export interface EmployeeTasksPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

interface EmployeeTaskGroup {
  assignee: UserShort;
  surname: string;
  tasks: Task[];
  overdueCount: number;
}

export const EmployeeTasksPage: React.FC<EmployeeTasksPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { hasPermission } = useAuth();
  const canCreateTask = hasPermission('task:create');

  const [tasks, setTasks] = useState<Task[]>([]);
  const [search, setSearch] = useState('');
  const [hideClosed, setHideClosed] = useState(false);
  const [showAllClosed, setShowAllClosed] = useState(false);
  const [collapsedIds, setCollapsedIds] = useState<Record<number, boolean>>({});
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadAllTasks = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const collected: Task[] = [];
      const pageSize = 200;
      let offset = 0;
      while (true) {
        const res = await tasksApi.list({
          is_closed: hideClosed ? false : undefined,
          include_old_closed: showAllClosed ? true : undefined,
          limit: pageSize,
          offset,
        });
        collected.push(...res.items);
        if (collected.length >= res.total || res.items.length < pageSize) {
          break;
        }
        offset += pageSize;
      }
      setTasks(collected);
    } catch (err) {
      setError(
        extractApiErrorMessage(err, 'Не удалось загрузить список задач по сотрудникам.')
      );
    } finally {
      setIsLoading(false);
    }
  }, [hideClosed, showAllClosed]);

  useEffect(() => {
    loadAllTasks();
  }, [loadAllTasks, refreshKey]);

  // Группировка по фамилии исполнителя + сортировка задач внутри группы по дедлайну
  const groups = useMemo<EmployeeTaskGroup[]>(() => {
    const query = search.trim().toLowerCase();
    const filtered = query
      ? tasks.filter(
          (t) =>
            t.assignee.full_name.toLowerCase().includes(query) ||
            t.title.toLowerCase().includes(query) ||
            t.task_type.name.toLowerCase().includes(query)
        )
      : tasks;

    const map = new Map<number, EmployeeTaskGroup>();
    for (const task of filtered) {
      const uid = task.assignee.id;
      let group = map.get(uid);
      if (!group) {
        group = {
          assignee: task.assignee,
          surname: extractSurname(task.assignee.full_name),
          tasks: [],
          overdueCount: 0,
        };
        map.set(uid, group);
      }
      group.tasks.push(task);
      if (getDeadlineMeta(task.deadline, task.status.is_closed).isOverdue) {
        group.overdueCount += 1;
      }
    }
    const result = Array.from(map.values());
    // Сортируем сотрудников по фамилии (русская локаль)
    result.sort((a, b) => {
      const surnameCmp = a.surname.localeCompare(b.surname, 'ru', { sensitivity: 'base' });
      if (surnameCmp !== 0) return surnameCmp;
      return a.assignee.full_name.localeCompare(b.assignee.full_name, 'ru', {
        sensitivity: 'base',
      });
    });
    // Внутри каждой группы сортируем задачи строго по дате выполнения (дедлайну)
    for (const group of result) {
      group.tasks.sort(compareTasksByDeadline);
    }
    return result;
  }, [tasks, search]);

  const toggleGroup = (userId: number) => {
    setCollapsedIds((prev) => ({ ...prev, [userId]: !prev[userId] }));
  };

  return (
    <div className="space-y-5">
      {/* Заголовок страницы */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Задачи по сотрудникам
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Группировка по фамилии исполнителя с сортировкой по дате выполнения
          </p>
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      {/* Панель поиска и переключатель скрытия закрытых */}
      <div className="card-surface flex items-center justify-between gap-4 p-3.5">
        <div className="relative max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск по фамилии, задаче или типу..."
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
        <div className="flex flex-wrap items-center gap-3">
          <label className="flex h-11 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-4 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
            <input
              type="checkbox"
              checked={showAllClosed}
              onChange={(e) => {
                const checked = e.target.checked;
                setShowAllClosed(checked);
                if (checked) setHideClosed(false);
              }}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Открыть все закрытые задачи (старше 2 недель)</span>
          </label>
          <label className="flex h-11 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-4 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
            <input
              type="checkbox"
              checked={hideClosed}
              onChange={(e) => {
                const checked = e.target.checked;
                setHideClosed(checked);
                if (checked) setShowAllClosed(false);
              }}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Скрыть закрытые задачи</span>
          </label>
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {/* Список групп по фамилиям */}
      {isLoading ? (
        <div className="space-y-4">
          {Array.from({ length: 3 }).map((_, i) => (
            <div
              key={i}
              className="h-44 animate-pulse rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark"
            />
          ))}
        </div>
      ) : groups.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <Users className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            Задачи не найдены
          </p>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Измените параметры поиска или создайте новую задачу
          </p>
        </div>
      ) : (
        <div className="space-y-5">
          {groups.map((group) => {
            const isCollapsed = Boolean(collapsedIds[group.assignee.id]);
            return (
              <section key={group.assignee.id} className="card-surface overflow-hidden">
                {/* Заголовок сотрудника */}
                <button
                  type="button"
                  onClick={() => toggleGroup(group.assignee.id)}
                  className="flex w-full items-center justify-between gap-4 border-b border-neutral-200/70 bg-neutral-50/70 px-6 py-4 text-left transition-colors hover:bg-neutral-100/70 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:hover:bg-neutral-800/70"
                >
                  <div className="flex items-center gap-3.5">
                    {isCollapsed ? (
                      <ChevronRight className="h-5 w-5 text-neutral-400" />
                    ) : (
                      <ChevronDown className="h-5 w-5 text-neutral-400" />
                    )}
                    <div className="flex h-10 w-10 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                      {getInitials(group.assignee.full_name)}
                    </div>
                    <div>
                      <div className="text-base font-semibold text-neutral-900 dark:text-white">
                        {group.assignee.full_name}
                      </div>
                      <div className="text-xs text-neutral-500 dark:text-neutral-400">
                        @{group.assignee.username}
                      </div>
                    </div>
                  </div>
                  <div className="flex items-center gap-2.5">
                    {group.overdueCount > 0 && (
                      <span className="rounded-lg bg-red-50 px-3 py-1 text-xs font-semibold text-red-700 dark:bg-red-950/60 dark:text-red-300">
                        Просрочено: {group.overdueCount}
                      </span>
                    )}
                    <span className="rounded-lg bg-neutral-200/80 px-3 py-1 text-xs font-semibold text-neutral-700 dark:bg-neutral-800 dark:text-neutral-200">
                      Задач: {group.tasks.length}
                    </span>
                  </div>
                </button>

                {/* Таблица задач сотрудника (отсортирована по дедлайну) */}
                {!isCollapsed && (
                  <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
                    {group.tasks.map((task) => {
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
                          className="grid cursor-pointer grid-cols-[1fr_180px_130px_110px_190px] items-center gap-4 px-6 py-4 transition-colors hover:bg-neutral-50 dark:hover:bg-neutral-800/50"
                        >
                          {/* Заголовок + тип задачи */}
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
                              От: {task.author.full_name} • Начало: {startDateLabel}
                            </div>
                          </div>
                          {/* Статус */}
                          <div className="flex items-center">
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
                              <span
                                className={['h-1.5 w-1.5 rounded-full', priority.dotClass].join(' ')}
                              />
                              {priority.label}
                            </span>
                          </div>
                          {/* Подзадачи */}
                          <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                            {task.checklist_total > 0 ? (
                              <span className="inline-flex items-center gap-1.5 tabular-nums">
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
                )}
              </section>
            );
          })}
        </div>
      )}
    </div>
  );
};
