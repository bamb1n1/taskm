import React, { useEffect, useRef, useState } from 'react';
import {
  Check,
  ChevronDown,
  Columns3,
  Download,
  Plus,
  RotateCcw,
  Search,
  Tag as TagIcon,
  X,
} from 'lucide-react';
import type { Tag, TaskPriority, TaskType, UserShort } from '../../types';
import { PRIORITY_OPTIONS } from '../../utils/taskHelpers';

export interface BoardFiltersState {
  q: string;
  assignee_id: number | '';
  task_type_id: number | '';
  priority: TaskPriority | '';
  tag_ids: number[];
  only_overdue: boolean;
  only_duty: boolean;
  status_slug: string;
}

interface BoardFilterBarProps {
  filters: BoardFiltersState;
  onChange: (next: BoardFiltersState) => void;
  onReset: () => void;
  users: UserShort[];
  taskTypes: TaskType[];
  tags: Tag[];
  canCreateTask: boolean;
  canManageColumns: boolean;
  onCreateTask: () => void;
  onOpenColumnManager: () => void;
  onExportCsv?: () => void;
  dutyModuleEnabled?: boolean;
}

export const BoardFilterBar: React.FC<BoardFilterBarProps> = ({
  filters,
  onChange,
  onReset,
  users,
  taskTypes,
  tags,
  canCreateTask,
  canManageColumns,
  onCreateTask,
  onOpenColumnManager,
  onExportCsv,
  dutyModuleEnabled = false,
}) => {
  const [isTagsOpen, setIsTagsOpen] = useState(false);
  const tagsDropdownRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const handleClickOutside = (e: MouseEvent) => {
      if (tagsDropdownRef.current && !tagsDropdownRef.current.contains(e.target as Node)) {
        setIsTagsOpen(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  const hasActiveFilters = Boolean(
    filters.q.trim() ||
      filters.assignee_id !== '' ||
      filters.task_type_id !== '' ||
      filters.priority !== '' ||
      filters.tag_ids.length > 0 ||
      filters.only_overdue ||
      filters.only_duty ||
      Boolean(filters.status_slug)
  );

  const toggleTag = (tagId: number) => {
    const exists = filters.tag_ids.includes(tagId);
    const nextTags = exists
      ? filters.tag_ids.filter((id) => id !== tagId)
      : [...filters.tag_ids, tagId];
    onChange({ ...filters, tag_ids: nextTags });
  };

  return (
    <div className="space-y-5">
      {/* Первая строка: Заголовок + основные крупные кнопки действий */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Канбан-доска
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Перетаскивайте карточки между колонками для смены статуса задачи
          </p>
        </div>
        <div className="flex items-center gap-3">
          {onExportCsv && (
            <button type="button" onClick={onExportCsv} className="btn-secondary">
              <Download className="h-4 w-4" />
              <span>CSV</span>
            </button>
          )}
          {canManageColumns && (
            <button type="button" onClick={onOpenColumnManager} className="btn-secondary">
              <Columns3 className="h-4 w-4" />
              <span>Колонки доски</span>
            </button>
          )}
          {canCreateTask && (
            <button type="button" onClick={onCreateTask} className="btn-primary px-6">
              <Plus className="h-5 w-5" />
              <span>Новая задача</span>
            </button>
          )}
        </div>
      </div>

      {/* Вторая строка: Поиск и быстрые фильтры */}
      <div className="card-surface flex flex-wrap items-center gap-3 p-3.5">
        {/* Поиск по заголовку и описанию */}
        <div className="relative min-w-[260px] flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={filters.q}
            onChange={(e) => onChange({ ...filters, q: e.target.value })}
            placeholder="Поиск по заголовку и описанию..."
            className="input-base pl-10 pr-9"
          />
          {filters.q && (
            <button
              type="button"
              onClick={() => onChange({ ...filters, q: '' })}
              aria-label="Очистить поиск"
              className="absolute right-2.5 top-1/2 flex h-7 w-7 -translate-y-1/2 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>

        {/* Фильтр: Исполнитель */}
        <select
          aria-label="Фильтр по исполнителю"
          value={filters.assignee_id}
          onChange={(e) =>
            onChange({ ...filters, assignee_id: e.target.value ? Number(e.target.value) : '' })
          }
          className="input-base w-[210px]"
        >
          <option value="">Все исполнители</option>
          {users.map((u) => (
            <option key={u.id} value={u.id}>
              {u.full_name}
            </option>
          ))}
        </select>

        {/* Фильтр: Тип задачи */}
        <select
          aria-label="Фильтр по типу задачи"
          value={filters.task_type_id}
          onChange={(e) =>
            onChange({ ...filters, task_type_id: e.target.value ? Number(e.target.value) : '' })
          }
          className="input-base w-[200px]"
        >
          <option value="">Все типы задач</option>
          {taskTypes.map((tt) => (
            <option key={tt.id} value={tt.id}>
              {tt.name}
            </option>
          ))}
        </select>

        {/* Фильтр: Приоритет */}
        <select
          aria-label="Фильтр по приоритету"
          value={filters.priority}
          onChange={(e) =>
            onChange({ ...filters, priority: (e.target.value as TaskPriority) || '' })
          }
          className="input-base w-[170px]"
        >
          <option value="">Любой приоритет</option>
          {PRIORITY_OPTIONS.map((opt) => (
            <option key={opt.value} value={opt.value}>
              {opt.label}
            </option>
          ))}
        </select>

        {/* Фильтр: Теги (мультивыбор) */}
        <div className="relative" ref={tagsDropdownRef}>
          <button
            type="button"
            onClick={() => setIsTagsOpen((prev) => !prev)}
            className={[
              'btn-secondary min-w-[155px] justify-between px-3.5',
              filters.tag_ids.length > 0
                ? 'border-accent/60 text-accent dark:border-accent-dark/60 dark:text-accent-dark'
                : '',
            ].join(' ')}
          >
            <span className="flex items-center gap-2">
              <TagIcon className="h-4 w-4" />
              <span>
                {filters.tag_ids.length > 0 ? `Теги (${filters.tag_ids.length})` : 'Все теги'}
              </span>
            </span>
            <ChevronDown className="h-4 w-4 opacity-70" />
          </button>
          {isTagsOpen && (
            <div className="absolute right-0 z-30 mt-2 w-64 rounded-2xl border border-neutral-200 bg-white p-2 shadow-macos-lg dark:border-neutral-700 dark:bg-surface-dark">
              {tags.length === 0 ? (
                <div className="px-3 py-4 text-center text-sm text-neutral-500 dark:text-neutral-400">
                  Теги еще не созданы
                </div>
              ) : (
                <div className="max-h-64 space-y-1 overflow-y-auto">
                  {tags.map((tag) => {
                    const selected = filters.tag_ids.includes(tag.id);
                    return (
                      <button
                        key={tag.id}
                        type="button"
                        onClick={() => toggleTag(tag.id)}
                        className={[
                          'flex h-10 w-full items-center justify-between rounded-xl px-3 text-sm transition-colors',
                          selected
                            ? 'bg-neutral-100 font-medium text-neutral-900 dark:bg-neutral-800 dark:text-white'
                            : 'text-neutral-700 hover:bg-neutral-50 dark:text-neutral-300 dark:hover:bg-neutral-800/60',
                        ].join(' ')}
                      >
                        <span className="flex items-center gap-2.5 truncate">
                          <span
                            className="h-2.5 w-2.5 shrink-0 rounded-full"
                            style={{ backgroundColor: tag.color_hex }}
                          />
                          <span className="truncate">#{tag.name}</span>
                        </span>
                        {selected && (
                          <Check className="h-4 w-4 shrink-0 text-accent dark:text-accent-dark" />
                        )}
                      </button>
                    );
                  })}
                </div>
              )}
              {filters.tag_ids.length > 0 && (
                <button
                  type="button"
                  onClick={() => onChange({ ...filters, tag_ids: [] })}
                  className="mt-2 flex h-9 w-full items-center justify-center rounded-xl border border-neutral-200 text-xs font-medium text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-300 dark:hover:bg-neutral-800"
                >
                  Сбросить теги
                </button>
              )}
            </div>
          )}
        </div>

        {/* Быстрые фильтры */}
        <div className="flex w-full flex-wrap items-center gap-2 border-t border-neutral-100 pt-2.5 dark:border-neutral-800">
          <span className="text-xs font-medium text-neutral-400">Быстрые фильтры:</span>
          <button
            type="button"
            onClick={() => onChange({ ...filters, status_slug: filters.status_slug === 'in_review' ? '' : 'in_review' })}
            className={[
              'rounded-lg border px-3 py-1.5 text-xs font-medium transition-colors',
              filters.status_slug === 'in_review'
                ? 'border-accent bg-accent text-white dark:border-accent-dark dark:bg-accent-dark'
                : 'border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200',
            ].join(' ')}
          >
            На проверке
          </button>
          <button
            type="button"
            onClick={() => onChange({ ...filters, only_overdue: !filters.only_overdue })}
            className={[
              'rounded-lg border px-3 py-1.5 text-xs font-medium transition-colors',
              filters.only_overdue
                ? 'border-red-600 bg-red-600 text-white'
                : 'border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200',
            ].join(' ')}
          >
            Просроченные
          </button>
          {dutyModuleEnabled && (
            <button
              type="button"
              onClick={() => onChange({ ...filters, only_duty: !filters.only_duty })}
              className={[
                'rounded-lg border px-3 py-1.5 text-xs font-medium transition-colors',
                filters.only_duty
                  ? 'border-indigo-600 bg-indigo-600 text-white'
                  : 'border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200',
              ].join(' ')}
            >
              Дежурные
            </button>
          )}
        </div>

        {/* Сброс всех фильтров */}
        {hasActiveFilters && (
          <button
            type="button"
            onClick={onReset}
            className="btn-secondary px-3.5 text-neutral-600 dark:text-neutral-300"
            title="Сбросить все фильтры"
          >
            <RotateCcw className="h-4 w-4" />
            <span>Сбросить</span>
          </button>
        )}
      </div>
    </div>
  );
};
