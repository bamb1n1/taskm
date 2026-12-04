import React, { useCallback, useEffect, useState } from 'react';
import { ChevronLeft, ChevronRight, RotateCcw, Search } from 'lucide-react';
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
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [action, setAction] = useState('');
  const [actor, setActor] = useState('');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [loading, setLoading] = useState(true);

  const load = useCallback(async () => {
    setLoading(true);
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
        <div className="min-w-[180px] flex-1">
          <label className="mb-1 block text-xs font-medium text-neutral-500">Событие</label>
          <div className="relative">
            <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
            <input
              type="text"
              value={action}
              onChange={(e) => {
                setAction(e.target.value);
                setPage(1);
              }}
              placeholder="auth.login, db.reset, task..."
              className="input-base pl-9"
            />
          </div>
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
                      <span className="rounded-md bg-neutral-100 px-2 py-0.5 font-mono text-xs text-neutral-800 dark:bg-neutral-800 dark:text-neutral-200">
                        {row.action}
                      </span>
                    </td>
                    <td className="px-4 py-3 text-xs text-neutral-600 dark:text-neutral-300">
                      {row.entity_type ? `${row.entity_type}${row.entity_id ? ` #${row.entity_id}` : ''}` : '—'}
                    </td>
                    <td className="px-4 py-3 font-mono text-xs text-neutral-500">
                      {row.ip_address || '—'}
                    </td>
                    <td className="max-w-xs truncate px-4 py-3 text-xs text-neutral-500">
                      {row.details ? JSON.stringify(row.details) : '—'}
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
