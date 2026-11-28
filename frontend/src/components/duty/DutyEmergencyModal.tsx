import React, { useEffect, useState } from 'react';
import { AlertCircle, AlertTriangle, ShieldCheck, X } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { dutyApi } from '../../api/endpoints';
import type { UserShort } from '../../types';

interface DutyEmergencyModalProps {
  isOpen: boolean;
  mode: 'initial' | 'emergency';
  currentDutyUser: UserShort | null;
  eligibleUsers: UserShort[];
  onClose: () => void;
  onSuccess: () => void;
}

export const DutyEmergencyModal: React.FC<DutyEmergencyModalProps> = ({
  isOpen,
  mode,
  currentDutyUser,
  eligibleUsers,
  onClose,
  onSuccess,
}) => {
  const candidates =
    mode === 'emergency' && currentDutyUser
      ? eligibleUsers.filter((u) => u.id !== currentDutyUser.id)
      : eligibleUsers;

  const [selectedUserId, setSelectedUserId] = useState<number>(0);
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (isOpen) {
      setSelectedUserId(candidates[0]?.id ?? 0);
      setReason('');
      setError(null);
    }
  }, [isOpen, mode, currentDutyUser?.id, eligibleUsers.length]);

  if (!isOpen) return null;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    if (!selectedUserId) {
      setError('Выберите сотрудника с допуском к дежурству.');
      return;
    }
    if (mode === 'emergency' && reason.trim().length < 3) {
      setError('Укажите причину аварийного переключения (не менее 3 символов).');
      return;
    }
    setBusy(true);
    try {
      if (mode === 'initial') {
        await dutyApi.assignInitial(selectedUserId);
      } else {
        await dutyApi.emergencySwitch(selectedUserId, reason.trim());
      }
      onSuccess();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось выполнить переключение дежурного.'));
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
        className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
      >
        <div className="mb-5 flex items-start justify-between gap-3">
          <div className="flex items-center gap-3">
            <div
              className={[
                'flex h-11 w-11 shrink-0 items-center justify-center rounded-xl',
                mode === 'emergency'
                  ? 'bg-red-50 text-red-600 dark:bg-red-950/50 dark:text-red-400'
                  : 'bg-accent/10 text-accent dark:bg-accent-dark/15 dark:text-accent-dark',
              ].join(' ')}
            >
              {mode === 'emergency' ? (
                <AlertTriangle className="h-5 w-5" />
              ) : (
                <ShieldCheck className="h-5 w-5" />
              )}
            </div>
            <div>
              <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
                {mode === 'initial' ? 'Назначить первого дежурного' : 'Аварийное переключение'}
              </h2>
              <p className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                {mode === 'initial'
                  ? 'Запуск цепочки дежурств. Выберите сотрудника с допуском.'
                  : `Текущий дежурный: ${currentDutyUser?.full_name ?? '—'}. Все открытые дежурные задачи перейдут новому сотруднику.`}
              </p>
            </div>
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

        {error && (
          <div className="mb-4 flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
            <AlertCircle className="h-4 w-4 shrink-0" />
            <span>{error}</span>
          </div>
        )}

        {candidates.length === 0 ? (
          <div className="rounded-xl border border-amber-200 bg-amber-50 px-4 py-3 text-sm text-amber-800 dark:border-amber-900/60 dark:bg-amber-950/40 dark:text-amber-300">
            Нет доступных сотрудников с включённым допуском к дежурству. Включите допуск в разделе «Настройки → Пользователи».
          </div>
        ) : (
          <div className="space-y-4">
            <div>
              <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                {mode === 'initial' ? 'Дежурный сотрудник' : 'Новый дежурный'}
              </label>
              <select
                value={selectedUserId}
                onChange={(e) => setSelectedUserId(Number(e.target.value))}
                disabled={busy}
                className="input-base"
              >
                {candidates.map((u) => (
                  <option key={u.id} value={u.id}>
                    {u.full_name} (@{u.username})
                  </option>
                ))}
              </select>
            </div>

            {mode === 'emergency' && (
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Причина аварийного переключения (обязательно)
                </label>
                <textarea
                  rows={3}
                  required
                  value={reason}
                  onChange={(e) => setReason(e.target.value)}
                  disabled={busy}
                  placeholder="Например: сотрудник недоступен / внеплановый больничный..."
                  className="w-full rounded-xl border border-neutral-200 bg-white px-3.5 py-2.5 text-sm text-neutral-900 focus:border-accent focus:outline-none dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100"
                />
              </div>
            )}
          </div>
        )}

        <div className="mt-6 flex justify-end gap-3">
          <button type="button" onClick={onClose} disabled={busy} className="btn-secondary">
            Отмена
          </button>
          {candidates.length > 0 && (
            <button
              type="submit"
              disabled={busy}
              className={mode === 'emergency' ? 'btn-danger min-w-[160px]' : 'btn-primary min-w-[160px]'}
            >
              {busy
                ? 'Выполнение...'
                : mode === 'initial'
                  ? 'Назначить'
                  : 'Переключить дежурного'}
            </button>
          )}
        </div>
      </form>
    </div>
  );
};
