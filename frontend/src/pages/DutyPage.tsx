import React, { useCallback, useEffect, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import {
  AlertCircle,
  AlertTriangle,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Clock,
  Download,
  FileText,
  Send,
  Settings2,
  Shield,
  ShieldAlert,
  UserPlus,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { dutyApi } from '../api/endpoints';
import { DutyEmergencyModal } from '../components/duty/DutyEmergencyModal';
import { DutyHandoverModal } from '../components/duty/DutyHandoverModal';
import { DutyTemplateModal } from '../components/duty/DutyTemplateModal';
import { useAuth } from '../context/AuthContext';
import type { DutyHandoverListItem, DutyHandoverStatus, DutyState } from '../types';
import { getInitials } from '../utils/taskHelpers';

const PAGE_SIZE = 10;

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

function getStatusBadge(item: DutyHandoverListItem): { label: string; cls: string } {
  if (item.handover_type === 'emergency') {
    return {
      label: 'Аварийная смена',
      cls: 'bg-red-50 text-red-700 dark:bg-red-950/60 dark:text-red-300',
    };
  }
  if (item.handover_type === 'initial_assign') {
    return {
      label: 'Назначение',
      cls: 'bg-sky-50 text-sky-700 dark:bg-sky-950/60 dark:text-sky-300',
    };
  }
  switch (item.status) {
    case 'submitted':
      return {
        label: 'Ожидает принятия',
        cls: 'bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300',
      };
    case 'accepted':
      return {
        label: 'Передано, не разрешено',
        cls: 'bg-indigo-50 text-indigo-700 dark:bg-indigo-950/60 dark:text-indigo-300',
      };
    case 'approved':
      return {
        label: 'Разрешено',
        cls: 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300',
      };
    default:
      return {
        label: 'Отозвано',
        cls: 'bg-neutral-100 text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400',
      };
  }
}

export const DutyPage: React.FC = () => {
  const { user, isAdmin, isManager, refreshUser } = useAuth();
  const isPrivileged = isAdmin || isManager;

  const [state, setState] = useState<DutyState | null>(null);
  const [items, setItems] = useState<DutyHandoverListItem[]>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [statusFilter, setStatusFilter] = useState<DutyHandoverStatus | ''>('');
  const [fromUserId, setFromUserId] = useState<number | ''>('');
  const [toUserId, setToUserId] = useState<number | ''>('');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [isTemplateOpen, setIsTemplateOpen] = useState(false);
  const [emergencyMode, setEmergencyMode] = useState<'initial' | 'emergency' | null>(null);
  const [searchParams, setSearchParams] = useSearchParams();
  const [handoverModal, setHandoverModal] = useState<{ open: boolean; id: number | null }>({
    open: false,
    id: null,
  });

  useEffect(() => {
    const raw = searchParams.get('handover');
    if (raw) {
      const parsed = Number(raw);
      if (Number.isInteger(parsed) && parsed > 0) {
        setHandoverModal({ open: true, id: parsed });
      }
      setSearchParams({}, { replace: true });
    }
  }, [searchParams, setSearchParams]);

  const loadAll = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const [st, list] = await Promise.all([
        dutyApi.getState(),
        dutyApi.listHandovers({
          status: statusFilter || undefined,
          from_user_id: fromUserId === '' ? undefined : fromUserId,
          to_user_id: toUserId === '' ? undefined : toUserId,
          date_from: dateFrom || undefined,
          date_to: dateTo || undefined,
          limit: PAGE_SIZE,
          offset: (page - 1) * PAGE_SIZE,
        }),
      ]);
      setState(st);
      setItems(list.items);
      setTotal(list.total);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить данные раздела «Дежурства».'));
    } finally {
      setIsLoading(false);
    }
  }, [page, statusFilter, fromUserId, toUserId, dateFrom, dateTo]);

  useEffect(() => {
    loadAll();
  }, [loadAll]);

  const handleChanged = async () => {
    await refreshUser();
    await loadAll();
  };

  const isCurrentDuty = Boolean(user && state?.current_user && state.current_user.id === user.id);
  const pending = state?.pending_handover ?? null;
  const canSubmit = isCurrentDuty && !pending;
  const canEditPending = Boolean(pending && user && pending.from_user?.id === user.id);
  const canAcceptPending = Boolean(
    pending && user && user.is_duty_eligible && pending.from_user?.id !== user.id && !isCurrentDuty
  );

  const totalPages = Math.max(1, Math.ceil(total / PAGE_SIZE));

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Дежурства
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Управление сменами, карточками передачи и дежурными задачами
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-2.5">
          <button
            type="button"
            onClick={async () => {
              try {
                await dutyApi.exportHandoversCsv({
                  status: statusFilter || undefined,
                  from_user_id: fromUserId || undefined,
                  to_user_id: toUserId || undefined,
                  date_from: dateFrom || undefined,
                  date_to: dateTo || undefined,
                });
              } catch (err) {
                setError(extractApiErrorMessage(err, 'Не удалось выгрузить журнал дежурств в CSV.'));
              }
            }}
            className="btn-secondary"
          >
            <Download className="h-4 w-4" />
            <span>Экспорт CSV</span>
          </button>
          {isAdmin && (
            <button
              type="button"
              onClick={() => setIsTemplateOpen(true)}
              className="btn-secondary"
            >
              <Settings2 className="h-4 w-4" />
              <span>Настроить шаблон</span>
            </button>
          )}
          {isPrivileged && !state?.current_user && (
            <button
              type="button"
              onClick={() => setEmergencyMode('initial')}
              className="btn-primary"
            >
              <UserPlus className="h-4 w-4" />
              <span>Назначить первого дежурного</span>
            </button>
          )}
          {isPrivileged && state?.current_user && (
            <button
              type="button"
              onClick={() => setEmergencyMode('emergency')}
              className="btn-secondary border-red-200 text-red-600 hover:bg-red-50 dark:border-red-900/60 dark:text-red-400 dark:hover:bg-red-950/40"
            >
              <ShieldAlert className="h-4 w-4" />
              <span>Аварийно сменить</span>
            </button>
          )}
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      <div className="card-surface flex flex-wrap items-center justify-between gap-5 p-6">
        <div className="flex items-center gap-4">
          <div className="flex h-14 w-14 shrink-0 items-center justify-center rounded-2xl bg-neutral-900 text-sm font-semibold text-white dark:bg-white dark:text-neutral-900">
            {state?.current_user ? getInitials(state.current_user.full_name) : <Shield className="h-6 w-6" />}
          </div>
          <div>
            <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
              Текущий активный дежурный
            </div>
            <div className="mt-1 text-xl font-semibold text-neutral-900 dark:text-white">
              {state?.current_user ? state.current_user.full_name : 'Дежурный не назначен'}
            </div>
            <div className="mt-0.5 flex items-center gap-2 text-xs text-neutral-500 dark:text-neutral-400">
              {state?.current_user ? (
                <>
                  <span>@{state.current_user.username}</span>
                  <span>•</span>
                  <span className="inline-flex items-center gap-1">
                    <Clock className="h-3.5 w-3.5" />
                    Заступил: {formatDateTime(state.shift_started_at)}
                  </span>
                </>
              ) : (
                <span>Администратор или руководитель должен назначить первого дежурного</span>
              )}
            </div>
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-3">
          {canSubmit && (
            <button
              type="button"
              onClick={() => setHandoverModal({ open: true, id: null })}
              className="btn-primary px-6"
            >
              <Send className="h-4 w-4" />
              <span>Сдать дежурство</span>
            </button>
          )}
          {canEditPending && pending && (
            <button
              type="button"
              onClick={() => setHandoverModal({ open: true, id: pending.id })}
              className="btn-primary px-5"
            >
              <FileText className="h-4 w-4" />
              <span>Редактировать / Отозвать сдачу</span>
            </button>
          )}
          {canAcceptPending && pending && (
            <button
              type="button"
              onClick={() => setHandoverModal({ open: true, id: pending.id })}
              className="btn-primary bg-emerald-600 px-6 hover:bg-emerald-700 dark:bg-emerald-600 dark:hover:bg-emerald-500"
            >
              <CheckCircle2 className="h-4 w-4" />
              <span>Принять дежурство</span>
            </button>
          )}
        </div>
      </div>

      {pending && (
        <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-amber-200/90 bg-amber-50/80 px-5 py-3.5 text-sm text-amber-900 dark:border-amber-900/60 dark:bg-amber-950/35 dark:text-amber-200">
          <div className="flex items-center gap-2.5">
            <AlertTriangle className="h-5 w-5 shrink-0" />
            <span>
              Сотрудник <strong>{pending.from_user?.full_name}</strong> оформил сдачу дежурства (
              {formatDateTime(pending.submitted_at)}) и ожидает принятия смены.
            </span>
          </div>
          <button
            type="button"
            onClick={() => setHandoverModal({ open: true, id: pending.id })}
            className="btn-secondary h-9 px-3.5 text-xs"
          >
            Открыть карточку
          </button>
        </div>
      )}

      <div className="card-surface overflow-hidden">
        <div className="space-y-3 border-b border-neutral-200/80 px-6 py-4 dark:border-neutral-800">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
              Журнал передач дежурства ({total})
            </h2>
            {(statusFilter || fromUserId !== '' || toUserId !== '' || dateFrom || dateTo) && (
              <button
                type="button"
                onClick={() => {
                  setStatusFilter('');
                  setFromUserId('');
                  setToUserId('');
                  setDateFrom('');
                  setDateTo('');
                  setPage(1);
                }}
                className="inline-flex items-center gap-1.5 rounded-lg px-2.5 py-1.5 text-xs font-medium text-neutral-500 transition-colors hover:bg-neutral-100 hover:text-neutral-900 dark:text-neutral-400 dark:hover:bg-neutral-800 dark:hover:text-white"
              >
                <X className="h-3.5 w-3.5" />
                <span>Сбросить фильтры</span>
              </button>
            )}
          </div>
          <div className="grid grid-cols-1 gap-2.5 sm:grid-cols-2 lg:grid-cols-5">
            <select
              value={fromUserId}
              onChange={(e) => {
                setFromUserId(e.target.value ? Number(e.target.value) : '');
                setPage(1);
              }}
              aria-label="Кто сдал"
              className="input-base h-10"
            >
              <option value="">Кто сдал: все</option>
              {(state?.eligible_users ?? []).map((u) => (
                <option key={u.id} value={u.id}>
                  {u.full_name}
                </option>
              ))}
            </select>
            <select
              value={toUserId}
              onChange={(e) => {
                setToUserId(e.target.value ? Number(e.target.value) : '');
                setPage(1);
              }}
              aria-label="Кто принял"
              className="input-base h-10"
            >
              <option value="">Кто принял: все</option>
              {(state?.eligible_users ?? []).map((u) => (
                <option key={u.id} value={u.id}>
                  {u.full_name}
                </option>
              ))}
            </select>
            <input
              type="date"
              value={dateFrom}
              onChange={(e) => {
                setDateFrom(e.target.value);
                setPage(1);
              }}
              title="Дата с"
              aria-label="Дата с"
              className="input-base h-10"
            />
            <input
              type="date"
              value={dateTo}
              onChange={(e) => {
                setDateTo(e.target.value);
                setPage(1);
              }}
              title="Дата по"
              aria-label="Дата по"
              className="input-base h-10"
            />
            <select
              value={statusFilter}
              onChange={(e) => {
                setStatusFilter(e.target.value as DutyHandoverStatus | '');
                setPage(1);
              }}
              aria-label="Статус"
              className="input-base h-10"
            >
              <option value="">Все статусы</option>
              <option value="submitted">Ожидает принятия</option>
              <option value="accepted">Передано, не разрешено</option>
              <option value="approved">Разрешено</option>
              <option value="cancelled">Отозвано</option>
            </select>
          </div>
        </div>

        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка журнала...</div>
        ) : items.length === 0 ? (
          <div className="p-12 text-center text-sm text-neutral-500 dark:text-neutral-400">
            Записей о передаче дежурства пока нет.
          </div>
        ) : (
          <table className="w-full border-collapse text-left">
            <thead>
              <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                <th className="px-6 py-3.5">Период дежурства</th>
                <th className="px-6 py-3.5">Кто сдал</th>
                <th className="px-6 py-3.5">Кто принял</th>
                <th className="px-6 py-3.5">Кто разрешил</th>
                <th className="px-6 py-3.5 text-right">Статус</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
              {items.map((item) => {
                const badge = getStatusBadge(item);
                return (
                  <tr
                    key={item.id}
                    onClick={() => setHandoverModal({ open: true, id: item.id })}
                    className="cursor-pointer transition-colors hover:bg-neutral-50 dark:hover:bg-neutral-800/50"
                  >
                    <td className="px-6 py-4 text-xs tabular-nums text-neutral-700 dark:text-neutral-300">
                      <div className="font-medium text-neutral-900 dark:text-white">
                        {formatDateTime(item.shift_started_at)}
                      </div>
                      <div className="text-neutral-500 dark:text-neutral-400">
                        по {formatDateTime(item.shift_ended_at)}
                      </div>
                    </td>
                    <td className="px-6 py-4 text-sm font-medium text-neutral-900 dark:text-white">
                      {item.from_user?.full_name ?? '—'}
                    </td>
                    <td className="px-6 py-4 text-sm text-neutral-800 dark:text-neutral-200">
                      {item.to_user?.full_name ?? '—'}
                    </td>
                    <td className="px-6 py-4 text-xs text-neutral-600 dark:text-neutral-300">
                      {item.approved_by ? (
                        <div>
                          <div className="font-medium text-neutral-800 dark:text-neutral-200">
                            {item.approved_by.full_name}
                          </div>
                          <div className="text-neutral-400">{formatDateTime(item.approved_at)}</div>
                        </div>
                      ) : (
                        '—'
                      )}
                    </td>
                    <td className="px-6 py-4 text-right">
                      <span
                        className={[
                          'inline-flex items-center rounded-lg px-2.5 py-1 text-xs font-semibold',
                          badge.cls,
                        ].join(' ')}
                      >
                        {badge.label}
                      </span>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}

        {totalPages > 1 && (
          <div className="flex items-center justify-between border-t border-neutral-200/80 px-6 py-3.5 dark:border-neutral-800">
            <div className="text-xs text-neutral-500 dark:text-neutral-400">
              Страница {page} из {totalPages} (всего записей: {total})
            </div>
            <div className="flex items-center gap-2">
              <button
                type="button"
                disabled={page <= 1}
                onClick={() => setPage((p) => Math.max(1, p - 1))}
                className="btn-secondary h-9 px-3 text-xs"
              >
                <ChevronLeft className="h-4 w-4" />
                <span>Назад</span>
              </button>
              <button
                type="button"
                disabled={page >= totalPages}
                onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
                className="btn-secondary h-9 px-3 text-xs"
              >
                <span>Вперёд</span>
                <ChevronRight className="h-4 w-4" />
              </button>
            </div>
          </div>
        )}
      </div>

      {isAdmin && (
        <DutyTemplateModal
          isOpen={isTemplateOpen}
          onClose={() => setIsTemplateOpen(false)}
          onSaved={loadAll}
        />
      )}
      {isPrivileged && emergencyMode !== null && (
        <DutyEmergencyModal
          isOpen={true}
          mode={emergencyMode}
          currentDutyUser={state?.current_user ?? null}
          eligibleUsers={state?.eligible_users ?? []}
          onClose={() => setEmergencyMode(null)}
          onSuccess={handleChanged}
        />
      )}
      <DutyHandoverModal
        isOpen={handoverModal.open}
        handoverId={handoverModal.id}
        shiftStartedAt={state?.shift_started_at}
        onClose={() => setHandoverModal({ open: false, id: null })}
        onChanged={handleChanged}
      />
    </div>
  );
};
