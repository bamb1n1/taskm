import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import {
  AlertCircle,
  AlertTriangle,
  ArrowLeft,
  Calendar,
  CheckCircle2,
  CheckSquare,
  ChevronLeft,
  ChevronRight,
  Clock,
  Plus,
  Search,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { tasksApi, usersApi } from '../api/endpoints';
import { useAuth } from '../context/AuthContext';
import type { Task, UserShort } from '../types';
import {
  PRIORITY_CONFIG,
  formatTaskStartDate,
  getDeadlineMeta,
  getInitials,
} from '../utils/taskHelpers';

export interface EmployeeDetailTasksPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: () => void;
  refreshKey?: number;
}

type SortMode = 'deadline' | 'created_at';
const PAGE_SIZE = 10;

export const EmployeeDetailTasksPage: React.FC<EmployeeDetailTasksPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { userId } = useParams<{ userId: string }>();
  const numericUserId = Number(userId);
  const navigate = useNavigate();
  const { hasPermission } = useAuth();
  const canCreateTask = hasPermission('task:create');

  const [employee, setEmployee] = useState<UserShort | null>(null);
  const [tasks, setTasks] = useState<Task[]>([]);
  const [includeClosed, setIncludeClosed] = useState(false);
  const [sortMode, setSortMode] = useState<SortMode>('deadline');
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadEmployeeAndTasks = useCallback(async () => {
    if (!Number.isInteger(numericUserId) || numericUserId <= 0) {
      setError('Некорректный идентификатор сотрудника.');
      setIsLoading(false);
      return;
    }
    setIsLoading(true);
    setError(null);
    try {
      const directory = await usersApi.getDirectory();
      const found = directory.find((u) => u.id === numericUserId) ?? null;
      setEmployee(found);

      const collected: Task[] = [];
      const fetchSize = 200;
      let offset = 0;
      while (true) {
        const res = await tasksApi.list({
          assignee_id: numericUserId,
          is_closed: includeClosed ? undefined : false,
          include_old_closed: includeClosed ? true : undefined,
          limit: fetchSize,
          offset,
        });
        collected.push(...res.items);
        if (collected.length >= res.total || res.items.length < fetchSize) {
          break;
        }
        offset += fetchSize;
      }
      setTasks(collected);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить задачи сотрудника.'));
    } finally {
      setIsLoading(false);
    }
  }, [numericUserId, includeClosed]);

  useEffect(() => {
    loadEmployeeAndTasks();
  }, [loadEmployeeAndTasks, refreshKey]);

  useEffect(() => {
    setPage(1);
  }, [search, includeClosed, sortMode, numericUserId]);

  const sortedTasks = useMemo(() => {
    const query = search.trim().toLowerCase();
    const filtered = query
      ? tasks.filter(
          (t) =>
            t.title.toLowerCase().includes(query) ||
            t.task_type.name.toLowerCase().includes(query) ||
            t.status.name.toLowerCase().includes(query)
        )
      : tasks;

    return [...filtered].sort((a, b) => {
      const aOverdue = getDeadlineMeta(a.deadline, a.status.is_closed).isOverdue;
      const bOverdue = getDeadlineMeta(b.deadline, b.status.is_closed).isOverdue;
      if (aOverdue !== bOverdue) return aOverdue ? -1 : 1;

      if (sortMode === 'created_at') {
        const cmp = b.created_at.localeCompare(a.created_at);
        if (cmp !== 0) return cmp;
        return b.id - a.id;
      }
      const cmp = a.deadline.localeCompare(b.deadline);
      if (cmp !== 0) return cmp;
      return a.id - b.id;
    });
  }, [tasks, search, sortMode]);

  const totalPages = Math.max(1, Math.ceil(sortedTasks.length / PAGE_SIZE));
  const safePage = Math.min(page, totalPages);
  const pageTasks = sortedTasks.slice((safePage - 1) * PAGE_SIZE, safePage * PAGE_SIZE);
  const overdueCount = useMemo(
    () => sortedTasks.filter((t) => getDeadlineMeta(t.deadline, t.status.is_closed).isOverdue).length,
    [sortedTasks]
  );

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div className="flex items-center gap-3.5">
          <button
            type="button"
            onClick={() => navigate('/by-employees')}
            className="btn-secondary h-10 px-3.5"
          >
            <ArrowLeft className="h-4 w-4" />
            <span>Сотрудники</span>
          </button>
          {employee && (
            <div className="flex items-center gap-3">
              <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                {getInitials(employee.full_name)}
              </div>
              <div>
                <h1 className="text-xl font-semibold tracking-tight text-neutral-900 dark:text-white">
                  {employee.full_name}
                </h1>
                <p className="text-xs text-neutral-500 dark:text-neutral-400">
                  @{employee.username}
                  {employee.role_name ? ` • ${employee.role_name}` : ''} • Найдено задач:{' '}
                  {sortedTasks.length}
                  {overdueCount > 0 ? ` • Просрочено: ${overdueCount}` : ''}
                </p>
              </div>
            </div>
          )}
        </div>
        {canCreateTask && (
          <button type="button" onClick={() => onCreateTask?.()} className="btn-primary px-6">
            <Plus className="h-5 w-5" />
            <span>Новая задача</span>
          </button>
        )}
      </div>

      <div className="card-surface flex flex-wrap items-center justify-between gap-3 p-3.5">
        <div className="relative min-w-[240px] max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск по названию, типу или статусу..."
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
          <div className="flex items-center gap-1 rounded-xl bg-surface-lightMuted p-1 dark:bg-surface-darkSubtle">
            <button
              type="button"
              onClick={() => setSortMode('deadline')}
              className={[
                'flex h-9 items-center gap-1.5 rounded-lg px-3.5 text-xs font-medium transition-colors',
                sortMode === 'deadline'
                  ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                  : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
              ].join(' ')}
            >
              <Calendar className="h-3.5 w-3.5" />
              <span>По дедлайну</span>
            </button>
            <button
              type="button"
              onClick={() => setSortMode('created_at')}
              className={[
                'flex h-9 items-center gap-1.5 rounded-lg px-3.5 text-xs font-medium transition-colors',
                sortMode === 'created_at'
                  ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                  : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
              ].join(' ')}
            >
              <Clock className="h-3.5 w-3.5" />
              <span>По дате создания</span>
            </button>
          </div>

          <label className="flex h-11 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-4 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
            <input
              type="checkbox"
              checked={includeClosed}
              onChange={(e) => setIncludeClosed(e.target.checked)}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Включить закрытые задачи</span>
          </label>
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {isLoading ? (
        <div className="space-y-3">
          {Array.from({ length: 5 }).map((_, i) => (
            <div
              key={i}
              className="h-20 animate-pulse rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark"
            />
          ))}
        </div>
      ) : pageTasks.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <CheckCircle2 className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            Задачи не найдены
          </p>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            {includeClosed
              ? 'У сотрудника нет задач по заданным условиям'
              : 'Нет открытых задач — попробуйте включить чекбокс «Включить закрытые задачи»'}
          </p>
        </div>
      ) : (
        <div className="space-y-4">
          <div className="card-surface overflow-hidden">
            <div className="grid grid-cols-[1fr_180px_130px_100px_190px] gap-4 border-b border-neutral-200/80 bg-neutral-50/80 px-6 py-3 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
              <div>Задача</div>
              <div>Статус</div>
              <div>Важность</div>
              <div>Подзадачи</div>
              <div className="text-right">Дедлайн</div>
            </div>
            <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
              {pageTasks.map((task) => {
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
                    className={[
                      'grid cursor-pointer grid-cols-[1fr_180px_130px_100px_190px] items-center gap-4 px-6 py-4 transition-colors',
                      deadlineMeta.isOverdue
                        ? 'bg-red-50/75 hover:bg-red-100/70 dark:bg-red-950/30 dark:hover:bg-red-950/50'
                        : 'hover:bg-neutral-50 dark:hover:bg-neutral-800/50',
                    ].join(' ')}
                  >
                    <div className="min-w-0">
                      <div className="flex items-center gap-2.5">
                        {deadlineMeta.isOverdue && (
                          <span title="Просрочена" className="inline-flex shrink-0">
                            <AlertTriangle className="h-4 w-4 text-red-600 dark:text-red-400" />
                          </span>
                        )}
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
                        <span
                          className={[
                            'truncate text-sm font-semibold',
                            deadlineMeta.isOverdue
                              ? 'text-red-900 dark:text-red-200'
                              : 'text-neutral-900 dark:text-white',
                          ].join(' ')}
                        >
                          {task.title}
                        </span>
                      </div>
                      <div className="mt-1 flex items-center gap-2 text-xs text-neutral-500 dark:text-neutral-400">
                        <span>От кого: {task.author.full_name}</span>
                        <span>•</span>
                        <span>Создана: {startDateLabel}</span>
                      </div>
                    </div>

                    <div>
                      <span className="inline-flex max-w-full items-center gap-2 truncate rounded-lg border border-neutral-200/80 bg-white px-2.5 py-1 text-xs font-medium text-neutral-700 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200">
                        <span
                          className="h-2 w-2 shrink-0 rounded-full"
                          style={{ backgroundColor: task.status.color_hex || '#64748B' }}
                        />
                        <span className="truncate">{task.status.name}</span>
                      </span>
                    </div>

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

          {totalPages > 1 && (
            <div className="flex items-center justify-between gap-4">
              <div className="text-xs text-neutral-500 dark:text-neutral-400">
                Страница {safePage} из {totalPages} (всего задач: {sortedTasks.length})
              </div>
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  disabled={safePage <= 1}
                  onClick={() => setPage((p) => Math.max(1, p - 1))}
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  <ChevronLeft className="h-4 w-4" />
                  <span>Назад</span>
                </button>
                <button
                  type="button"
                  disabled={safePage >= totalPages}
                  onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  <span>Вперёд</span>
                  <ChevronRight className="h-4 w-4" />
                </button>
              </div>
            </div>
          )}
        </div>
      )}
    </div>
  );
};
