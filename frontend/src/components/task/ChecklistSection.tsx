import React, { useState } from 'react';
import {
  AlertTriangle,
  Check,
  CheckCircle2,
  CheckSquare,
  Plus,
  Trash2,
} from 'lucide-react';
import type { Subtask } from '../../types';

export interface LocalChecklistDraft {
  tempId: string;
  title: string;
}

interface ChecklistSectionProps {
  /** Режим создания задачи (храним пункты локально до отправки POST /tasks) */
  isCreateMode: boolean;
  items: Subtask[];
  draftItems: LocalChecklistDraft[];
  isTaskClosedWithChecklistLock: boolean;
  canModify?: boolean;
  canDelete?: boolean;
  busy?: boolean;
  onAddItem: (title: string) => Promise<boolean | void> | boolean | void;
  onToggleItem: (item: Subtask) => Promise<void> | void;
  onDeleteItem: (itemId: number) => Promise<void> | void;
  onRemoveDraftItem: (tempId: string) => void;
}

export const ChecklistSection: React.FC<ChecklistSectionProps> = ({
  isCreateMode,
  items,
  draftItems,
  isTaskClosedWithChecklistLock,
  canModify = true,
  canDelete = true,
  busy = false,
  onAddItem,
  onToggleItem,
  onDeleteItem,
  onRemoveDraftItem,
}) => {
  const [newTitle, setNewTitle] = useState('');

  const totalCount = isCreateMode ? draftItems.length : items.length;
  const completedCount = isCreateMode ? 0 : items.filter((item) => item.is_completed).length;
  const incompleteCount = totalCount - completedCount;
  const progressPercent = totalCount > 0 ? Math.round((completedCount / totalCount) * 100) : 0;

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    e.stopPropagation();
    const trimmed = newTitle.trim();
    if (!trimmed || !canModify) return;
    const ok = await onAddItem(trimmed);
    if (ok !== false) {
      setNewTitle('');
    }
  };

  return (
    <section className="rounded-2xl border border-neutral-200/80 bg-white p-5 dark:border-neutral-800 dark:bg-surface-dark">
      {/* Заголовок + счетчик */}
      <div className="mb-3 flex items-center justify-between gap-3">
        <h3 className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
          <CheckSquare className="h-4 w-4 text-neutral-500 dark:text-neutral-400" />
          Чек-лист (подзадачи)
        </h3>
        {totalCount > 0 && (
          <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
            Выполнено: {completedCount} из {totalCount} ({progressPercent}%)
          </span>
        )}
      </div>

      {/* Прогресс-бар */}
      {totalCount > 0 && (
        <div className="mb-3.5 h-2 w-full overflow-hidden rounded-full bg-neutral-100 dark:bg-neutral-800">
          <div
            className={[
              'h-full rounded-full transition-all duration-200',
              incompleteCount === 0 ? 'bg-emerald-500' : 'bg-accent dark:bg-accent-dark',
            ].join(' ')}
            style={{ width: `${progressPercent}%` }}
          />
        </div>
      )}

      {/* Наглядный баннер блокировки закрытия */}
      {totalCount > 0 && incompleteCount > 0 && (
        <div className="mb-4 flex items-start gap-2.5 rounded-xl border border-amber-200/90 bg-amber-50/90 px-3.5 py-2.5 text-xs font-medium text-amber-800 dark:border-amber-900/60 dark:bg-amber-950/35 dark:text-amber-300">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>
            Незавершённые подзадачи ({incompleteCount}) блокируют перевод задачи в статус
            «Закрыта». Отметьте все пункты выполненными для успешного закрытия.
          </span>
        </div>
      )}
      {!isCreateMode && totalCount > 0 && incompleteCount === 0 && (
        <div className="mb-4 flex items-center gap-2 rounded-xl border border-emerald-200/80 bg-emerald-50/80 px-3.5 py-2.5 text-xs font-medium text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/35 dark:text-emerald-300">
          <CheckCircle2 className="h-4 w-4 shrink-0" />
          <span>Все пункты чек-листа выполнены — перевод в статус «Закрыта» разблокирован.</span>
        </div>
      )}

      {/* Список пунктов */}
      <div className="space-y-2">
        {isCreateMode ? (
          draftItems.length === 0 ? (
            <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">
              Добавьте подзадачи, которые нужно выполнить перед закрытием задачи.
            </p>
          ) : (
            draftItems.map((draft) => (
              <div
                key={draft.tempId}
                className="flex items-center justify-between gap-3 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="flex min-w-0 items-center gap-3">
                  <span className="flex h-5 w-5 shrink-0 items-center justify-center rounded-md border border-neutral-300 bg-white dark:border-neutral-600 dark:bg-surface-darkSubtle" />
                  <span className="truncate text-sm text-neutral-800 dark:text-neutral-200">
                    {draft.title}
                  </span>
                </div>
                <button
                  type="button"
                  onClick={() => onRemoveDraftItem(draft.tempId)}
                  aria-label="Удалить пункт"
                  className="flex h-8 w-8 shrink-0 items-center justify-center rounded-lg text-neutral-400 hover:bg-red-50 hover:text-red-600 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                >
                  <Trash2 className="h-4 w-4" />
                </button>
              </div>
            ))
          )
        ) : items.length === 0 ? (
          <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">Подзадач пока нет.</p>
        ) : (
          items.map((item) => {
            const disableUncheck = item.is_completed && isTaskClosedWithChecklistLock;
            return (
              <div
                key={item.id}
                className={[
                  'flex items-center justify-between gap-3 rounded-xl border px-3.5 py-2.5 transition-colors',
                  item.is_completed
                    ? 'border-neutral-200/60 bg-neutral-50/60 dark:border-neutral-800/70 dark:bg-surface-dark/60'
                    : 'border-neutral-200/90 bg-white dark:border-neutral-700/80 dark:bg-surface-dark',
                ].join(' ')}
              >
                <button
                  type="button"
                  disabled={busy || disableUncheck || !canModify}
                  onClick={() => onToggleItem(item)}
                  title={
                    disableUncheck
                      ? 'Нельзя снять отметку у закрытой задачи'
                      : 'Отметить выполнение'
                  }
                  className="flex min-w-0 flex-1 items-center gap-3 text-left disabled:cursor-not-allowed"
                >
                  <span
                    className={[
                      'flex h-5 w-5 shrink-0 items-center justify-center rounded-md border transition-colors',
                      item.is_completed
                        ? 'border-emerald-500 bg-emerald-500 text-white'
                        : 'border-neutral-300 bg-white hover:border-accent dark:border-neutral-600 dark:bg-surface-darkSubtle',
                    ].join(' ')}
                  >
                    {item.is_completed && <Check className="h-3.5 w-3.5 stroke-[3]" />}
                  </span>
                  <div className="min-w-0">
                    <div
                      className={[
                        'truncate text-sm',
                        item.is_completed
                          ? 'text-neutral-400 line-through dark:text-neutral-500'
                          : 'font-medium text-neutral-800 dark:text-neutral-100',
                      ].join(' ')}
                    >
                      {item.title}
                    </div>
                    {item.is_completed && item.completed_by && (
                      <div className="text-[11px] text-neutral-400 dark:text-neutral-500">
                        Выполнил(а): {item.completed_by.full_name}
                      </div>
                    )}
                  </div>
                </button>
                {canDelete && (
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => onDeleteItem(item.id)}
                    aria-label="Удалить подзадачу"
                    className="flex h-8 w-8 shrink-0 items-center justify-center rounded-lg text-neutral-400 transition-colors hover:bg-red-50 hover:text-red-600 disabled:opacity-40 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                  >
                    <Trash2 className="h-4 w-4" />
                  </button>
                )}
              </div>
            );
          })
        )}
      </div>

      {/* Форма добавления нового пункта */}
      {canModify && !isTaskClosedWithChecklistLock && (
        <form onSubmit={handleAdd} className="mt-3.5 flex items-center gap-2.5">
          <input
            type="text"
            value={newTitle}
            onChange={(e) => setNewTitle(e.target.value)}
            placeholder="Добавить пункт чек-листа..."
            disabled={busy}
            className="input-base h-10 flex-1 text-sm"
          />
          <button type="submit" disabled={busy || !newTitle.trim()} className="btn-secondary h-10 px-4">
            <Plus className="h-4 w-4" />
            <span>Добавить</span>
          </button>
        </form>
      )}
    </section>
  );
};
