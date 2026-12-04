import React, { useCallback, useEffect, useState } from 'react';
import { AlertCircle, ChevronLeft, ChevronRight, RotateCcw } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { auditApi, type AuditLogItem } from '../../api/endpoints';

const PAGE_SIZE = 25;

function formatDateTime(iso: string): string {
  const norm = iso.endsWith('Z') || iso.includes('+') ? iso : `${iso}Z`;
  const d = new Date(norm);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  });
}

export const AuditAdminTab: React.FC = () => {
  const [items, setItems] = useState<AuditLogItem[]>([]);
  const [actionOptions, setActionOptions] = useState<Array<{ code: string; label: string }>>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [action, setAction] = useState('');
  const [actor, setActor] = useState('');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await auditApi.list({
        action: action.trim() || undefined,
        actor_username: actor.trim() || undefined,
        date_from: dateFrom || undefined,
        date_to: dateTo || undefined,
        limit: PAGE_SIZE,
        offset: (page - 1) * PAGE_SIZE,
      });
      setItems(res.items);
      setTotal(res.total);
      if (res.action_options?.length) setActionOptions(res.action_options);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить журнал аудита.'));
    } finally {
      setLoading(false);
    }
  }, [action, actor, dateFrom, dateTo, page]);

  useEffect(() => {
    load();
  }, [load]);

  const totalPages = Math.max(1, Math.ceil(total / PAGE_SIZE));

  return (
    <div className="space-y-4">
      <div className="card-surface flex flex-wrap items-end gap-3 p-4">
        <div className="min-w-[240px] flex-1">
          <label className="mb-1 block text-xs font-medium text-neutral-500">Тип события</label>
          <select
            value={action}
            onChange={(e) => {
              setAction(e.target.value);
              setPage(1);
            }}
            className="input-base"
          >
            <option value="">Все события</option>
            {actionOptions.map((opt) => (
              <option key={opt.code} value={opt.code}>
                {opt.label}
              </option>
            ))}
          </select>
        </div>
        <div className="w-[180px]">
          <label className="mb-1 block text-xs font-medium text-neutral-500">Пользователь</label>
          <input
            type="text"
            value={actor}
            onChange={(e) => {
              setActor(e.target.value);
              setPage(1);
            }}
            placeholder="логин"
            className="input-base"
          />
        </div>
        <div className="w-[160px]">
          <label className="mb-1 block text-xs font-medium text-neutral-500">С даты</label>
          <input
            type="date"
            value={dateFrom}
            onChange={(e) => {
              setDateFrom(e.target.value);
              setPage(1);
            }}
            className="input-base"
          />
        </div>
        <div className="w-[160px]">
          <label className="mb-1 block text-xs font-medium text-neutral-500">По дату</label>
          <input
            type="date"
            value={dateTo}
            onChange={(e) => {
              setDateTo(e.target.value);
              setPage(1);
            }}
            className="input-base"
          />
        </div>
        {(action || actor || dateFrom || dateTo) && (
          <button
            type="button"
            onClick={() => {
              setAction('');
              setActor('');
              setDateFrom('');
              setDateTo('');
              setPage(1);
            }}
            className="btn-secondary"
          >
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

      <div className="card-surface overflow-hidden">
        {loading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка журнала...</div>
        ) : items.length === 0 ? (
          <div className="p-10 text-center text-sm text-neutral-500">Записи не найдены</div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full border-collapse text-left text-sm">
              <thead>
                <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
                  <th className="px-4 py-3">Время</th>
                  <th className="px-4 py-3">Пользователь</th>
                  <th className="px-4 py-3">Событие</th>
                  <th className="px-4 py-3">Объект</th>
                  <th className="px-4 py-3">IP</th>
                  <th className="px-4 py-3">Детали</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
                {items.map((row) => (
                  <tr key={row.id} className="hover:bg-neutral-50/70 dark:hover:bg-neutral-800/40">
                    <td className="whitespace-nowrap px-4 py-3 text-xs tabular-nums text-neutral-500">
                      {formatDateTime(row.created_at)}
                    </td>
                    <td className="px-4 py-3 font-medium text-neutral-900 dark:text-white">
                      @{row.actor_username}
                    </td>
                    <td className="px-4 py-3">
                      <span
                        title={row.action}
                        className="inline-block rounded-md bg-neutral-100 px-2.5 py-1 text-xs font-medium text-neutral-800 dark:bg-neutral-800 dark:text-neutral-200"
                      >
                        {row.action_label || row.action}
                      </span>
                    </td>
                    <td className="whitespace-nowrap px-4 py-3 text-xs text-neutral-600 dark:text-neutral-300">
                      {row.entity_label || '—'}
                    </td>
                    <td className="px-4 py-3 font-mono text-xs text-neutral-500">
                      {row.ip_address || '—'}
                    </td>
                    <td
                      title={row.details_text || undefined}
                      className="max-w-sm truncate px-4 py-3 text-xs text-neutral-600 dark:text-neutral-300"
                    >
                      {row.details_text || '—'}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {total > PAGE_SIZE && (
        <div className="flex items-center justify-between text-xs text-neutral-500">
          <span>
            Всего записей: {total} • Страница {page} из {totalPages}
          </span>
          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={page <= 1}
              onClick={() => setPage((p) => Math.max(1, p - 1))}
              className="btn-secondary h-9 px-3 disabled:opacity-40"
            >
              <ChevronLeft className="h-4 w-4" />
            </button>
            <button
              type="button"
              disabled={page >= totalPages}
              onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
              className="btn-secondary h-9 px-3 disabled:opacity-40"
            >
              <ChevronRight className="h-4 w-4" />
            </button>
          </div>
        </div>
      )}
    </div>
  );
};
