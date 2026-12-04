import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  BarChart3,
  CheckCircle2,
  Download,
  RotateCcw,
  TrendingUp,
  XCircle,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { analyticsApi } from '../api/endpoints';
import type { EmployeeAnalyticsResponse } from '../types';
import { getInitials } from '../utils/taskHelpers';

export const AnalyticsPage: React.FC = () => {
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [includeInactive, setIncludeInactive] = useState(false);
  const [data, setData] = useState<EmployeeAnalyticsResponse | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadAnalytics = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const res = await analyticsApi.getEmployeesStats({
        date_from: dateFrom || undefined,
        date_to: dateTo || undefined,
        include_inactive: includeInactive,
      });
      setData(res);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить статистику по сотрудникам.'));
    } finally {
      setIsLoading(false);
    }
  }, [dateFrom, dateTo, includeInactive]);

  useEffect(() => {
    loadAnalytics();
  }, [loadAnalytics]);

  const handleResetFilters = () => {
    setDateFrom('');
    setDateTo('');
    setIncludeInactive(false);
  };

  const hasFilters = Boolean(dateFrom || dateTo || includeInactive);

  return (
    <div className="space-y-5">
      {/* Заголовок */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Аналитика
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Соотношение успешно закрытых и невыполненных задач по каждому сотруднику
          </p>
        </div>
        <button
          type="button"
          onClick={async () => {
            try {
              await analyticsApi.exportEmployeesCsv({
                date_from: dateFrom || undefined,
                date_to: dateTo || undefined,
                include_inactive: includeInactive,
              });
            } catch (err) {
              setError(extractApiErrorMessage(err, 'Не удалось выгрузить аналитику в CSV.'));
            }
          }}
          className="btn-secondary"
        >
          <Download className="h-4 w-4" />
          <span>Экспорт CSV</span>
        </button>
      </div>

      {/* Фильтры периода */}
      <div className="card-surface flex flex-wrap items-end justify-between gap-4 p-4">
        <div className="flex flex-wrap items-end gap-4">
          <div>
            <label
              htmlFor="analytics-date-from"
              className="mb-1.5 block text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400"
            >
              Дедлайн с
            </label>
            <input
              id="analytics-date-from"
              type="date"
              value={dateFrom}
              onChange={(e) => setDateFrom(e.target.value)}
              className="input-base w-[180px] tabular-nums"
            />
          </div>
          <div>
            <label
              htmlFor="analytics-date-to"
              className="mb-1.5 block text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400"
            >
              Дедлайн по
            </label>
            <input
              id="analytics-date-to"
              type="date"
              value={dateTo}
              onChange={(e) => setDateTo(e.target.value)}
              className="input-base w-[180px] tabular-nums"
            />
          </div>
          <label className="flex h-11 cursor-pointer select-none items-center gap-2.5 rounded-xl border border-neutral-200 px-4 text-sm font-medium text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:text-neutral-200 dark:hover:bg-neutral-800">
            <input
              type="checkbox"
              checked={includeInactive}
              onChange={(e) => setIncludeInactive(e.target.checked)}
              className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
            />
            <span>Включать отключённых</span>
          </label>
        </div>
        {hasFilters && (
          <button type="button" onClick={handleResetFilters} className="btn-secondary">
            <RotateCcw className="h-4 w-4" />
            <span>Сбросить</span>
          </button>
        )}
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      {/* Сводные карточки команды */}
      {data && (
        <div className="grid grid-cols-3 gap-4">
          <div className="card-surface flex items-center justify-between px-6 py-5">
            <div>
              <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                Выполнено («Закрыта»)
              </div>
              <div className="mt-1.5 text-3xl font-semibold tabular-nums text-emerald-600 dark:text-emerald-400">
                {data.summary.total_completed}
              </div>
            </div>
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-emerald-50 text-emerald-600 dark:bg-emerald-950/50 dark:text-emerald-400">
              <CheckCircle2 className="h-6 w-6" />
            </div>
          </div>
          <div className="card-surface flex items-center justify-between px-6 py-5">
            <div>
              <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                Завалено («Задача невыполнена»)
              </div>
              <div className="mt-1.5 text-3xl font-semibold tabular-nums text-red-600 dark:text-red-400">
                {data.summary.total_failed}
              </div>
            </div>
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-red-50 text-red-600 dark:bg-red-950/50 dark:text-red-400">
              <XCircle className="h-6 w-6" />
            </div>
          </div>
          <div className="card-surface flex items-center justify-between px-6 py-5">
            <div>
              <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                Общий % успешности
              </div>
              <div className="mt-1.5 text-3xl font-semibold tabular-nums text-neutral-900 dark:text-white">
                {data.summary.total_finalized > 0
                  ? `${data.summary.completed_percent.toFixed(1)}%`
                  : '—'}
              </div>
            </div>
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-neutral-100 text-neutral-800 dark:bg-neutral-800 dark:text-neutral-100">
              <TrendingUp className="h-6 w-6" />
            </div>
          </div>
        </div>
      )}

      {/* Таблица по сотрудникам */}
      {isLoading ? (
        <div className="card-surface h-64 animate-pulse" />
      ) : !data || data.employees.length === 0 ? (
        <div className="card-surface flex flex-col items-center justify-center py-20 text-center">
          <BarChart3 className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
          <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
            Нет данных за выбранный период
          </p>
        </div>
      ) : (
        <div className="card-surface overflow-hidden">
          <table className="w-full border-collapse text-left">
            <thead>
              <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                <th className="px-6 py-4">Сотрудник</th>
                <th className="px-6 py-4 text-right">Выполнено («Закрыта»)</th>
                <th className="px-6 py-4 text-right">Завалено («Задача невыполнена»)</th>
                <th className="w-[260px] px-6 py-4 text-right">% успешности</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
              {data.employees.map((row) => {
                const hasFinalized = row.total_finalized > 0;
                const pct = row.completed_percent;
                return (
                  <tr
                    key={row.user_id}
                    className="transition-colors hover:bg-neutral-50/80 dark:hover:bg-neutral-800/40"
                  >
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3.5">
                        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                          {getInitials(row.full_name)}
                        </div>
                        <div>
                          <div className="flex items-center gap-2">
                            <span className="text-sm font-semibold text-neutral-900 dark:text-white">
                              {row.full_name}
                            </span>
                            {!row.is_active && (
                              <span className="rounded-md bg-neutral-200/80 px-2 py-0.5 text-[11px] font-medium text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400">
                                Отключён
                              </span>
                            )}
                          </div>
                          <div className="text-xs text-neutral-500 dark:text-neutral-400">
                            {row.role_name} • В работе сейчас: {row.in_progress_count}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td className="px-6 py-4 text-right">
                      <span className="inline-flex min-w-[44px] justify-center rounded-lg bg-emerald-50 px-3 py-1 text-sm font-semibold tabular-nums text-emerald-700 dark:bg-emerald-950/50 dark:text-emerald-300">
                        {row.completed_count}
                      </span>
                    </td>
                    <td className="px-6 py-4 text-right">
                      <span
                        className={[
                          'inline-flex min-w-[44px] justify-center rounded-lg px-3 py-1 text-sm font-semibold tabular-nums',
                          row.failed_count > 0
                            ? 'bg-red-50 text-red-700 dark:bg-red-950/50 dark:text-red-300'
                            : 'bg-neutral-100 text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400',
                        ].join(' ')}
                      >
                        {row.failed_count}
                      </span>
                    </td>
                    <td className="px-6 py-4">
                      {hasFinalized ? (
                        <div className="flex items-center justify-end gap-3">
                          <div className="h-2.5 w-32 overflow-hidden rounded-full bg-neutral-200 dark:bg-neutral-800">
                            <div
                              className={[
                                'h-full rounded-full transition-all',
                                pct >= 80
                                  ? 'bg-emerald-500'
                                  : pct >= 50
                                    ? 'bg-amber-500'
                                    : 'bg-red-500',
                              ].join(' ')}
                              style={{ width: `${Math.min(100, Math.max(0, pct))}%` }}
                            />
                          </div>
                          <span className="w-14 text-right text-sm font-semibold tabular-nums text-neutral-900 dark:text-white">
                            {pct.toFixed(1)}%
                          </span>
                        </div>
                      ) : (
                        <div className="text-right text-sm text-neutral-400 dark:text-neutral-500">
                          Нет закрытых
                        </div>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
};
