import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  ArrowDown,
  ArrowUp,
  Check,
  Lock,
  Pencil,
  Plus,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { kanbanApi } from '../../api/endpoints';
import type { Column } from '../../types';

interface ColumnManagerModalProps {
  isOpen: boolean;
  columns: Column[];
  onClose: () => void;
  onColumnsChanged: () => Promise<void> | void;
}

const PRESET_COLORS = [
  '#64748B',
  '#3B82F6',
  '#0071E3',
  '#8B5CF6',
  '#F59E0B',
  '#10B981',
  '#EF4444',
];

export const ColumnManagerModal: React.FC<ColumnManagerModalProps> = ({
  isOpen,
  columns,
  onClose,
  onColumnsChanged,
}) => {
  const [localColumns, setLocalColumns] = useState<Column[]>(columns);
  const [editingId, setEditingId] = useState<number | null>(null);
  const [editName, setEditName] = useState('');
  const [editColor, setEditColor] = useState('#64748B');
  const [editWipLimit, setEditWipLimit] = useState('');
  const [newName, setNewName] = useState('');
  const [newColor, setNewColor] = useState('#3B82F6');
  const [newWipLimit, setNewWipLimit] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (isOpen) {
      setLocalColumns(columns);
      setEditingId(null);
      setError(null);
    }
  }, [isOpen, columns]);

  useEffect(() => {
    if (!isOpen) return;
    const handleKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && !busy) onClose();
    };
    window.addEventListener('keydown', handleKey);
    return () => window.removeEventListener('keydown', handleKey);
  }, [isOpen, busy, onClose]);

  if (!isOpen) return null;

  const startEdit = (col: Column) => {
    setError(null);
    setEditingId(col.id);
    setEditName(col.name);
    setEditColor(col.color_hex || '#64748B');
    setEditWipLimit(col.wip_limit !== null ? String(col.wip_limit) : '');
  };

  const handleSaveEdit = async (col: Column) => {
    const trimmed = editName.trim();
    if (!trimmed) {
      setError('Название колонки не может быть пустым.');
      return;
    }
    const parsedWip = editWipLimit.trim() ? Number(editWipLimit.trim()) : null;
    if (parsedWip !== null && (!Number.isInteger(parsedWip) || parsedWip < 1)) {
      setError('WIP-лимит должен быть целым числом больше 0 (или пустым).');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.updateColumn(col.id, {
        name: trimmed,
        color_hex: editColor,
        wip_limit: parsedWip,
        clear_wip_limit: parsedWip === null,
      });
      setEditingId(null);
      await onColumnsChanged();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить колонку.'));
    } finally {
      setBusy(false);
    }
  };

  const handleCreateColumn = async (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) {
      setError('Введите название новой колонки.');
      return;
    }
    const parsedWip = newWipLimit.trim() ? Number(newWipLimit.trim()) : null;
    if (parsedWip !== null && (!Number.isInteger(parsedWip) || parsedWip < 1)) {
      setError('WIP-лимит должен быть целым числом больше 0 (или пустым).');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.createColumn({
        name: trimmed,
        color_hex: newColor,
        wip_limit: parsedWip,
      });
      setNewName('');
      setNewWipLimit('');
      await onColumnsChanged();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось создать колонку.'));
    } finally {
      setBusy(false);
    }
  };

  const handleMove = async (index: number, direction: -1 | 1) => {
    const targetIdx = index + direction;
    if (targetIdx < 0 || targetIdx >= localColumns.length) return;
    const reordered = [...localColumns];
    const [moved] = reordered.splice(index, 1);
    reordered.splice(targetIdx, 0, moved);
    setLocalColumns(reordered);
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.reorderColumns(reordered.map((c) => c.id));
      await onColumnsChanged();
    } catch (err) {
      setLocalColumns(columns);
      setError(extractApiErrorMessage(err, 'Не удалось изменить порядок колонок.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async (col: Column) => {
    if (col.is_system) return;
    if (!window.confirm(`Удалить колонку «${col.name}»?`)) return;
    setBusy(true);
    setError(null);
    try {
      await kanbanApi.deleteColumn(col.id);
      await onColumnsChanged();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить колонку.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => {
        if (!busy) onClose();
      }}
    >
      <div
        className="flex max-h-[85vh] w-full max-w-2xl flex-col rounded-2xl border border-neutral-200 bg-white shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
        onClick={(e) => e.stopPropagation()}
      >
        {/* Шапка */}
        <div className="flex items-start justify-between gap-4 border-b border-neutral-200/80 px-7 py-5 dark:border-neutral-800">
          <div>
            <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
              Управление колонками канбана
            </h2>
            <p className="mt-0.5 text-sm text-neutral-500 dark:text-neutral-400">
              Переименовывайте колонки, задавайте WIP-лимит и меняйте порядок отображения
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            disabled={busy}
            aria-label="Закрыть"
            className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* Тело модалки */}
        <div className="flex-1 space-y-5 overflow-y-auto px-7 py-5">
          {error && (
            <div className="flex items-start gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
              <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
              <span>{error}</span>
            </div>
          )}

          {/* Список существующих колонок */}
          <div className="space-y-2.5">
            {localColumns.map((col, idx) => {
              const isEditing = editingId === col.id;
              return (
                <div
                  key={col.id}
                  className="rounded-xl border border-neutral-200/90 bg-surface-lightMuted/70 p-3.5 dark:border-neutral-800 dark:bg-surface-darkSubtle/70"
                >
                  {isEditing ? (
                    <div className="space-y-3">
                      <div className="grid grid-cols-[1fr_140px] gap-3">
                        <input
                          type="text"
                          value={editName}
                          onChange={(e) => setEditName(e.target.value)}
                          placeholder="Название колонки"
                          className="input-base"
                          disabled={busy}
                        />
                        <input
                          type="number"
                          min={1}
                          value={editWipLimit}
                          onChange={(e) => setEditWipLimit(e.target.value)}
                          placeholder="WIP (нет)"
                          className="input-base"
                          disabled={busy}
                        />
                      </div>
                      <div className="flex items-center justify-between gap-3">
                        <div className="flex items-center gap-2">
                          <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                            Цвет:
                          </span>
                          {PRESET_COLORS.map((hex) => (
                            <button
                              key={hex}
                              type="button"
                              onClick={() => setEditColor(hex)}
                              className={[
                                'h-7 w-7 rounded-full border-2 transition-transform',
                                editColor.toUpperCase() === hex
                                  ? 'scale-110 border-neutral-900 dark:border-white'
                                  : 'border-transparent',
                              ].join(' ')}
                              style={{ backgroundColor: hex }}
                              aria-label={`Цвет ${hex}`}
                            />
                          ))}
                        </div>
                        <div className="flex items-center gap-2">
                          <button
                            type="button"
                            onClick={() => setEditingId(null)}
                            disabled={busy}
                            className="btn-secondary h-9 px-3 text-xs"
                          >
                            Отмена
                          </button>
                          <button
                            type="button"
                            onClick={() => handleSaveEdit(col)}
                            disabled={busy}
                            className="btn-primary h-9 px-4 text-xs"
                          >
                            <Check className="h-4 w-4" />
                            Сохранить
                          </button>
                        </div>
                      </div>
                    </div>
                  ) : (
                    <div className="flex items-center justify-between gap-3">
                      <div className="flex min-w-0 items-center gap-3">
                        <span
                          className="h-3.5 w-3.5 shrink-0 rounded-full"
                          style={{ backgroundColor: col.color_hex || '#64748B' }}
                        />
                        <div className="min-w-0">
                          <div className="flex items-center gap-2">
                            <span className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                              {col.name}
                            </span>
                            {col.is_system && (
                              <span
                                title="Системная колонка (защищена от удаления)"
                                className="inline-flex items-center gap-1 rounded-md bg-neutral-200/80 px-2 py-0.5 text-[11px] font-medium text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400"
                              >
                                <Lock className="h-3 w-3" />
                                Системная
                              </span>
                            )}
                            {col.is_closed && (
                              <span className="rounded-md bg-emerald-100 px-2 py-0.5 text-[11px] font-medium text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300">
                                Финальный статус
                              </span>
                            )}
                          </div>
                          <div className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                            WIP-лимит:{' '}
                            <span className="font-medium text-neutral-700 dark:text-neutral-300">
                              {col.wip_limit !== null ? `макс. ${col.wip_limit}` : 'без ограничений'}
                            </span>
                          </div>
                        </div>
                      </div>
                      <div className="flex shrink-0 items-center gap-1.5">
                        <button
                          type="button"
                          onClick={() => handleMove(idx, -1)}
                          disabled={busy || idx === 0}
                          title="Переместить левее"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:bg-neutral-800"
                        >
                          <ArrowUp className="h-4 w-4" />
                        </button>
                        <button
                          type="button"
                          onClick={() => handleMove(idx, 1)}
                          disabled={busy || idx === localColumns.length - 1}
                          title="Переместить правее"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:bg-neutral-800"
                        >
                          <ArrowDown className="h-4 w-4" />
                        </button>
                        <button
                          type="button"
                          onClick={() => startEdit(col)}
                          disabled={busy}
                          title="Редактировать"
                          className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:bg-neutral-800"
                        >
                          <Pencil className="h-4 w-4" />
                        </button>
                        {!col.is_system && (
                          <button
                            type="button"
                            onClick={() => handleDelete(col)}
                            disabled={busy}
                            title="Удалить колонку"
                            className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                          >
                            <Trash2 className="h-4 w-4" />
                          </button>
                        )}
                      </div>
                    </div>
                  )}
                </div>
              );
            })}
          </div>

          {/* Форма добавления новой колонки */}
          <form
            onSubmit={handleCreateColumn}
            className="rounded-2xl border border-dashed border-neutral-300 bg-neutral-50/70 p-4 dark:border-neutral-700 dark:bg-surface-darkSubtle/40"
          >
            <div className="mb-3 text-sm font-semibold text-neutral-900 dark:text-white">
              Добавить новую колонку
            </div>
            <div className="grid grid-cols-[1fr_140px_auto] gap-3">
              <input
                type="text"
                value={newName}
                onChange={(e) => setNewName(e.target.value)}
                placeholder="Например: На тестировании"
                className="input-base"
                disabled={busy}
              />
              <input
                type="number"
                min={1}
                value={newWipLimit}
                onChange={(e) => setNewWipLimit(e.target.value)}
                placeholder="WIP-лимит"
                className="input-base"
                disabled={busy}
              />
              <button
                type="submit"
                disabled={busy || !newName.trim()}
                className="btn-primary px-5"
              >
                <Plus className="h-4 w-4" />
                Добавить
              </button>
            </div>
            <div className="mt-3 flex items-center gap-2">
              <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
                Цвет заголовка:
              </span>
              {PRESET_COLORS.map((hex) => (
                <button
                  key={hex}
                  type="button"
                  onClick={() => setNewColor(hex)}
                  className={[
                    'h-6 w-6 rounded-full border-2 transition-transform',
                    newColor === hex
                      ? 'scale-110 border-neutral-900 dark:border-white'
                      : 'border-transparent',
                  ].join(' ')}
                  style={{ backgroundColor: hex }}
                  aria-label={`Выбрать цвет ${hex}`}
                />
              ))}
            </div>
          </form>
        </div>

        {/* Подвал */}
        <div className="flex justify-end border-t border-neutral-200/80 px-7 py-4 dark:border-neutral-800">
          <button
            type="button"
            onClick={onClose}
            disabled={busy}
            className="btn-secondary min-w-[120px]"
          >
            Готово
          </button>
        </div>
      </div>
    </div>
  );
};
