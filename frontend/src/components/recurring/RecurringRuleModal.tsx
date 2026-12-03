import React, { useEffect, useState } from 'react';
import { AlertCircle, Plus, Save, Shield, Trash2, X } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { recurringApi } from '../../api/endpoints';
import { useBranding } from '../../context/BrandingContext';
import type {
  Column,
  RecurringScheduleType,
  RecurringTaskRule,
  Tag,
  TaskPriority,
  TaskType,
  UserShort,
} from '../../types';

interface RecurringRuleModalProps {
  isOpen: boolean;
  rule: RecurringTaskRule | null;
  users: UserShort[];
  taskTypes: TaskType[];
  columns: Column[];
  tags: Tag[];
  onClose: () => void;
  onSaved: () => void;
}

const WEEKDAYS: Array<{ value: number; label: string }> = [
  { value: 0, label: 'Пн' },
  { value: 1, label: 'Вт' },
  { value: 2, label: 'Ср' },
  { value: 3, label: 'Чт' },
  { value: 4, label: 'Пт' },
  { value: 5, label: 'Сб' },
  { value: 6, label: 'Вс' },
];

export const RecurringRuleModal: React.FC<RecurringRuleModalProps> = ({
  isOpen,
  rule,
  users,
  taskTypes,
  columns,
  tags,
  onClose,
  onSaved,
}) => {
  const { dutyModuleEnabled } = useBranding();
  const isEdit = rule !== null;

  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [taskTypeId, setTaskTypeId] = useState<number>(0);
  const [priority, setPriority] = useState<TaskPriority>('medium');
  const [columnId, setColumnId] = useState<number | ''>('');
  const [assignToCurrentDuty, setAssignToCurrentDuty] = useState(false);
  const [assigneeId, setAssigneeId] = useState<number | ''>('');
  const [selectedTags, setSelectedTags] = useState<number[]>([]);
  const [checklist, setChecklist] = useState<string[]>([]);
  const [newChecklistText, setNewChecklistText] = useState('');

  const [scheduleType, setScheduleType] = useState<RecurringScheduleType>('daily');
  const [intervalValue, setIntervalValue] = useState<number>(2);
  const [daysOfWeek, setDaysOfWeek] = useState<number[]>([0]);
  const [dayOfMonth, setDayOfMonth] = useState<number>(1);
  const [runTime, setRunTime] = useState<string>('09:00');
  const [deadlineUnit, setDeadlineUnit] = useState<'hours' | 'days'>('hours');
  const [deadlineValue, setDeadlineValue] = useState<number>(24);
  const [isActive, setIsActive] = useState(true);

  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!isOpen) return;
    setError(null);
    setBusy(false);
    setNewChecklistText('');

    if (rule) {
      setTitle(rule.title);
      setDescription(rule.description);
      setTaskTypeId(rule.task_type.id);
      setPriority(rule.priority);
      setColumnId(rule.column?.id ?? '');
      setAssignToCurrentDuty(rule.assign_to_current_duty);
      setAssigneeId(rule.assignee?.id ?? '');
      setSelectedTags(rule.tags);
      setChecklist(rule.checklist_template);
      setScheduleType(rule.schedule_type);
      setIntervalValue(rule.interval_value || 1);
      setDaysOfWeek(rule.days_of_week && rule.days_of_week.length > 0 ? rule.days_of_week : [0]);
      setDayOfMonth(rule.day_of_month || 1);
      setRunTime(rule.run_time || '09:00');
      if (rule.deadline_offset_hours >= 24 && rule.deadline_offset_hours % 24 === 0) {
        setDeadlineUnit('days');
        setDeadlineValue(rule.deadline_offset_hours / 24);
      } else {
        setDeadlineUnit('hours');
        setDeadlineValue(rule.deadline_offset_hours || 24);
      }
      setIsActive(rule.is_active);
    } else {
      setTitle('');
      setDescription('');
      setTaskTypeId(taskTypes[0]?.id ?? 0);
      setPriority('medium');
      const newCol = columns.find((c) => c.code === 'new') || columns[0];
      setColumnId(newCol?.id ?? '');
      setAssignToCurrentDuty(false);
      setAssigneeId(users[0]?.id ?? '');
      setSelectedTags([]);
      setChecklist([]);
      setScheduleType('daily');
      setIntervalValue(2);
      setDaysOfWeek([0]);
      setDayOfMonth(1);
      setRunTime('09:00');
      setDeadlineUnit('hours');
      setDeadlineValue(24);
      setIsActive(true);
    }
  }, [isOpen, rule, taskTypes, columns, users]);

  if (!isOpen) return null;

  const toggleDay = (d: number) => {
    setDaysOfWeek((prev) =>
      prev.includes(d) ? prev.filter((item) => item !== d) : [...prev, d].sort((a, b) => a - b)
    );
  };

  const toggleTag = (tagId: number) => {
    setSelectedTags((prev) =>
      prev.includes(tagId) ? prev.filter((id) => id !== tagId) : [...prev, tagId]
    );
  };

  const addChecklistItem = () => {
    const trimmed = newChecklistText.trim();
    if (!trimmed) return;
    setChecklist((prev) => [...prev, trimmed]);
    setNewChecklistText('');
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    if (!title.trim() || !description.trim()) {
      setError('Заполните название и описание задачи.');
      return;
    }
    if (!taskTypeId) {
      setError('Выберите тип задачи.');
      return;
    }
    if (scheduleType === 'weekly' && daysOfWeek.length === 0) {
      setError('Выберите хотя бы один день недели.');
      return;
    }
    const deadlineOffsetHours = Math.max(
      1,
      deadlineUnit === 'days' ? Math.round(deadlineValue * 24) : Math.round(deadlineValue)
    );
    const payload = {
      title: title.trim(),
      description: description.trim(),
      task_type_id: taskTypeId,
      priority,
      assignee_id: assigneeId === '' ? null : assigneeId,
      assign_to_current_duty: dutyModuleEnabled ? assignToCurrentDuty : false,
      column_id: columnId === '' ? null : columnId,
      tags: selectedTags,
      checklist_template: checklist,
      schedule_type: scheduleType,
      interval_value: scheduleType === 'interval_days' ? Math.max(1, intervalValue) : 1,
      days_of_week: scheduleType === 'weekly' ? daysOfWeek : null,
      day_of_month: scheduleType === 'monthly' ? Math.max(1, Math.min(31, dayOfMonth)) : null,
      run_time: runTime,
      deadline_offset_hours: deadlineOffsetHours,
      is_active: isActive,
    };

    setBusy(true);
    try {
      if (isEdit && rule) {
        await recurringApi.update(rule.id, payload);
      } else {
        await recurringApi.create(payload);
      }
      onSaved();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить правило повторения.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => !busy && onClose()}
    >
      <form
        onSubmit={handleSubmit}
        onClick={(e) => e.stopPropagation()}
        className="flex max-h-[92vh] w-full max-w-3xl flex-col overflow-hidden rounded-2xl border border-neutral-200 bg-white shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
      >
        <div className="flex items-center justify-between border-b border-neutral-200/80 px-7 py-5 dark:border-neutral-800">
          <div>
            <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
              {isEdit ? 'Редактировать правило повторения' : 'Новое правило повторяющейся задачи'}
            </h2>
            <p className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
              Задачи будут автоматически создаваться планировщиком по заданному расписанию (время UTC).
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            disabled={busy}
            className="flex h-9 w-9 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 dark:hover:bg-neutral-800"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <div className="flex-1 space-y-5 overflow-y-auto px-7 py-5">
          {error && (
            <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
              <AlertCircle className="h-4 w-4 shrink-0" />
              <span>{error}</span>
            </div>
          )}

          <div className="space-y-4">
            <div>
              <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                Название создаваемой задачи *
              </label>
              <input
                type="text"
                required
                value={title}
                onChange={(e) => setTitle(e.target.value)}
                disabled={busy}
                placeholder="Например: Еженедельная проверка резервных копий"
                className="input-base"
              />
            </div>

            <div>
              <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                Описание задачи *
              </label>
              <textarea
                rows={3}
                required
                value={description}
                onChange={(e) => setDescription(e.target.value)}
                disabled={busy}
                placeholder="Подробное описание действий, которое будет скопировано в каждую задачу..."
                className="w-full rounded-xl border border-neutral-200 bg-white px-3.5 py-2.5 text-sm text-neutral-900 focus:border-accent focus:outline-none dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100"
              />
            </div>
          </div>

          <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
            <div>
              <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                Тип задачи
              </label>
              <select
                value={taskTypeId}
                onChange={(e) => setTaskTypeId(Number(e.target.value))}
                disabled={busy}
                className="input-base"
              >
                {taskTypes.map((tt) => (
                  <option key={tt.id} value={tt.id}>
                    {tt.name}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                Приоритет
              </label>
              <select
                value={priority}
                onChange={(e) => setPriority(e.target.value as TaskPriority)}
                disabled={busy}
                className="input-base"
              >
                <option value="low">Низкий</option>
                <option value="medium">Средний</option>
                <option value="high">Высокий</option>
                <option value="critical">Критический</option>
              </select>
            </div>
            <div>
              <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                Начальная колонка
              </label>
              <select
                value={columnId}
                onChange={(e) => setColumnId(e.target.value ? Number(e.target.value) : '')}
                disabled={busy}
                className="input-base"
              >
                <option value="">По умолчанию («Новая»)</option>
                {columns
                  .filter((c) => !c.is_closed)
                  .map((col) => (
                    <option key={col.id} value={col.id}>
                      {col.name}
                    </option>
                  ))}
              </select>
            </div>
          </div>

          <div className="space-y-3 rounded-xl border border-neutral-200/80 bg-neutral-50/70 p-4 dark:border-neutral-800 dark:bg-surface-darkSubtle/50">
            {dutyModuleEnabled && (
              <label className="flex cursor-pointer items-center gap-3">
                <input
                  type="checkbox"
                  checked={assignToCurrentDuty}
                  onChange={(e) => setAssignToCurrentDuty(e.target.checked)}
                  disabled={busy}
                  className="h-4 w-4 rounded border-indigo-300 text-indigo-600 focus:ring-indigo-500"
                />
                <span className="inline-flex items-center gap-1.5 text-sm font-semibold text-indigo-800 dark:text-indigo-300">
                  <Shield className="h-4 w-4" />
                  Назначать на текущего дежурного
                </span>
              </label>
            )}
            <div>
              <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                {dutyModuleEnabled && assignToCurrentDuty
                  ? 'Резервный исполнитель (если дежурный не назначен)'
                  : 'Исполнитель'}
              </label>
              <select
                value={assigneeId}
                onChange={(e) => setAssigneeId(e.target.value ? Number(e.target.value) : '')}
                disabled={busy}
                className="input-base"
              >
                <option value="">Без исполнителя</option>
                {users.map((u) => (
                  <option key={u.id} value={u.id}>
                    {u.full_name} (@{u.username})
                  </option>
                ))}
              </select>
            </div>
          </div>

          <div className="space-y-4 rounded-xl border border-neutral-200/80 bg-neutral-50/70 p-4 dark:border-neutral-800 dark:bg-surface-darkSubtle/50">
            <div className="text-sm font-semibold text-neutral-900 dark:text-white">
              Расписание и дедлайн
            </div>
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Периодичность
                </label>
                <select
                  value={scheduleType}
                  onChange={(e) => setScheduleType(e.target.value as RecurringScheduleType)}
                  disabled={busy}
                  className="input-base"
                >
                  <option value="daily">Ежедневно</option>
                  <option value="weekly">Еженедельно</option>
                  <option value="monthly">Ежемесячно</option>
                  <option value="interval_days">Каждые N дней</option>
                </select>
              </div>
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Время запуска (UTC)
                </label>
                <input
                  type="time"
                  required
                  value={runTime}
                  onChange={(e) => setRunTime(e.target.value)}
                  disabled={busy}
                  className="input-base"
                />
              </div>
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Срок выполнения (дедлайн)
                </label>
                <div className="flex gap-2">
                  <input
                    type="number"
                    min={1}
                    max={deadlineUnit === 'days' ? 365 : 8760}
                    value={deadlineValue}
                    onChange={(e) => setDeadlineValue(Math.max(1, Number(e.target.value) || 1))}
                    disabled={busy}
                    className="input-base w-24"
                  />
                  <select
                    value={deadlineUnit}
                    onChange={(e) => setDeadlineUnit(e.target.value as 'hours' | 'days')}
                    disabled={busy}
                    className="input-base flex-1"
                  >
                    <option value="hours">часов</option>
                    <option value="days">дней</option>
                  </select>
                </div>
              </div>
            </div>

            {scheduleType === 'interval_days' && (
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Интервал (в днях)
                </label>
                <input
                  type="number"
                  min={1}
                  max={365}
                  value={intervalValue}
                  onChange={(e) => setIntervalValue(Math.max(1, Number(e.target.value) || 1))}
                  disabled={busy}
                  className="input-base w-40"
                />
              </div>
            )}

            {scheduleType === 'weekly' && (
              <div>
                <div className="mb-1.5 text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Дни недели
                </div>
                <div className="flex flex-wrap gap-2">
                  {WEEKDAYS.map((day) => {
                    const active = daysOfWeek.includes(day.value);
                    return (
                      <button
                        key={day.value}
                        type="button"
                        disabled={busy}
                        onClick={() => toggleDay(day.value)}
                        className={[
                          'h-9 w-11 rounded-xl border text-xs font-semibold transition-colors',
                          active
                            ? 'border-accent bg-accent text-white dark:border-accent-dark dark:bg-accent-dark'
                            : 'border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-100 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300',
                        ].join(' ')}
                      >
                        {day.label}
                      </button>
                    );
                  })}
                </div>
              </div>
            )}

            {scheduleType === 'monthly' && (
              <div>
                <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Число месяца (1–31; если в месяце меньше дней — сработает в последний день)
                </label>
                <input
                  type="number"
                  min={1}
                  max={31}
                  value={dayOfMonth}
                  onChange={(e) => setDayOfMonth(Math.max(1, Math.min(31, Number(e.target.value) || 1)))}
                  disabled={busy}
                  className="input-base w-40"
                />
              </div>
            )}
          </div>

          {tags.length > 0 && (
            <div>
              <div className="mb-2 text-sm font-medium text-neutral-700 dark:text-neutral-300">
                Теги
              </div>
              <div className="flex flex-wrap gap-2">
                {tags.map((tag) => {
                  const active = selectedTags.includes(tag.id);
                  return (
                    <button
                      key={tag.id}
                      type="button"
                      disabled={busy}
                      onClick={() => toggleTag(tag.id)}
                      className={[
                        'rounded-lg border px-2.5 py-1 text-xs font-medium transition-colors',
                        active
                          ? 'border-accent bg-accent/10 text-accent dark:border-accent-dark dark:bg-accent-dark/20 dark:text-accent-dark'
                          : 'border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300',
                      ].join(' ')}
                    >
                      #{tag.name}
                    </button>
                  );
                })}
              </div>
            </div>
          )}

          <div className="space-y-2.5">
            <div className="text-sm font-medium text-neutral-700 dark:text-neutral-300">
              Шаблон чек-листа (подзадач)
            </div>
            <div className="flex gap-2">
              <input
                type="text"
                value={newChecklistText}
                onChange={(e) => setNewChecklistText(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    addChecklistItem();
                  }
                }}
                disabled={busy}
                placeholder="Добавить пункт подзадачи..."
                className="input-base h-10 flex-1"
              />
              <button
                type="button"
                onClick={addChecklistItem}
                disabled={busy || !newChecklistText.trim()}
                className="btn-secondary h-10 px-4 text-xs"
              >
                <Plus className="h-4 w-4" />
                <span>Добавить</span>
              </button>
            </div>
            {checklist.length > 0 && (
              <div className="space-y-1.5">
                {checklist.map((item, idx) => (
                  <div
                    key={`${idx}-${item}`}
                    className="flex items-center justify-between gap-2 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-3.5 py-2 text-xs text-neutral-800 dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200"
                  >
                    <span>{item}</span>
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => setChecklist((prev) => prev.filter((_, i) => i !== idx))}
                      className="text-neutral-400 hover:text-red-600"
                    >
                      <Trash2 className="h-3.5 w-3.5" />
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>

          <label className="flex cursor-pointer items-center gap-2.5 text-sm font-medium text-neutral-700 dark:text-neutral-300">
            <input
              type="checkbox"
              checked={isActive}
              onChange={(e) => setIsActive(e.target.checked)}
              disabled={busy}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Правило активно (автоматически создавать задачи по расписанию)</span>
          </label>
        </div>

        <div className="flex justify-end gap-3 border-t border-neutral-200/80 px-7 py-4 dark:border-neutral-800">
          <button type="button" onClick={onClose} disabled={busy} className="btn-secondary">
            Отмена
          </button>
          <button type="submit" disabled={busy} className="btn-primary min-w-[160px]">
            <Save className="h-4 w-4" />
            <span>{busy ? 'Сохранение...' : isEdit ? 'Сохранить' : 'Создать правило'}</span>
          </button>
        </div>
      </form>
    </div>
  );
};
