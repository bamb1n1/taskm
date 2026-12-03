import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  AlertCircle,
  AlertTriangle,
  ArrowRight,
  Plus,
  Search,
  Users,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kanbanApi, tasksApi, usersApi } from '../api/endpoints';
import { useAuth } from '../context/AuthContext';
import type { Column, Task, TaskPriority, UserShort } from '../types';
import {
  PRIORITY_CONFIG,
  extractSurname,
  getDeadlineMeta,
  getInitials,
} from '../utils/taskHelpers';

export interface EmployeeTasksPageProps {
  onSelectTask?: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

interface EmployeeSummary {
  user: UserShort;
  surname: string;
  openTotal: number;
  overdueCount: number;
  byStatus: Array<{ id: number; name: string; color: string; count: number }>;
  byPriority: Record<TaskPriority, number>;
}

const PRIORITY_ORDER: TaskPriority[] = ['critical', 'high', 'medium', 'low'];

export const EmployeeTasksPage: React.FC<EmployeeTasksPageProps> = ({
  onCreateTask,
  refreshKey = 0,
}) => {
  const navigate = useNavigate();
  const { hasPermission } = useAuth();
  const canCreateTask = hasPermission('task:create');

  const [users, setUsers] = useState<UserShort[]>([]);
  const [columns, setColumns] = useState<Column[]>([]);
  const [openTasks, setOpenTasks] = useState<Task[]>([]);
  const [search, setSearch] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadData = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const [usersData, colsData] = await Promise.all([
        usersApi.getDirectory(),
        kanbanApi.listColumns(),
      ]);
      const collected: Task[] = [];
      const pageSize = 200;
      let offset = 0;
      while (true) {
        const res = await tasksApi.list({
          is_closed: false,
          limit: pageSize,
          offset,
        });
        collected.push(...res.items);
        if (collected.length >= res.total || res.items.length < pageSize) {
          break;
        }
        offset += pageSize;
      }
      setUsers(usersData);
      setColumns(colsData.filter((c) => !c.is_closed));
      setOpenTasks(collected);
    } catch (err) {
      setError(
        extractApiErrorMessage(err, 'Не удалось загрузить сводку задач по сотрудникам.')
      );
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    loadData();
  }, [loadData, refreshKey]);

  const summaries = useMemo<EmployeeSummary[]>(() => {
    const tasksByUser = new Map<number, Task[]>();
    for (const t of openTasks) {
      if (!t.assignee) continue;
      const list = tasksByUser.get(t.assignee.id) ?? [];
      list.push(t);
      tasksByUser.set(t.assignee.id, list);
    }

    const query = search.trim().toLowerCase();
    const list: EmployeeSummary[] = users
      .filter((u) => {
        if (!query) return true;
        return (
          u.full_name.toLowerCase().includes(query) ||
          u.username.toLowerCase().includes(query) ||
          (u.role_name ?? '').toLowerCase().includes(query)
        );
      })
      .map((u) => {
        const userTasks = tasksByUser.get(u.id) ?? [];
        const statusCounts = new Map<number, number>();
        const byPriority: Record<TaskPriority, number> = {
          critical: 0,
          high: 0,
          medium: 0,
          low: 0,
        };
        let overdueCount = 0;

        for (const t of userTasks) {
          statusCounts.set(t.status.id, (statusCounts.get(t.status.id) ?? 0) + 1);
          byPriority[t.priority] = (byPriority[t.priority] ?? 0) + 1;
          if (getDeadlineMeta(t.deadline, false).isOverdue) {
            overdueCount += 1;
          }
        }

        const byStatus = columns
          .map((c) => ({
            id: c.id,
            name: c.name,
            color: c.color_hex || '#64748B',
            count: statusCounts.get(c.id) ?? 0,
          }))
          .filter((item) => item.count > 0);

        return {
          user: u,
          surname: extractSurname(u.full_name),
          openTotal: userTasks.length,
          overdueCount,
          byStatus,
          byPriority,
        };
      });

    list.sort((a, b) => {
      const cmp = a.surname.localeCompare(b.surname, 'ru', { sensitivity: 'base' });
      if (cmp !== 0) return cmp;
      return a.user.full_name.localeCompare(b.user.full_name, 'ru', { sensitivity: 'base' });
    });
    return list;
  }, [users, columns, openTasks, search]);

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Задачи по сотрудникам
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Сводка открытых задач по разделам и важности — нажмите на сотрудника, чтобы открыть его список задач
          </p>
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      <div className="card-surface flex items-center justify-between gap-4 p-3.5">
        <div className="relative max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск сотрудника по ФИО, логину или роли..."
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
        <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
          Сотрудников: {summaries.length}
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {isLoading ? (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
          {Array.from({ length: 4 }).map((_, i) => (
            <div
              key={i}
              className="h-44 animate-pulse rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark"
            />
          ))}
        </div>
      ) : summaries.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <Users className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            Сотрудники не найдены
          </p>
        </div>
      ) : (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
          {summaries.map((item) => (
            <button
              key={item.user.id}
              type="button"
              onClick={() => navigate(`/by-employees/${item.user.id}`)}
              className="card-surface group flex flex-col gap-4 p-5 text-left transition-all hover:border-accent/60 hover:shadow-md dark:hover:border-accent-dark/60"
            >
              <div className="flex items-start justify-between gap-3">
                <div className="flex min-w-0 items-center gap-3.5">
                  <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                    {getInitials(item.user.full_name)}
                  </div>
                  <div className="min-w-0">
                    <div className="truncate text-base font-semibold text-neutral-900 group-hover:text-accent dark:text-white dark:group-hover:text-accent-dark">
                      {item.user.full_name}
                    </div>
                    <div className="text-xs text-neutral-500 dark:text-neutral-400">
                      @{item.user.username}
                      {item.user.role_name ? ` • ${item.user.role_name}` : ''}
                    </div>
                  </div>
                </div>
                <div className="flex shrink-0 items-center gap-2">
                  {item.overdueCount > 0 && (
                    <span className="inline-flex items-center gap-1 rounded-lg bg-red-50 px-2.5 py-1 text-xs font-semibold text-red-700 dark:bg-red-950/60 dark:text-red-300">
                      <AlertTriangle className="h-3.5 w-3.5" />
                      {item.overdueCount}
                    </span>
                  )}
                  <span className="rounded-lg bg-neutral-100 px-2.5 py-1 text-xs font-semibold tabular-nums text-neutral-800 dark:bg-neutral-800 dark:text-neutral-200">
                    Открыто: {item.openTotal}
                  </span>
                  <ArrowRight className="h-4 w-4 text-neutral-400 transition-transform group-hover:translate-x-0.5 group-hover:text-accent dark:group-hover:text-accent-dark" />
                </div>
              </div>

              {item.openTotal === 0 ? (
                <div className="rounded-xl bg-neutral-50 px-3.5 py-2.5 text-xs text-neutral-500 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                  Нет открытых задач
                </div>
              ) : (
                <div className="space-y-3">
                  <div>
                    <div className="mb-1.5 text-[11px] font-semibold uppercase tracking-wide text-neutral-400 dark:text-neutral-500">
                      По разделам
                    </div>
                    <div className="flex flex-wrap gap-1.5">
                      {item.byStatus.map((st) => (
                        <span
                          key={st.id}
                          className="inline-flex items-center gap-1.5 rounded-lg border border-neutral-200/80 bg-neutral-50 px-2.5 py-1 text-xs font-medium text-neutral-700 dark:border-neutral-700/80 dark:bg-surface-darkSubtle dark:text-neutral-200"
                        >
                          <span
                            className="h-2 w-2 rounded-full"
                            style={{ backgroundColor: st.color }}
                          />
                          <span>{st.name}:</span>
                          <span className="font-semibold tabular-nums">{st.count}</span>
                        </span>
                      ))}
                    </div>
                  </div>

                  <div>
                    <div className="mb-1.5 text-[11px] font-semibold uppercase tracking-wide text-neutral-400 dark:text-neutral-500">
                      По важности
                    </div>
                    <div className="flex flex-wrap gap-1.5">
                      {PRIORITY_ORDER.filter((p) => item.byPriority[p] > 0).map((p) => {
                        const meta = PRIORITY_CONFIG[p];
                        return (
                          <span
                            key={p}
                            className={[
                              'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-medium',
                              meta.badgeClass,
                            ].join(' ')}
                          >
                            <span className={['h-1.5 w-1.5 rounded-full', meta.dotClass].join(' ')} />
                            <span>{meta.label}:</span>
                            <span className="font-semibold tabular-nums">{item.byPriority[p]}</span>
                          </span>
                        );
                      })}
                    </div>
                  </div>
                </div>
              )}
            </button>
          ))}
        </div>
      )}
    </div>
  );
};
