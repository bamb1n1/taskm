import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  Clock,
  Pause,
  Pencil,
  Play,
  Plus,
  Repeat,
  Shield,
  Trash2,
  Zap,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kanbanApi, recurringApi, tagsApi, taskTypesApi, usersApi } from '../api/endpoints';
import { RecurringRuleModal } from '../components/recurring/RecurringRuleModal';
import { useBranding } from '../context/BrandingContext';
import type { Column, RecurringTaskRule, Tag, TaskType, UserShort } from '../types';
import { PRIORITY_CONFIG } from '../utils/taskHelpers';

interface RecurringTasksPageProps {
  onSelectTask?: (taskId: number) => void;
  onTaskCreated?: () => void;
}

const WEEKDAY_NAMES_ACC = [
  'понедельник',
  'вторник',
  'среду',
  'четверг',
  'пятницу',
  'субботу',
  'воскресенье',
];
const WEEKDAY_SHORT = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

function formatScheduleText(rule: RecurringTaskRule): string {
  const timeStr = rule.run_time || '09:00';
  switch (rule.schedule_type) {
    case 'daily':
      return `Ежедневно в ${timeStr}`;
    case 'interval_days':
      return rule.interval_value === 1
        ? `Ежедневно в ${timeStr}`
        : `Каждые ${rule.interval_value} дн. в ${timeStr}`;
    case 'weekly': {
      const days = rule.days_of_week ?? [];
      if (days.length === 1) {
        const d = days[0];
        const prefix = d === 2 || d === 4 || d === 5 ? 'Каждую' : d === 6 ? 'Каждое' : 'Каждый';
        return `${prefix} ${WEEKDAY_NAMES_ACC[d] ?? 'день'} в ${timeStr}`;
      }
      const list = days.map((d) => WEEKDAY_SHORT[d] ?? String(d)).join(', ');
      return `По ${list} в ${timeStr}`;
    }
    case 'monthly':
      return `${rule.day_of_month ?? 1}-го числа каждого месяца в ${timeStr}`;
    default:
      return `По расписанию в ${timeStr}`;
  }
}

function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return '—';
  const normalized = iso.endsWith('Z') || iso.includes('+') ? iso : `${iso}Z`;
  const d = new Date(normalized);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export const RecurringTasksPage: React.FC<RecurringTasksPageProps> = ({
  onSelectTask,
  onTaskCreated,
}) => {
  const { dutyModuleEnabled } = useBranding();

  const [rules, setRules] = useState<RecurringTaskRule[]>([]);
  const [users, setUsers] = useState<UserShort[]>([]);
  const [taskTypes, setTaskTypes] = useState<TaskType[]>([]);
  const [columns, setColumns] = useState<Column[]>([]);
  const [tags, setTags] = useState<Tag[]>([]);

  const [isLoading, setIsLoading] = useState(true);
  const [busyId, setBusyId] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<{ text: string; taskId?: number } | null>(null);

  const [modalState, setModalState] = useState<{ open: boolean; rule: RecurringTaskRule | null }>({
    open: false,
    rule: null,
  });

  const loadAll = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const [rulesData, usersData, typesData, colsData, tagsData] = await Promise.all([
        recurringApi.list(),
        usersApi.getDirectory(),
        taskTypesApi.list(true),
        kanbanApi.listColumns(),
        tagsApi.list(),
      ]);
      setRules(rulesData);
      setUsers(usersData);
      setTaskTypes(typesData);
      setColumns(colsData);
      setTags(tagsData);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить правила повторяющихся задач.'));
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    loadAll();
  }, [loadAll]);

  const handleToggleActive = async (rule: RecurringTaskRule) => {
    setBusyId(rule.id);
    setError(null);
    setNotice(null);
    try {
      await recurringApi.update(rule.id, { is_active: !rule.is_active });
      await loadAll();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось изменить статус правила.'));
    } finally {
      setBusyId(null);
    }
  };

  const handleRunNow = async (rule: RecurringTaskRule) => {
    setBusyId(rule.id);
    setError(null);
    setNotice(null);
    try {
      const created = await recurringApi.runNow(rule.id);
      setNotice({
        text: `Задача «${created.title}» (#${created.id}) успешно создана.`,
        taskId: created.id,
      });
      onTaskCreated?.();
      await loadAll();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось выполнить ручной запуск правила.'));
    } finally {
      setBusyId(null);
    }
  };

  const handleDelete = async (rule: RecurringTaskRule) => {
    if (!window.confirm(`Удалить правило «${rule.title}»? Уже созданные задачи останутся на доске.`)) {
      return;
    }
    setBusyId(rule.id);
    setError(null);
    setNotice(null);
    try {
      await recurringApi.delete(rule.id);
      setNotice({ text: `Правило «${rule.title}» удалено.` });
      await loadAll();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить правило.'));
    } finally {
      setBusyId(null);
    }
  };

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Повторяющиеся задачи
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Автоматическое создание регулярных задач по расписанию (проверка каждую минуту)
          </p>
        </div>
        <button
          type="button"
          onClick={() => setModalState({ open: true, rule: null })}
          className="btn-primary px-5"
        >
          <Plus className="h-5 w-5" />
          <span>Новое правило</span>
        </button>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {notice && (
        <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-emerald-200 bg-emerald-50 px-5 py-3.5 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
          <div className="flex items-center gap-2.5">
            <CheckCircle2 className="h-5 w-5 shrink-0" />
            <span>{notice.text}</span>
          </div>
          {notice.taskId && onSelectTask && (
            <button
              type="button"
              onClick={() => onSelectTask(notice.taskId!)}
              className="btn-secondary h-8 px-3 text-xs"
            >
              Открыть задачу
            </button>
          )}
        </div>
      )}

      <div className="card-surface overflow-hidden">
        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка правил...</div>
        ) : rules.length === 0 ? (
          <div className="flex flex-col items-center justify-center py-16 text-center">
            <Repeat className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
            <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
              Правил повторения пока нет
            </p>
            <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
              Создайте первое правило, чтобы система автоматически ставила регулярные задачи
            </p>
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full border-collapse text-left">
              <thead>
                <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                  <th className="px-6 py-3.5">Задача</th>
                  <th className="px-6 py-3.5">Расписание</th>
                  <th className="px-6 py-3.5">Исполнитель</th>
                  <th className="px-6 py-3.5">Следующий запуск</th>
                  <th className="px-6 py-3.5">Статус</th>
                  <th className="px-6 py-3.5 text-right">Действия</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
                {rules.map((rule) => {
                  const prio = PRIORITY_CONFIG[rule.priority];
                  const isBusy = busyId === rule.id;
                  return (
                    <tr
                      key={rule.id}
                      className="transition-colors hover:bg-neutral-50/70 dark:hover:bg-neutral-800/40"
                    >
                      <td className="px-6 py-4">
                        <div className="font-semibold text-neutral-900 dark:text-white">
                          {rule.title}
                        </div>
                        <div className="mt-1 flex flex-wrap items-center gap-1.5 text-xs">
                          <span
                            className="inline-flex items-center gap-1 rounded-md px-2 py-0.5 font-medium"
                            style={{
                              backgroundColor: `${rule.task_type.color_hex}18`,
                              color: rule.task_type.color_hex,
                            }}
                          >
                            {rule.task_type.name}
                          </span>
                          <span className={['rounded-md px-2 py-0.5 font-medium', prio.badgeClass].join(' ')}>
                            {prio.label}
                          </span>
                          {rule.checklist_template.length > 0 && (
                            <span className="text-neutral-400">
                              • Подзадач: {rule.checklist_template.length}
                            </span>
                          )}
                        </div>
                      </td>
                      <td className="px-6 py-4 text-xs font-medium text-neutral-700 dark:text-neutral-200">
                        <div className="flex items-center gap-1.5">
                          <Repeat className="h-3.5 w-3.5 shrink-0 text-neutral-400" />
                          <span>{formatScheduleText(rule)}</span>
                        </div>
                        <div className="mt-0.5 text-neutral-400">
                          Дедлайн: +{rule.deadline_offset_hours} ч.
                        </div>
                      </td>
                      <td className="px-6 py-4 text-xs">
                        {rule.assign_to_current_duty && dutyModuleEnabled ? (
                          <div className="space-y-1">
                            <span className="inline-flex items-center gap-1 rounded-lg bg-indigo-50 px-2.5 py-1 font-semibold text-indigo-700 dark:bg-indigo-950/60 dark:text-indigo-300">
                              <Shield className="h-3.5 w-3.5" />
                              Текущий дежурный
                            </span>
                            {rule.assignee && (
                              <div className="text-[11px] text-neutral-400">
                                Резерв: {rule.assignee.full_name}
                              </div>
                            )}
                          </div>
                        ) : rule.assignee ? (
                          <span className="font-medium text-neutral-800 dark:text-neutral-200">
                            {rule.assignee.full_name}
                          </span>
                        ) : (
                          <span className="text-neutral-400">Не назначен</span>
                        )}
                      </td>
                      <td className="px-6 py-4 text-xs tabular-nums text-neutral-700 dark:text-neutral-300">
                        <div className="inline-flex items-center gap-1.5">
                          <Clock className="h-3.5 w-3.5 text-neutral-400" />
                          <span>{formatDateTime(rule.next_run_at)}</span>
                        </div>
                        {rule.last_run_at && (
                          <div className="mt-0.5 text-[11px] text-neutral-400">
                            Посл.: {formatDateTime(rule.last_run_at)}
                          </div>
                        )}
                      </td>
                      <td className="px-6 py-4">
                        <button
                          type="button"
                          disabled={isBusy}
                          onClick={() => handleToggleActive(rule)}
                          title={rule.is_active ? 'Поставить на паузу' : 'Активировать'}
                          className={[
                            'inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1 text-xs font-semibold transition-colors',
                            rule.is_active
                              ? 'bg-emerald-50 text-emerald-700 hover:bg-emerald-100 dark:bg-emerald-950/50 dark:text-emerald-300'
                              : 'bg-neutral-200/80 text-neutral-600 hover:bg-neutral-300/70 dark:bg-neutral-800 dark:text-neutral-400',
                          ].join(' ')}
                        >
                          {rule.is_active ? (
                            <>
                              <Play className="h-3 w-3" />
                              <span>Активно</span>
                            </>
                          ) : (
                            <>
                              <Pause className="h-3 w-3" />
                              <span>На паузе</span>
                            </>
                          )}
                        </button>
                      </td>
                      <td className="px-6 py-4">
                        <div className="flex items-center justify-end gap-1.5">
                          <button
                            type="button"
                            disabled={isBusy}
                            onClick={() => handleRunNow(rule)}
                            title="Запустить сейчас (создать задачу)"
                            className="btn-secondary h-9 px-3 text-xs"
                          >
                            <Zap className="h-3.5 w-3.5 text-amber-500" />
                            <span>Запустить</span>
                          </button>
                          <button
                            type="button"
                            disabled={isBusy}
                            onClick={() => setModalState({ open: true, rule })}
                            title="Редактировать"
                            className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300 dark:hover:bg-neutral-800"
                          >
                            <Pencil className="h-4 w-4" />
                          </button>
                          <button
                            type="button"
                            disabled={isBusy}
                            onClick={() => handleDelete(rule)}
                            title="Удалить"
                            className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-400 dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                          >
                            <Trash2 className="h-4 w-4" />
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>

      <RecurringRuleModal
        isOpen={modalState.open}
        rule={modalState.rule}
        users={users}
        taskTypes={taskTypes}
        columns={columns}
        tags={tags}
        onClose={() => setModalState({ open: false, rule: null })}
        onSaved={loadAll}
      />
    </div>
  );
};
