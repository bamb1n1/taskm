import React, { useCallback, useEffect, useState } from 'react';
import { AlertCircle, Check, CheckCircle2, Pencil, Plus, Trash2 } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { taskTypesApi } from '../../api/endpoints';
import type { TaskType } from '../../types';

const COLOR_SWATCHES = [
  '#2563EB', '#7C3AED', '#0891B2', '#059669',
  '#D97706', '#DC2626', '#DB2777', '#475569',
];

export const TaskTypesAdminTab: React.FC = () => {
  const [types, setTypes] = useState<TaskType[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  // Форма создания нового типа
  const [newName, setNewName] = useState('');
  const [newColor, setNewColor] = useState('#2563EB');

  // Редактирование существующего типа
  const [editingId, setEditingId] = useState<number | null>(null);
  const [editName, setEditName] = useState('');
  const [editColor, setEditColor] = useState('#2563EB');
  const [editActive, setEditActive] = useState(true);

  const loadTypes = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const list = await taskTypesApi.list(false);
      setTypes(list);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить типы задач.'));
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    loadTypes();
  }, [loadTypes]);

  const handleCreate = async (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await taskTypesApi.create({ name: trimmed, color_hex: newColor, is_active: true });
      setNewName('');
      setNotice(`Тип задач «${trimmed}» создан.`);
      await loadTypes();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось создать тип задач.'));
    } finally {
      setBusy(false);
    }
  };

  const startEdit = (tt: TaskType) => {
    setEditingId(tt.id);
    setEditName(tt.name);
    setEditColor(tt.color_hex);
    setEditActive(tt.is_active);
    setError(null);
    setNotice(null);
  };

  const handleSaveEdit = async (id: number) => {
    const trimmed = editName.trim();
    if (!trimmed) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await taskTypesApi.update(id, {
        name: trimmed,
        color_hex: editColor,
        is_active: editActive,
      });
      setEditingId(null);
      setNotice('Тип задач обновлён.');
      await loadTypes();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить тип задач.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async (tt: TaskType) => {
    if (!window.confirm(`Удалить тип задач «${tt.name}»?`)) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await taskTypesApi.delete(tt.id);
      setNotice(`Тип задач «${tt.name}» удалён.`);
      await loadTypes();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить тип задач.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-5">
      {error && (
        <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-4 w-4 shrink-0" />
          <span>{error}</span>
        </div>
      )}
      {notice && (
        <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
          <CheckCircle2 className="h-4 w-4 shrink-0" />
          <span>{notice}</span>
        </div>
      )}

      {/* Форма создания нового типа задач */}
      <form onSubmit={handleCreate} className="card-surface p-6">
        <h3 className="mb-4 text-base font-semibold text-neutral-900 dark:text-white">
          Добавить новый тип задач
        </h3>
        <div className="flex flex-wrap items-center gap-3">
          <input
            type="text"
            value={newName}
            onChange={(e) => setNewName(e.target.value)}
            placeholder="Например: Срочные инциденты"
            className="input-base max-w-md flex-1"
            disabled={busy}
          />
          <div className="flex h-11 items-center gap-2 rounded-xl border border-neutral-200 bg-white px-3 dark:border-neutral-700 dark:bg-surface-darkSubtle">
            <input
              type="color"
              value={newColor}
              onChange={(e) => setNewColor(e.target.value.toUpperCase())}
              className="h-7 w-7 cursor-pointer rounded border-0 bg-transparent p-0"
              aria-label="Выбрать цвет"
            />
            <span className="font-mono text-xs font-medium text-neutral-600 dark:text-neutral-300">
              {newColor}
            </span>
          </div>
          <button type="submit" disabled={busy || !newName.trim()} className="btn-primary px-5">
            <Plus className="h-4 w-4" />
            <span>Добавить</span>
          </button>
        </div>
        <div className="mt-3.5 flex items-center gap-2">
          <span className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
            Быстрый выбор цвета:
          </span>
          {COLOR_SWATCHES.map((hex) => (
            <button
              key={hex}
              type="button"
              onClick={() => setNewColor(hex)}
              className={[
                'h-7 w-7 rounded-full border-2 transition-transform',
                newColor === hex ? 'scale-110 border-neutral-900 dark:border-white' : 'border-transparent',
              ].join(' ')}
              style={{ backgroundColor: hex }}
              aria-label={`Цвет ${hex}`}
            />
          ))}
        </div>
      </form>

      {/* Список типов задач */}
      <div className="card-surface overflow-hidden">
        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка...</div>
        ) : (
          <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {types.map((tt) => {
              const isEditing = editingId === tt.id;
              return (
                <div
                  key={tt.id}
                  className="flex flex-wrap items-center justify-between gap-4 px-6 py-4"
                >
                  {isEditing ? (
                    <div className="flex w-full flex-wrap items-center justify-between gap-3">
                      <div className="flex flex-1 flex-wrap items-center gap-3">
                        <input
                          type="text"
                          value={editName}
                          onChange={(e) => setEditName(e.target.value)}
                          className="input-base max-w-sm flex-1"
                          disabled={busy}
                        />
                        <div className="flex h-11 items-center gap-2 rounded-xl border border-neutral-200 bg-white px-3 dark:border-neutral-700 dark:bg-surface-darkSubtle">
                          <input
                            type="color"
                            value={editColor}
                            onChange={(e) => setEditColor(e.target.value.toUpperCase())}
                            className="h-7 w-7 cursor-pointer rounded border-0 bg-transparent p-0"
                          />
                          <span className="font-mono text-xs">{editColor}</span>
                        </div>
                        <label className="flex h-11 cursor-pointer items-center gap-2 rounded-xl border border-neutral-200 px-3.5 text-sm dark:border-neutral-700">
                          <input
                            type="checkbox"
                            checked={editActive}
                            onChange={(e) => setEditActive(e.target.checked)}
                            className="h-4 w-4 rounded border-neutral-300 text-accent"
                          />
                          <span>Активен</span>
                        </label>
                      </div>
                      <div className="flex items-center gap-2">
                        <button
                          type="button"
                          onClick={() => setEditingId(null)}
                          className="btn-secondary h-10"
                        >
                          Отмена
                        </button>
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => handleSaveEdit(tt.id)}
                          className="btn-primary h-10 px-4"
                        >
                          <Check className="h-4 w-4" />
                          Сохранить
                        </button>
                      </div>
                    </div>
                  ) : (
                    <>
                      <div className="flex items-center gap-3.5">
                        <span
                          className="inline-flex items-center gap-2 rounded-xl px-3.5 py-1.5 text-sm font-semibold"
                          style={{ backgroundColor: `${tt.color_hex}18`, color: tt.color_hex }}
                        >
                          <span
                            className="h-3 w-3 rounded-full"
                            style={{ backgroundColor: tt.color_hex }}
                          />
                          {tt.name}
                        </span>
                        <span className="font-mono text-xs text-neutral-400">{tt.color_hex}</span>
                        {!tt.is_active && (
                          <span className="rounded-md bg-neutral-200/80 px-2 py-0.5 text-xs font-medium text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400">
                            Скрыт для новых задач
                          </span>
                        )}
                      </div>
                      <div className="flex items-center gap-2">
                        <button
                          type="button"
                          onClick={() => startEdit(tt)}
                          className="btn-secondary h-10 px-3.5 text-xs"
                        >
                          <Pencil className="h-3.5 w-3.5" />
                          <span>Изменить</span>
                        </button>
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => handleDelete(tt)}
                          title="Удалить тип задач"
                          className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                        >
                          <Trash2 className="h-4 w-4" />
                        </button>
                      </div>
                    </>
                  )}
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
};
