import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { AlertCircle, AlertTriangle, Calendar, Plus, SlidersHorizontal, X } from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kanbanApi, tagsApi, taskTypesApi, tasksApi, usersApi } from '../api/endpoints';
import {
  BoardFilterBar,
  type BoardFiltersState,
} from '../components/kanban/BoardFilterBar';
import { ColumnManagerModal } from '../components/kanban/ColumnManagerModal';
import { TaskCard } from '../components/kanban/TaskCard';
import { useAuth } from '../context/AuthContext';
import { useBranding } from '../context/BrandingContext';
import type { KanbanBoard, KanbanBoardColumn, Tag, Task, TaskType, UserShort } from '../types';
import { formatDeadlineDate, getDeadlineMeta } from '../utils/taskHelpers';

export interface BoardPageProps {
  onSelectTask: (taskId: number) => void;
  onCreateTask?: (defaultStatusId?: number) => void;
  refreshKey?: number;
}

const INITIAL_FILTERS: BoardFiltersState = {
  q: '',
  assignee_id: '',
  task_type_id: '',
  priority: '',
  tag_ids: [],
  only_overdue: false,
  only_duty: false,
  status_slug: '',
};

interface DragState {
  taskId: number;
  sourceColumnId: number;
}

export const BoardPage: React.FC<BoardPageProps> = ({
  onSelectTask,
  onCreateTask,
  refreshKey = 0,
}) => {
  const { user, isAdmin, isManager, hasPermission } = useAuth();
  const { dutyModuleEnabled } = useBranding();
  const canCreateTask = hasPermission('task:create');
  const canManageColumns = hasPermission('kanban:manage_columns');

  const [board, setBoard] = useState<KanbanBoard | null>(null);
  const [users, setUsers] = useState<UserShort[]>([]);
  const [taskTypes, setTaskTypes] = useState<TaskType[]>([]);
  const [tags, setTags] = useState<Tag[]>([]);
  const [filters, setFilters] = useState<BoardFiltersState>(INITIAL_FILTERS);
  const [debouncedQuery, setDebouncedQuery] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);
  const [isColumnManagerOpen, setIsColumnManagerOpen] = useState(false);
  const [visibleLimits, setVisibleLimits] = useState<Record<number, number>>({});

  // Состояние HTML5 Drag-and-Drop
  const [dragState, setDragState] = useState<DragState | null>(null);
  const [dragOverColumnId, setDragOverColumnId] = useState<number | null>(null);
  const [dropBeforeTaskId, setDropBeforeTaskId] = useState<number | null>(null);

  // Дебаунс строки поиска (250 мс)
  useEffect(() => {
    const timer = window.setTimeout(() => {
      setDebouncedQuery(filters.q.trim());
    }, 250);
    return () => window.clearTimeout(timer);
  }, [filters.q]);

  // Загрузка справочников для фильтров
  useEffect(() => {
    let active = true;
    (async () => {
      try {
        const [usersData, typesData, tagsData] = await Promise.all([
          usersApi.getDirectory(),
          taskTypesApi.list(false),
          tagsApi.list(),
        ]);
        if (!active) return;
        setUsers(usersData);
        setTaskTypes(typesData);
        setTags(tagsData);
      } catch (err) {
        if (active) {
          setErrorBanner(
            extractApiErrorMessage(err, 'Не удалось загрузить справочники фильтров.')
          );
        }
      }
    })();
    return () => {
      active = false;
    };
  }, [refreshKey]);

  // Загрузка канбан-доски с учетом активных фильтров
  const loadBoard = useCallback(async () => {
    try {
      const data = await kanbanApi.getBoard({
        q: debouncedQuery || undefined,
        assignee_id: filters.assignee_id || undefined,
        task_type_id: filters.task_type_id || undefined,
        priority: filters.priority || undefined,
        tag_ids: filters.tag_ids.length > 0 ? filters.tag_ids : undefined,
        only_overdue: filters.only_overdue || undefined,
        only_duty: filters.only_duty || undefined,
        status_slug: filters.status_slug || undefined,
      });
      setBoard(data);
    } catch (err) {
      setErrorBanner(extractApiErrorMessage(err, 'Не удалось загрузить канбан-доску.'));
    } finally {
      setIsLoading(false);
    }
  }, [
    debouncedQuery,
    filters.assignee_id,
    filters.task_type_id,
    filters.priority,
    filters.tag_ids,
    filters.only_overdue,
    filters.only_duty,
    filters.status_slug,
  ]);

  useEffect(() => {
    loadBoard();
  }, [loadBoard, refreshKey]);

  const canMoveTask = useCallback(
    (task: Task): boolean => {
      if (!user) return false;
      if (isAdmin || isManager) return true;
      if (!task.assignee) return false;
      if (dutyModuleEnabled && task.is_duty_task) {
        return Boolean(user.is_current_duty && task.assignee.id === user.id && !task.status.is_closed);
      }
      return task.assignee.id === user.id && !task.status.is_closed;
    },
    [user, isAdmin, isManager, dutyModuleEnabled]
  );

  // Список просроченных открытых задач для блока напоминаний под строкой поиска
  const overdueTasks = useMemo<Task[]>(() => {
    if (!board) return [];
    const list: Task[] = [];
    for (const col of board.columns) {
      if (col.is_closed) continue;
      for (const task of col.tasks) {
        if (getDeadlineMeta(task.deadline, false).isOverdue) {
          list.push(task);
        }
      }
    }
    return list.sort((a, b) => a.deadline.localeCompare(b.deadline) || a.id - b.id);
  }, [board]);

  // =========================================================================
  // HTML5 Drag-and-Drop с оптимистичным обновлением и откатом при ошибке API
  // =========================================================================
  const handleDragStart = (e: React.DragEvent, task: Task) => {
    if (!canMoveTask(task)) {
      e.preventDefault();
      return;
    }
    e.dataTransfer.effectAllowed = 'move';
    e.dataTransfer.setData('text/plain', String(task.id));
    setDragState({ taskId: task.id, sourceColumnId: task.status.id });
    setErrorBanner(null);
  };

  const handleDragEnd = () => {
    setDragState(null);
    setDragOverColumnId(null);
    setDropBeforeTaskId(null);
  };

  const handleDragOverColumn = (e: React.DragEvent, columnId: number) => {
    e.preventDefault();
    e.dataTransfer.dropEffect = 'move';
    if (dragOverColumnId !== columnId) {
      setDragOverColumnId(columnId);
      setDropBeforeTaskId(null);
    }
  };

  const handleDragOverCard = (e: React.DragEvent, targetTask: Task) => {
    e.preventDefault();
    e.stopPropagation();
    e.dataTransfer.dropEffect = 'move';
    if (dragState && dragState.taskId === targetTask.id) {
      return;
    }
    setDragOverColumnId(targetTask.status.id);
    setDropBeforeTaskId(targetTask.id);
  };

  const handleDropOnColumn = async (e: React.DragEvent, targetColumn: KanbanBoardColumn) => {
    e.preventDefault();
    if (!board || !dragState) {
      handleDragEnd();
      return;
    }
    const { taskId, sourceColumnId } = dragState;
    const sourceColumn = board.columns.find((c) => c.id === sourceColumnId);
    const movedTask = sourceColumn?.tasks.find((t) => t.id === taskId);
    if (!sourceColumn || !movedTask) {
      handleDragEnd();
      return;
    }
    const targetTasksWithoutMoved = targetColumn.tasks.filter((t) => t.id !== taskId);
    let targetPosition = targetTasksWithoutMoved.length;
    if (dropBeforeTaskId !== null) {
      const idx = targetTasksWithoutMoved.findIndex((t) => t.id === dropBeforeTaskId);
      if (idx >= 0) {
        targetPosition = idx;
      }
    }
    const isSameColumn = sourceColumnId === targetColumn.id;
    const oldIndex = sourceColumn.tasks.findIndex((t) => t.id === taskId);
    handleDragEnd();
    if (isSameColumn && oldIndex === targetPosition) {
      return;
    }

    // Сохраняем снимок доски для мгновенного отката при ошибке (например, 400 чек-лист / WIP / 403 RBAC)
    const previousBoard = board;
    const updatedTask: Task = {
      ...movedTask,
      status: {
        id: targetColumn.id,
        code: targetColumn.code,
        name: targetColumn.name,
        color_hex: targetColumn.color_hex,
        position: targetColumn.position,
        wip_limit: targetColumn.wip_limit,
        is_closed: targetColumn.is_closed,
        requires_completed_checklist: targetColumn.requires_completed_checklist,
        is_system: targetColumn.is_system,
      },
    };
    const optimisticColumns: KanbanBoardColumn[] = board.columns.map((col) => {
      if (isSameColumn && col.id === targetColumn.id) {
        const nextTasks = [...targetTasksWithoutMoved];
        nextTasks.splice(targetPosition, 0, updatedTask);
        return { ...col, tasks: nextTasks };
      }
      if (col.id === sourceColumnId) {
        const nextTasks = col.tasks.filter((t) => t.id !== taskId);
        const nextCount = Math.max(0, col.tasks_count - 1);
        return {
          ...col,
          tasks: nextTasks,
          tasks_count: nextCount,
          wip_exceeded: col.wip_limit !== null ? nextCount >= col.wip_limit : false,
        };
      }
      if (col.id === targetColumn.id) {
        const nextTasks = [...targetTasksWithoutMoved];
        nextTasks.splice(targetPosition, 0, updatedTask);
        const nextCount = col.tasks_count + 1;
        return {
          ...col,
          tasks: nextTasks,
          tasks_count: nextCount,
          wip_exceeded: col.wip_limit !== null ? nextCount >= col.wip_limit : false,
        };
      }
      return col;
    });
    setBoard({ ...board, columns: optimisticColumns });

    try {
      await kanbanApi.moveTask(taskId, {
        target_status_id: targetColumn.id,
        target_position: targetPosition,
      });
      // Синхронизируем актуальное состояние с сервером (board_order, closed_at, WIP)
      await loadBoard();
    } catch (err) {
      setBoard(previousBoard);
      setErrorBanner(
        extractApiErrorMessage(err, 'Не удалось переместить задачу в выбранную колонку.')
      );
    }
  };

  return (
    <div className="flex h-full flex-col">
      <BoardFilterBar
        filters={filters}
        onChange={setFilters}
        onReset={() => setFilters(INITIAL_FILTERS)}
        users={users}
        taskTypes={taskTypes}
        tags={tags}
        canCreateTask={canCreateTask}
        canManageColumns={canManageColumns}
        onCreateTask={() => onCreateTask?.()}
        onOpenColumnManager={() => setIsColumnManagerOpen(true)}
        dutyModuleEnabled={dutyModuleEnabled}
        onExportCsv={async () => {
          try {
            await tasksApi.exportCsv({
              q: debouncedQuery || undefined,
              assignee_id: filters.assignee_id || undefined,
              task_type_id: filters.task_type_id || undefined,
              priority: filters.priority || undefined,
              tag_ids: filters.tag_ids.length > 0 ? filters.tag_ids : undefined,
              only_overdue: filters.only_overdue || undefined,
              only_duty: filters.only_duty || undefined,
              status_slug: filters.status_slug || undefined,
            });
          } catch (err) {
            setErrorBanner(extractApiErrorMessage(err, 'Не удалось выгрузить задачи в CSV.'));
          }
        }}
      />

      {/* Область просроченных задач (напоминание под строкой поиска) */}
      {overdueTasks.length > 0 && (
        <section
          aria-label="Просроченные задачи"
          className="mt-4 rounded-2xl border border-red-200/90 bg-red-50/70 p-4 dark:border-red-900/60 dark:bg-red-950/25"
        >
          <div className="mb-3 flex items-center justify-between gap-2">
            <div className="flex items-center gap-2 text-sm font-semibold text-red-700 dark:text-red-300">
              <AlertTriangle className="h-4 w-4 shrink-0" />
              <span>Просроченные задачи ({overdueTasks.length})</span>
            </div>
          </div>
          <div className="grid max-h-[220px] grid-cols-1 gap-2.5 overflow-y-auto pr-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
            {overdueTasks.map((task) => (
              <button
                key={task.id}
                type="button"
                onClick={() => onSelectTask(task.id)}
                className="flex flex-col gap-1.5 rounded-xl border border-red-200/80 bg-white p-3 text-left transition-colors hover:border-red-400 hover:bg-red-50/30 dark:border-red-900/50 dark:bg-surface-dark dark:hover:border-red-700"
              >
                <div className="flex items-start justify-between gap-2">
                  <span
                    className="line-clamp-1 text-sm font-semibold text-neutral-900 dark:text-white"
                    title={task.title}
                  >
                    {task.title}
                  </span>
                  <span className="inline-flex shrink-0 items-center gap-1 rounded-md bg-red-100 px-2 py-0.5 text-[11px] font-semibold tabular-nums text-red-700 dark:bg-red-950/80 dark:text-red-300">
                    <Calendar className="h-3 w-3" />
                    {formatDeadlineDate(task.deadline)}
                  </span>
                </div>
                <div className="flex flex-col gap-0.5 text-xs text-neutral-600 dark:text-neutral-400">
                  <span className="truncate">
                    От кого:{' '}
                    <span className="font-medium text-neutral-800 dark:text-neutral-200">
                      {task.author.full_name}
                    </span>
                  </span>
                  <span className="truncate">
                    Кому:{' '}
                    <span className="font-medium text-neutral-800 dark:text-neutral-200">
                      {task.assignee?.full_name ?? 'Не назначен'}
                    </span>
                  </span>
                </div>
              </button>
            ))}
          </div>
        </section>
      )}

      {/* Баннер ошибок (WIP-лимит, невыполненный чек-лист, нехватка прав) */}
      {errorBanner && (
        <div className="mb-5 mt-5 flex items-center justify-between gap-3 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <div className="flex items-center gap-2.5">
            <AlertCircle className="h-5 w-5 shrink-0" />
            <span>{errorBanner}</span>
          </div>
          <button
            type="button"
            onClick={() => setErrorBanner(null)}
            aria-label="Скрыть уведомление"
            className="flex h-8 w-8 items-center justify-center rounded-lg hover:bg-red-100 dark:hover:bg-red-900/50"
          >
            <X className="h-4 w-4" />
          </button>
        </div>
      )}

      {/* Сетка колонок канбана */}
      {isLoading ? (
        <div className="mt-5 grid grid-cols-5 gap-5">
          {Array.from({ length: 5 }).map((_, idx) => (
            <div
              key={idx}
              className="h-[520px] animate-pulse rounded-2xl border border-neutral-200/70 bg-white/70 p-4 dark:border-neutral-800 dark:bg-surface-dark/60"
            />
          ))}
        </div>
      ) : !board || board.columns.length === 0 ? (
        <div className="card-surface mt-5 flex flex-col items-center justify-center py-20 text-center">
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            На доске пока нет колонок
          </p>
          {canManageColumns && (
            <button
              type="button"
              onClick={() => setIsColumnManagerOpen(true)}
              className="btn-primary mt-4"
            >
              Настроить колонки
            </button>
          )}
        </div>
      ) : (
        <div className="mt-5 flex flex-1 gap-5 overflow-x-auto pb-4">
          {board.columns.map((column) => {
            const isOver = dragOverColumnId === column.id;
            const hasWip = column.wip_limit !== null;
            const isWipAlert =
              hasWip && column.wip_limit !== null && column.tasks_count >= column.wip_limit;
            const cutoffMs = Date.now() - 14 * 24 * 60 * 60 * 1000;
            const orderedTasks = column.is_closed
              ? column.tasks
                  .filter((t) => {
                    const raw = t.closed_at || t.updated_at || t.created_at;
                    const normalized = raw.endsWith('Z') || raw.includes('+') ? raw : `${raw}Z`;
                    const ts = Date.parse(normalized);
                    return Number.isNaN(ts) || ts >= cutoffMs;
                  })
                  .sort((a, b) => {
                    const dateA = a.closed_at || a.updated_at || a.created_at;
                    const dateB = b.closed_at || b.updated_at || b.created_at;
                    return dateB.localeCompare(dateA) || b.id - a.id;
                  })
              : column.tasks;
            const visibleLimit = visibleLimits[column.id] ?? 10;
            const visibleTasks = orderedTasks.slice(0, visibleLimit);
            const remainingCount = Math.max(0, orderedTasks.length - visibleLimit);
            const nextBatchCount = Math.min(10, remainingCount);
            return (
              <section
                key={column.id}
                onDragOver={(e) => handleDragOverColumn(e, column.id)}
                onDrop={(e) => handleDropOnColumn(e, column)}
                className={[
                  'flex w-[332px] shrink-0 flex-col rounded-2xl border transition-colors',
                  isOver
                    ? 'border-accent bg-accent/5 dark:border-accent-dark dark:bg-accent-dark/10'
                    : isWipAlert
                      ? 'border-red-300/90 bg-red-50/40 dark:border-red-900/70 dark:bg-red-950/15'
                      : 'border-neutral-200/80 bg-neutral-100/70 dark:border-neutral-800/90 dark:bg-surface-dark/50',
                ].join(' ')}
              >
                {/* Шапка колонки */}
                <div
                  className={[
                    'flex items-center justify-between gap-2 rounded-t-2xl border-b px-4 py-3.5',
                    isWipAlert
                      ? 'border-red-200/80 bg-red-50/80 dark:border-red-900/60 dark:bg-red-950/35'
                      : 'border-neutral-200/70 bg-white/80 dark:border-neutral-800 dark:bg-surface-dark',
                  ].join(' ')}
                >
                  <div className="flex min-w-0 items-center gap-2.5">
                    <span
                      className="h-3 w-3 shrink-0 rounded-full"
                      style={{ backgroundColor: column.color_hex || '#64748B' }}
                    />
                    <h2
                      className="truncate text-sm font-semibold text-neutral-900 dark:text-white"
                      title={column.name}
                    >
                      {column.name}
                    </h2>
                  </div>
                  <div className="flex shrink-0 items-center gap-1.5">
                    {/* Индикатор количества и WIP-лимита */}
                    <span
                      title={
                        hasWip
                          ? `Задач в колонке: ${column.tasks_count} из ${column.wip_limit} (WIP-лимит)`
                          : `Задач в колонке: ${column.tasks_count}`
                      }
                      className={[
                        'inline-flex items-center rounded-lg px-2.5 py-1 text-xs font-semibold tabular-nums',
                        isWipAlert
                          ? 'bg-red-600 text-white dark:bg-red-500'
                          : 'bg-neutral-100 text-neutral-700 dark:bg-neutral-800 dark:text-neutral-300',
                      ].join(' ')}
                    >
                      {hasWip ? `${column.tasks_count} / ${column.wip_limit}` : column.tasks_count}
                    </span>
                    {canManageColumns && (
                      <button
                        type="button"
                        onClick={() => setIsColumnManagerOpen(true)}
                        title="Настроить колонки и WIP-лимиты"
                        className="flex h-8 w-8 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
                      >
                        <SlidersHorizontal className="h-3.5 w-3.5" />
                      </button>
                    )}
                  </div>
                </div>

                {/* Список карточек колонки */}
                <div className="flex-1 space-y-3 overflow-y-auto p-3.5">
                  {visibleTasks.length === 0 ? (
                    <div className="flex h-28 items-center justify-center rounded-xl border border-dashed border-neutral-300/80 px-4 text-center text-xs text-neutral-400 dark:border-neutral-700/80 dark:text-neutral-500">
                      {isOver ? 'Отпустите карточку здесь' : 'Нет задач'}
                    </div>
                  ) : (
                    <>
                      {visibleTasks.map((task) => (
                        <TaskCard
                          key={task.id}
                          task={task}
                          canDrag={canMoveTask(task)}
                          isDragging={dragState?.taskId === task.id}
                          isDropTargetBefore={
                            dragOverColumnId === column.id && dropBeforeTaskId === task.id
                          }
                          onClick={onSelectTask}
                          onDragStart={handleDragStart}
                          onDragEnd={handleDragEnd}
                          onDragOverCard={handleDragOverCard}
                        />
                      ))}
                      {remainingCount > 0 && (
                        <button
                          type="button"
                          onClick={() =>
                            setVisibleLimits((prev) => ({
                              ...prev,
                              [column.id]: (prev[column.id] ?? 10) + 10,
                            }))
                          }
                          className="flex h-10 w-full items-center justify-center rounded-xl border border-neutral-200/90 bg-white text-xs font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:bg-neutral-800"
                        >
                          {`Показать ещё ${nextBatchCount} (осталось ${remainingCount})`}
                        </button>
                      )}
                      {visibleLimit > 10 && orderedTasks.length > 10 && (
                        <button
                          type="button"
                          onClick={() =>
                            setVisibleLimits((prev) => ({
                              ...prev,
                              [column.id]: 10,
                            }))
                          }
                          className="flex h-9 w-full items-center justify-center rounded-xl text-xs font-medium text-neutral-500 transition-colors hover:bg-neutral-200/60 hover:text-neutral-800 dark:text-neutral-400 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
                        >
                          Свернуть до 10
                        </button>
                      )}
                    </>
                  )}
                </div>

                {/* Быстрое создание задачи в открытой колонке */}
                {canCreateTask && !column.is_closed && (
                  <div className="border-t border-neutral-200/70 p-2.5 dark:border-neutral-800">
                    <button
                      type="button"
                      onClick={() => onCreateTask?.(column.id)}
                      className="flex h-10 w-full items-center justify-center gap-1.5 rounded-xl text-xs font-medium text-neutral-600 transition-colors hover:bg-white hover:text-neutral-900 dark:text-neutral-400 dark:hover:bg-neutral-800 dark:hover:text-white"
                    >
                      <Plus className="h-4 w-4" />
                      <span>Добавить задачу</span>
                    </button>
                  </div>
                )}
              </section>
            );
          })}
        </div>
      )}

      {/* Модалка управления колонками (Администратор / Руководитель) */}
      {canManageColumns && (
        <ColumnManagerModal
          isOpen={isColumnManagerOpen}
          columns={board?.columns ?? []}
          onClose={() => setIsColumnManagerOpen(false)}
          onColumnsChanged={loadBoard}
        />
      )}
    </div>
  );
};
