import React, { useEffect, useState } from 'react';
import { AlertCircle, Plus, Save, Trash2, X } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { dutyApi } from '../../api/endpoints';
import type { DutyTemplate, DutyTemplateChecklistItem, DutyTemplateFieldItem } from '../../types';

interface DutyTemplateModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSaved: () => void;
}

export const DutyTemplateModal: React.FC<DutyTemplateModalProps> = ({
  isOpen,
  onClose,
  onSaved,
}) => {
  const [name, setName] = useState('Карточка передачи дежурства');
  const [checklist, setChecklist] = useState<DutyTemplateChecklistItem[]>([]);
  const [fields, setFields] = useState<DutyTemplateFieldItem[]>([]);
  const [isLoading, setIsLoading] = useState(false);
  const [isSaving, setIsSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!isOpen) return;
    let active = true;
    setIsLoading(true);
    setError(null);
    (async () => {
      try {
        const tpl: DutyTemplate = await dutyApi.getTemplate();
        if (!active) return;
        setName(tpl.name);
        setChecklist(tpl.checklist_schema);
        setFields(tpl.fields_schema);
      } catch (err) {
        if (active) setError(extractApiErrorMessage(err, 'Не удалось загрузить шаблон.'));
      } finally {
        if (active) setIsLoading(false);
      }
    })();
    return () => {
      active = false;
    };
  }, [isOpen]);

  if (!isOpen) return null;

  const addChecklistItem = () => {
    setChecklist((prev) => [
      ...prev,
      { key: `cl_${Date.now()}_${prev.length}`, title: '' },
    ]);
  };

  const addFieldItem = () => {
    setFields((prev) => [
      ...prev,
      { key: `fld_${Date.now()}_${prev.length}`, label: '', default_value: 'Изменений нет' },
    ]);
  };

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    const cleanCl = checklist.map((i) => ({ key: i.key.trim(), title: i.title.trim() }));
    const cleanFields = fields.map((f) => ({
      key: f.key.trim(),
      label: f.label.trim(),
      default_value: f.default_value.trim() || 'Изменений нет',
    }));
    if (cleanCl.some((i) => !i.title)) {
      setError('Заполните названия всех пунктов чек-листа или удалите пустые.');
      return;
    }
    if (cleanFields.some((f) => !f.label)) {
      setError('Заполните названия всех текстовых полей или удалите пустые.');
      return;
    }
    setIsSaving(true);
    try {
      await dutyApi.updateTemplate({
        name: name.trim() || 'Карточка передачи дежурства',
        checklist_schema: cleanCl,
        fields_schema: cleanFields,
      });
      onSaved();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить шаблон.'));
    } finally {
      setIsSaving(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => !isSaving && onClose()}
    >
      <form
        onSubmit={handleSave}
        onClick={(e) => e.stopPropagation()}
        className="flex max-h-[88vh] w-full max-w-3xl flex-col overflow-hidden rounded-2xl border border-neutral-200 bg-white shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
      >
        <div className="flex items-center justify-between border-b border-neutral-200/80 px-7 py-5 dark:border-neutral-800">
          <div>
            <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
              Шаблон карточки передачи дежурства
            </h2>
            <p className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
              Изменения применяются только к новым карточкам; история прошлых передач не меняется.
            </p>
          </div>
          <button
            type="button"
            disabled={isSaving}
            onClick={onClose}
            className="flex h-9 w-9 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 dark:hover:bg-neutral-800"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <div className="flex-1 space-y-6 overflow-y-auto px-7 py-5">
          {error && (
            <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
              <AlertCircle className="h-4 w-4 shrink-0" />
              <span>{error}</span>
            </div>
          )}

          {isLoading ? (
            <div className="py-12 text-center text-sm text-neutral-500">Загрузка шаблона...</div>
          ) : (
            <>
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Название шаблона
                </label>
                <input
                  type="text"
                  required
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  className="input-base"
                  disabled={isSaving}
                />
              </div>

              <div className="space-y-3">
                <div className="flex items-center justify-between">
                  <div>
                    <h3 className="text-sm font-semibold text-neutral-900 dark:text-white">
                      Чек-лист стандартных задач
                    </h3>
                    <p className="text-xs text-neutral-500 dark:text-neutral-400">
                      У каждого пункта при сдаче смены есть чекбокс и поле для примечания.
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={addChecklistItem}
                    disabled={isSaving}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <Plus className="h-3.5 w-3.5" />
                    <span>Добавить пункт</span>
                  </button>
                </div>
                {checklist.length === 0 ? (
                  <p className="text-xs text-neutral-400">Пунктов чек-листа пока нет.</p>
                ) : (
                  <div className="space-y-2">
                    {checklist.map((item, idx) => (
                      <div key={item.key} className="flex items-center gap-2.5">
                        <input
                          type="text"
                          value={item.title}
                          onChange={(e) =>
                            setChecklist((prev) =>
                              prev.map((it, i) => (i === idx ? { ...it, title: e.target.value } : it))
                            )
                          }
                          placeholder="Название проверки / стандартной задачи"
                          className="input-base h-10 flex-1"
                          disabled={isSaving}
                        />
                        <button
                          type="button"
                          onClick={() => setChecklist((prev) => prev.filter((_, i) => i !== idx))}
                          disabled={isSaving}
                          className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-neutral-200 text-neutral-400 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:hover:border-red-900 dark:hover:bg-red-950/40"
                        >
                          <Trash2 className="h-4 w-4" />
                        </button>
                      </div>
                    ))}
                  </div>
                )}
              </div>

              <div className="space-y-3">
                <div className="flex items-center justify-between">
                  <div>
                    <h3 className="text-sm font-semibold text-neutral-900 dark:text-white">
                      Обязательные текстовые поля
                    </h3>
                    <p className="text-xs text-neutral-500 dark:text-neutral-400">
                      Например: «Изменения в МЭ», «Изменения в ACL» и значение по умолчанию.
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={addFieldItem}
                    disabled={isSaving}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <Plus className="h-3.5 w-3.5" />
                    <span>Добавить поле</span>
                  </button>
                </div>
                {fields.length === 0 ? (
                  <p className="text-xs text-neutral-400">Текстовых полей пока нет.</p>
                ) : (
                  <div className="space-y-2.5">
                    {fields.map((field, idx) => (
                      <div key={field.key} className="grid grid-cols-[1fr_1fr_auto] items-center gap-2.5">
                        <input
                          type="text"
                          value={field.label}
                          onChange={(e) =>
                            setFields((prev) =>
                              prev.map((it, i) => (i === idx ? { ...it, label: e.target.value } : it))
                            )
                          }
                          placeholder="Название поля (напр. Изменения в МЭ)"
                          className="input-base h-10"
                          disabled={isSaving}
                        />
                        <input
                          type="text"
                          value={field.default_value}
                          onChange={(e) =>
                            setFields((prev) =>
                              prev.map((it, i) =>
                                i === idx ? { ...it, default_value: e.target.value } : it
                              )
                            )
                          }
                          placeholder="Значение по умолчанию"
                          className="input-base h-10"
                          disabled={isSaving}
                        />
                        <button
                          type="button"
                          onClick={() => setFields((prev) => prev.filter((_, i) => i !== idx))}
                          disabled={isSaving}
                          className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 text-neutral-400 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:hover:border-red-900 dark:hover:bg-red-950/40"
                        >
                          <Trash2 className="h-4 w-4" />
                        </button>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </>
          )}
        </div>

        <div className="flex justify-end gap-3 border-t border-neutral-200/80 px-7 py-4 dark:border-neutral-800">
          <button type="button" onClick={onClose} disabled={isSaving} className="btn-secondary">
            Отмена
          </button>
          <button type="submit" disabled={isSaving || isLoading} className="btn-primary min-w-[160px]">
            <Save className="h-4 w-4" />
            <span>{isSaving ? 'Сохранение...' : 'Сохранить шаблон'}</span>
          </button>
        </div>
      </form>
    </div>
  );
};
