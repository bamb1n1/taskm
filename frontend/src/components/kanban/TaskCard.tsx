import React from 'react';
import { Calendar, CheckSquare, MessageSquare, Paperclip, Repeat, Shield } from 'lucide-react';
import { useBranding } from '../../context/BrandingContext';
import type { Task } from '../../types';
import {
  PRIORITY_CONFIG,
  formatTaskStartDate,
  getDeadlineMeta,
  getInitials,
} from '../../utils/taskHelpers';

interface TaskCardProps {
  task: Task;
  canDrag?: boolean;
  isDragging?: boolean;
  isDropTargetBefore?: boolean;
  onClick: (taskId: number) => void;
  onDragStart: (e: React.DragEvent, task: Task) => void;
  onDragEnd: () => void;
  onDragOverCard: (e: React.DragEvent, task: Task) => void;
}

export const TaskCard: React.FC<TaskCardProps> = ({
  task,
  canDrag = true,
  isDragging = false,
  isDropTargetBefore = false,
  onClick,
  onDragStart,
  onDragEnd,
  onDragOverCard,
}) => {
  const { dutyModuleEnabled } = useBranding();
  const priority = PRIORITY_CONFIG[task.priority];
  const assigneeName = task.assignee?.full_name ?? 'Не назначен';
  const deadlineMeta = getDeadlineMeta(task.deadline, task.status.is_closed);
  const startDateLabel = formatTaskStartDate(task);
  const hasChecklist = task.checklist_total > 0;
  const checklistDone = hasChecklist && task.checklist_completed === task.checklist_total;

  return (
    <div className="relative">
      {isDropTargetBefore && (
        <div className="mb-2 h-1 rounded-full bg-accent dark:bg-accent-dark" />
      )}
      <div
        draggable={canDrag}
        onDragStart={(e) => {
          if (!canDrag) {
            e.preventDefault();
            return;
          }
          onDragStart(e, task);
        }}
        onDragEnd={onDragEnd}
        onDragOver={(e) => onDragOverCard(e, task)}
        onClick={() => onClick(task.id)}
        role="button"
        tabIndex={0}
        onKeyDown={(e) => {
          if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault();
            onClick(task.id);
          }
        }}
        className={[
          'group cursor-pointer select-none rounded-2xl border bg-white p-4 transition-all duration-150',
          'border-neutral-200/90 shadow-macos hover:border-neutral-300 hover:shadow-md',
          'dark:border-neutral-800 dark:bg-surface-dark dark:shadow-none dark:hover:border-neutral-700',
          isDragging ? 'scale-[0.98] opacity-40 ring-2 ring-accent/40' : '',
        ].join(' ')}
      >
        {/* Верхняя строка: цветной бейдж типа задачи + приоритет */}
        <div className="mb-2.5 flex items-center justify-between gap-2">
          <span
            className="inline-flex max-w-[180px] items-center gap-1.5 truncate rounded-lg px-2.5 py-1 text-xs font-medium"
            style={{
              backgroundColor: `${task.task_type.color_hex}18`,
              color: task.task_type.color_hex,
            }}
          >
            <span
              className="h-2 w-2 shrink-0 rounded-full"
              style={{ backgroundColor: task.task_type.color_hex }}
            />
            <span className="truncate">{task.task_type.name}</span>
          </span>
          <span
            className={[
              'inline-flex shrink-0 items-center gap-1.5 rounded-lg px-2 py-1 text-xs font-medium',
              priority.badgeClass,
            ].join(' ')}
          >
            <span className={['h-1.5 w-1.5 rounded-full', priority.dotClass].join(' ')} />
            {priority.label}
          </span>
        </div>

        {/* Заголовок задачи */}
        <h3 className="mb-3 line-clamp-2 text-[15px] font-semibold leading-snug text-neutral-900 group-hover:text-accent dark:text-neutral-100 dark:group-hover:text-accent-dark">
          {task.title}
        </h3>

        {/* Теги (если есть) */}
        {task.tags.length > 0 && (
          <div className="mb-3 flex flex-wrap gap-1.5">
            {task.tags.slice(0, 3).map((tag) => (
              <span
                key={tag.id}
                className="inline-flex items-center rounded-md px-2 py-0.5 text-[11px] font-medium"
                style={{ backgroundColor: `${tag.color_hex}1A`, color: tag.color_hex }}
              >
                #{tag.name}
              </span>
            ))}
            {task.tags.length > 3 && (
              <span className="rounded-md bg-neutral-100 px-2 py-0.5 text-[11px] font-medium text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400">
                +{task.tags.length - 3}
              </span>
            )}
          </div>
        )}

        {/* Прогресс подзадач (чек-лист) */}
        {hasChecklist && (
          <div className="mb-3">
            <div className="mb-1 flex items-center justify-between text-xs">
              <span
                className={[
                  'inline-flex items-center gap-1.5 font-medium',
                  checklistDone
                    ? 'text-emerald-600 dark:text-emerald-400'
                    : 'text-neutral-600 dark:text-neutral-400',
                ].join(' ')}
              >
                <CheckSquare className="h-3.5 w-3.5" />
                Подзадачи
              </span>
              <span
                className={[
                  'font-semibold tabular-nums',
                  checklistDone
                    ? 'text-emerald-600 dark:text-emerald-400'
                    : 'text-neutral-700 dark:text-neutral-300',
                ].join(' ')}
              >
                {task.checklist_completed}/{task.checklist_total}
              </span>
            </div>
            <div className="h-1.5 w-full overflow-hidden rounded-full bg-neutral-100 dark:bg-neutral-800">
              <div
                className={[
                  'h-full rounded-full transition-all duration-200',
                  checklistDone ? 'bg-emerald-500' : 'bg-accent dark:bg-accent-dark',
                ].join(' ')}
                style={{
                  width: `${Math.round((task.checklist_completed / task.checklist_total) * 100)}%`,
                }}
              />
            </div>
          </div>
        )}

        {/* Нижняя строка: исполнитель + дедлайн + счетчики */}
        <div className="flex items-center justify-between gap-2 border-t border-neutral-100 pt-3 dark:border-neutral-800/80">
          <div
            className="flex min-w-0 items-center gap-2"
            title={`Исполнитель: ${assigneeName} • Начало: ${startDateLabel}`}
          >
            <div className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-[11px] font-semibold text-white dark:bg-neutral-200 dark:text-neutral-900">
              {task.assignee ? getInitials(task.assignee.full_name) : '?'}
            </div>
            <span className="truncate text-xs font-medium text-neutral-700 dark:text-neutral-300">
              {assigneeName}
            </span>
            {dutyModuleEnabled && task.is_duty_task && (
              <span
                title="Дежурная задача"
                className="inline-flex shrink-0 items-center gap-0.5 rounded-md bg-indigo-50 px-1.5 py-0.5 text-[10px] font-semibold text-indigo-700 dark:bg-indigo-950/60 dark:text-indigo-300"
              >
                <Shield className="h-2.5 w-2.5" />
                Деж.
              </span>
            )}
            {task.recurring_rule_id !== null && (
              <span
                title="Создана автоматически по правилу повторения"
                className="inline-flex shrink-0 items-center gap-0.5 rounded-md bg-sky-50 px-1.5 py-0.5 text-[10px] font-semibold text-sky-700 dark:bg-sky-950/60 dark:text-sky-300"
              >
                <Repeat className="h-2.5 w-2.5" />
              </span>
            )}
          </div>
          <div className="flex shrink-0 items-center gap-2">
            {task.attachments_count > 0 && (
              <span
                className="inline-flex items-center gap-1 text-xs text-neutral-400 dark:text-neutral-500"
                title="Вложения"
              >
                <Paperclip className="h-3.5 w-3.5" />
                {task.attachments_count}
              </span>
            )}
            {task.comments_count > 0 && (
              <span
                className="inline-flex items-center gap-1 text-xs text-neutral-400 dark:text-neutral-500"
                title="Комментарии"
              >
                <MessageSquare className="h-3.5 w-3.5" />
                {task.comments_count}
              </span>
            )}
            <span
              title={`Дата начала: ${startDateLabel} • Дедлайн: ${deadlineMeta.formatted}`}
              className={[
                'inline-flex items-center gap-1 rounded-lg px-2 py-1 text-xs font-medium tabular-nums',
                deadlineMeta.badgeClass,
              ].join(' ')}
            >
              <Calendar className="h-3.5 w-3.5 shrink-0" />
              {deadlineMeta.formatted}
            </span>
          </div>
        </div>
      </div>
    </div>
  );
};
