import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  AlertTriangle,
  Check,
  CheckCircle2,
  ChevronDown,
  ChevronUp,
  Clock,
  MessageSquare,
  RotateCcw,
  Save,
  ShieldCheck,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { dutyApi } from '../../api/endpoints';
import { useAuth } from '../../context/AuthContext';
import type {
  DutyHandoverDetail,
  DutySnapshotChecklistAnswer,
  DutySnapshotFieldAnswer,
} from '../../types';

interface DutyHandoverModalProps {
  isOpen: boolean;
  handoverId: number | null;
  shiftStartedAt?: string | null;
  onClose: () => void;
  onChanged: () => void;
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

export const DutyHandoverModal: React.FC<DutyHandoverModalProps> = ({
  isOpen,
  handoverId,
  shiftStartedAt,
  onClose,
  onChanged,
}) => {
  const { user, isAdmin, isManager, refreshUser } = useAuth();
  const isCreateMode = handoverId === null;

  const [detail, setDetail] = useState<DutyHandoverDetail | null>(null);
  const [templateName, setTemplateName] = useState('Карточка передачи дежурства');
  const [checklist, setChecklist] = useState<DutySnapshotChecklistAnswer[]>([]);
  const [fields, setFields] = useState<DutySnapshotFieldAnswer[]>([]);
  const [receiverNotes, setReceiverNotes] = useState('');
  const [expandedNotes, setExpandedNotes] = useState<Record<string, boolean>>({});

  const [isLoading, setIsLoading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [showAcceptConfirm, setShowAcceptConfirm] = useState(false);

  useEffect(() => {
    if (!isOpen) return;
    let active = true;
    setIsLoading(true);
    setBusy(false);
    setError(null);
    setShowAcceptConfirm(false);
    setReceiverNotes('');
    setExpandedNotes({});

    (async () => {
      try {
        if (handoverId === null) {
          const tpl = await dutyApi.getTemplate();
          if (!active) return;
          setDetail(null);
          setTemplateName(tpl.name);
          setChecklist(
            tpl.checklist_schema.map((item) => ({
              key: item.key,
              title: item.title,
              is_checked: false,
              note: '',
            }))
          );
          setFields(
            tpl.fields_schema.map((f) => ({
              key: f.key,
              label: f.label,
              value: f.default_value || 'Изменений нет',
            }))
          );
        } else {
          const data = await dutyApi.getHandover(handoverId);
          if (!active) return;
          setDetail(data);
          setTemplateName(data.snapshot_payload.template_name);
          setChecklist(data.snapshot_payload.checklist);
          setFields(data.snapshot_payload.fields);
          setReceiverNotes(data.receiver_notes ?? '');
        }
      } catch (err) {
        if (active) setError(extractApiErrorMessage(err, 'Не удалось загрузить карточку передачи.'));
      } finally {
        if (active) setIsLoading(false);
      }
    })();

    return () => {
      active = false;
    };
  }, [isOpen, handoverId]);

  if (!isOpen) return null;

  const isOwnerOfSubmitted = Boolean(
    detail && user && detail.status === 'submitted' && detail.from_user?.id === user.id
  );
  const canEditForm = isCreateMode || isOwnerOfSubmitted;
  const canAccept = Boolean(
    detail &&
      user &&
      detail.status === 'submitted' &&
      user.is_duty_eligible &&
      detail.from_user?.id !== user.id &&
      !user.is_current_duty
  );
  const canApprove = Boolean(detail && detail.status === 'accepted' && (isAdmin || isManager));

  const validateFields = (): boolean => {
    for (const f of fields) {
      if (!f.value.trim()) {
        setError(`Поле «${f.label}» обязательно для заполнения.`);
        return false;
      }
    }
    return true;
  };

  const handleSubmitOrSave = async () => {
    setError(null);
    if (!validateFields()) return;
    setBusy(true);
    try {
      const payload = {
        checklist: checklist.map((i) => ({
          key: i.key,
          is_checked: i.is_checked,
          note: i.note.trim(),
        })),
        fields: fields.map((f) => ({
          key: f.key,
          value: f.value.trim(),
        })),
      };
      if (isCreateMode) {
        await dutyApi.submitHandover(payload);
      } else if (detail) {
        await dutyApi.updateHandover(detail.id, payload);
      }
      onChanged();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить карточку передачи.'));
    } finally {
      setBusy(false);
    }
  };

  const handleCancel = async () => {
    if (!detail) return;
    if (!window.confirm('Отозвать карточку сдачи дежурства? Вы останетесь текущим дежурным.')) return;
    setBusy(true);
    setError(null);
    try {
      await dutyApi.cancelHandover(detail.id);
      onChanged();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось отозвать карточку.'));
    } finally {
      setBusy(false);
    }
  };

  const handleConfirmAccept = async () => {
    if (!detail) return;
    setBusy(true);
    setError(null);
    try {
      await dutyApi.acceptHandover(detail.id, receiverNotes.trim());
      await refreshUser();
      onChanged();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось принять дежурство.'));
      setShowAcceptConfirm(false);
    } finally {
      setBusy(false);
    }
  };

  const handleApprove = async () => {
    if (!detail) return;
    setBusy(true);
    setError(null);
    try {
      await dutyApi.approveHandover(detail.id);
      onChanged();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось разрешить передачу дежурства.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => !busy && onClose()}
    >
      <div
        onClick={(e) => e.stopPropagation()}
        className="relative flex max-h-[90vh] w-full max-w-3xl flex-col overflow-hidden rounded-2xl border border-neutral-200 bg-white shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
      >
        <div className="flex items-start justify-between gap-4 border-b border-neutral-200/80 px-7 py-5 dark:border-neutral-800">
          <div>
            <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
              {isCreateMode ? 'Сдача дежурства' : `${templateName} #${detail?.id ?? ''}`}
            </h2>
            <div className="mt-1 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-neutral-500 dark:text-neutral-400">
              <span>
                Сменяемый:{' '}
                <strong className="text-neutral-800 dark:text-neutral-200">
                  {isCreateMode ? user?.full_name : detail?.from_user?.full_name ?? '—'}
                </strong>
              </span>
              <span>•</span>
              <span className="inline-flex items-center gap-1">
                <Clock className="h-3.5 w-3.5" />
                Начало смены: {formatDateTime(isCreateMode ? shiftStartedAt : detail?.shift_started_at)}
              </span>
              {detail?.shift_ended_at && (
                <>
                  <span>•</span>
                  <span>Окончание: {formatDateTime(detail.shift_ended_at)}</span>
                </>
              )}
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            disabled={busy}
            className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 dark:hover:bg-neutral-800"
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

          {isLoading ? (
            <div className="py-12 text-center text-sm text-neutral-500">Загрузка...</div>
          ) : (
            <>
              {detail && (
                <div className="grid grid-cols-1 gap-3 rounded-xl border border-neutral-200/80 bg-neutral-50/70 p-4 text-xs sm:grid-cols-3 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
                  <div>
                    <div className="text-neutral-400">Кто принял</div>
                    <div className="mt-0.5 font-semibold text-neutral-900 dark:text-white">
                      {detail.to_user?.full_name ?? 'Ожидает принятия'}
                    </div>
                  </div>
                  <div>
                    <div className="text-neutral-400">Кто разрешил</div>
                    <div className="mt-0.5 font-semibold text-neutral-900 dark:text-white">
                      {detail.approved_by
                        ? `${detail.approved_by.full_name} (${formatDateTime(detail.approved_at)})`
                        : 'Не разрешено'}
                    </div>
                  </div>
                  <div>
                    <div className="text-neutral-400">Тип / Статус</div>
                    <div className="mt-0.5 font-semibold text-neutral-900 dark:text-white">
                      {detail.handover_type === 'emergency'
                        ? 'Аварийное переключение'
                        : detail.handover_type === 'initial_assign'
                          ? 'Первичное назначение'
                          : detail.status === 'submitted'
                            ? 'Ожидает принятия'
                            : detail.status === 'accepted'
                              ? 'Передано, не разрешено'
                              : detail.status === 'approved'
                                ? 'Разрешено'
                                : 'Отозвано'}
                    </div>
                  </div>
                </div>
              )}

              {detail?.emergency_reason && (
                <div className="rounded-xl border border-amber-200 bg-amber-50/80 p-4 text-sm text-amber-900 dark:border-amber-900/60 dark:bg-amber-950/35 dark:text-amber-200">
                  <div className="mb-1 text-xs font-semibold uppercase tracking-wide">
                    Причина / комментарий события
                  </div>
                  <div className="whitespace-pre-wrap">{detail.emergency_reason}</div>
                </div>
              )}

              {checklist.length > 0 && (
                <div className="space-y-2.5">
                  <h3 className="text-sm font-semibold text-neutral-900 dark:text-white">
                    Чек-лист стандартных задач
                  </h3>
                  {checklist.map((item, idx) => {
                    const isUnchecked = !item.is_checked;
                    const hasNote = item.note.trim().length > 0;
                    const isNoteOpen = isUnchecked || Boolean(expandedNotes[item.key]);
                    return (
                      <div
                        key={item.key}
                        className={[
                          'rounded-xl border p-3.5 transition-colors',
                          isUnchecked
                            ? 'border-red-300/90 bg-red-50/75 dark:border-red-900/70 dark:bg-red-950/30'
                            : 'border-neutral-200/80 bg-neutral-50/50 dark:border-neutral-800 dark:bg-surface-darkSubtle/40',
                        ].join(' ')}
                      >
                        <div className="flex items-start justify-between gap-3">
                          <label className="flex flex-1 cursor-pointer items-center gap-3">
                            <input
                              type="checkbox"
                              checked={item.is_checked}
                              disabled={!canEditForm || busy}
                              onChange={(e) => {
                                const checked = e.target.checked;
                                setChecklist((prev) =>
                                  prev.map((it, i) =>
                                    i === idx ? { ...it, is_checked: checked } : it
                                  )
                                );
                                if (checked) {
                                  setExpandedNotes((prev) => ({ ...prev, [item.key]: false }));
                                }
                              }}
                              className={[
                                'h-4 w-4 rounded focus:ring-2',
                                isUnchecked
                                  ? 'border-red-400 text-red-600 focus:ring-red-400/40'
                                  : 'border-neutral-300 text-accent focus:ring-accent',
                              ].join(' ')}
                            />
                            <span
                              className={[
                                'text-sm font-medium',
                                isUnchecked
                                  ? 'text-red-700 dark:text-red-300'
                                  : 'text-emerald-700 dark:text-emerald-400',
                              ].join(' ')}
                            >
                              {item.title}
                            </span>
                          </label>
                          <div className="flex shrink-0 items-center gap-2">
                            {isUnchecked ? (
                              <span className="rounded-md bg-red-100 px-2 py-0.5 text-[11px] font-semibold text-red-700 dark:bg-red-950/80 dark:text-red-300">
                                Не выполнено
                              </span>
                            ) : (
                              (canEditForm || hasNote) && (
                                <button
                                  type="button"
                                  onClick={() =>
                                    setExpandedNotes((prev) => ({
                                      ...prev,
                                      [item.key]: !prev[item.key],
                                    }))
                                  }
                                  className={[
                                    'inline-flex items-center gap-1 rounded-lg border px-2.5 py-1 text-[11px] font-medium transition-colors',
                                    hasNote
                                      ? 'border-accent/40 bg-accent/5 text-accent hover:bg-accent/10 dark:border-accent-dark/40 dark:bg-accent-dark/10 dark:text-accent-dark'
                                      : 'border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-100 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-300 dark:hover:bg-neutral-800',
                                  ].join(' ')}
                                >
                                  <MessageSquare className="h-3 w-3" />
                                  <span>
                                    {isNoteOpen
                                      ? 'Скрыть примечание'
                                      : hasNote
                                        ? 'Примечание'
                                        : 'Добавить примечание'}
                                  </span>
                                  {isNoteOpen ? (
                                    <ChevronUp className="h-3 w-3" />
                                  ) : (
                                    <ChevronDown className="h-3 w-3" />
                                  )}
                                </button>
                              )
                            )}
                          </div>
                        </div>
                        {isNoteOpen && (
                          <div className="mt-2.5">
                            {canEditForm ? (
                              <textarea
                                rows={2}
                                value={item.note}
                                disabled={busy}
                                onChange={(e) =>
                                  setChecklist((prev) =>
                                    prev.map((it, i) =>
                                      i === idx ? { ...it, note: e.target.value } : it
                                    )
                                  )
                                }
                                placeholder={
                                  isUnchecked
                                    ? 'Укажите причину невыполнения или примечание...'
                                    : 'Примечание о произошедшем событии (опционально)...'
                                }
                                className={[
                                  'w-full rounded-xl border bg-white px-3 py-2 text-xs text-neutral-900 placeholder:text-neutral-400 focus:outline-none dark:bg-surface-darkSubtle dark:text-neutral-100',
                                  isUnchecked
                                    ? 'border-red-300 focus:border-red-500 dark:border-red-900/70'
                                    : 'border-neutral-200 focus:border-accent dark:border-neutral-700',
                                ].join(' ')}
                              />
                            ) : (
                              <div
                                className={[
                                  'whitespace-pre-wrap rounded-xl border px-3 py-2 text-xs',
                                  isUnchecked
                                    ? 'border-red-200/90 bg-white/80 text-red-900 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-200'
                                    : 'border-neutral-200/80 bg-white text-neutral-700 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200',
                                ].join(' ')}
                              >
                                {hasNote ? item.note : 'Примечание не указано'}
                              </div>
                            )}
                          </div>
                        )}
                      </div>
                    );
                  })}
                </div>
              )}

              {fields.length > 0 && (
                <div className="space-y-3">
                  <h3 className="text-sm font-semibold text-neutral-900 dark:text-white">
                    Сведения за дежурство
                  </h3>
                  {fields.map((f, idx) => (
                    <div key={f.key}>
                      <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                        {f.label} <span className="text-red-500">*</span>
                      </label>
                      <textarea
                        rows={2}
                        value={f.value}
                        disabled={!canEditForm || busy}
                        onChange={(e) =>
                          setFields((prev) =>
                            prev.map((it, i) => (i === idx ? { ...it, value: e.target.value } : it))
                          )
                        }
                        className="w-full rounded-xl border border-neutral-200 bg-white px-3.5 py-2.5 text-sm text-neutral-900 focus:border-accent focus:outline-none disabled:bg-neutral-100 disabled:text-neutral-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100 dark:disabled:bg-neutral-800/60"
                      />
                    </div>
                  ))}
                </div>
              )}

              {(canAccept || detail?.receiver_notes) && (
                <div>
                  <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                    Замечания по дежурству (от принимающего)
                  </label>
                  <textarea
                    rows={3}
                    value={receiverNotes}
                    disabled={!canAccept || busy}
                    onChange={(e) => setReceiverNotes(e.target.value)}
                    placeholder="Укажите замечания при приёме смены (при наличии)..."
                    className="w-full rounded-xl border border-neutral-200 bg-white px-3.5 py-2.5 text-sm text-neutral-900 focus:border-accent focus:outline-none disabled:bg-neutral-100 disabled:text-neutral-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100 dark:disabled:bg-neutral-800/60"
                  />
                </div>
              )}
            </>
          )}
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3 border-t border-neutral-200/80 px-7 py-4 dark:border-neutral-800">
          <div>
            {isOwnerOfSubmitted && (
              <button
                type="button"
                disabled={busy}
                onClick={handleCancel}
                className="btn-secondary border-red-200 text-red-600 hover:bg-red-50 dark:border-red-900/60 dark:text-red-400 dark:hover:bg-red-950/40"
              >
                <RotateCcw className="h-4 w-4" />
                <span>Отозвать сдачу</span>
              </button>
            )}
          </div>
          <div className="flex items-center gap-2.5">
            <button type="button" onClick={onClose} disabled={busy} className="btn-secondary">
              Закрыть
            </button>
            {canEditForm && (
              <button
                type="button"
                disabled={busy || isLoading}
                onClick={handleSubmitOrSave}
                className="btn-primary min-w-[175px]"
              >
                <Save className="h-4 w-4" />
                <span>
                  {busy
                    ? 'Сохранение...'
                    : isCreateMode
                      ? 'Сдать дежурство'
                      : 'Сохранить изменения'}
                </span>
              </button>
            )}
            {canAccept && (
              <button
                type="button"
                disabled={busy || isLoading}
                onClick={() => setShowAcceptConfirm(true)}
                className="btn-primary min-w-[185px]"
              >
                <CheckCircle2 className="h-4 w-4" />
                <span>Принять дежурство</span>
              </button>
            )}
            {canApprove && (
              <button
                type="button"
                disabled={busy || isLoading}
                onClick={handleApprove}
                className="btn-primary min-w-[185px]"
              >
                <ShieldCheck className="h-4 w-4" />
                <span>{busy ? 'Подтверждение...' : 'Разрешить передачу'}</span>
              </button>
            )}
          </div>
        </div>

        {showAcceptConfirm && (
          <div className="absolute inset-0 z-10 flex items-center justify-center bg-black/50 p-6 backdrop-blur-sm">
            <div className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-6 shadow-macos-lg dark:border-neutral-700 dark:bg-surface-dark">
              <div className="mb-3 flex items-center gap-3">
                <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-amber-50 text-amber-600 dark:bg-amber-950/60 dark:text-amber-400">
                  <AlertTriangle className="h-5 w-5" />
                </div>
                <h3 className="text-base font-semibold text-neutral-900 dark:text-white">
                  Подтвердите принятие дежурства
                </h3>
              </div>
              <p className="text-sm text-neutral-600 dark:text-neutral-300">
                Вы принимаете дежурство от{' '}
                <strong>{detail?.from_user?.full_name ?? 'текущего дежурного'}</strong>. Все
                незакрытые рабочие дежурные задачи будут автоматически переведены на вас.
              </p>
              <div className="mt-5 flex justify-end gap-2.5">
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => setShowAcceptConfirm(false)}
                  className="btn-secondary"
                >
                  Отмена
                </button>
                <button
                  type="button"
                  disabled={busy}
                  onClick={handleConfirmAccept}
                  className="btn-primary"
                >
                  <Check className="h-4 w-4" />
                  <span>{busy ? 'Принятие...' : 'Да, принять дежурство'}</span>
                </button>
              </div>
            </div>
          </div>
        )}
      </div>
    </div>
  );
};
