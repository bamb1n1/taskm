import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  AlertTriangle,
  Check,
  ChevronLeft,
  ChevronRight,
  Pencil,
  Phone,
  Plus,
  Save,
  Search,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { contactsApi } from '../api/endpoints';
import type { Contact } from '../types';

const PAGE_SIZE = 20;

export const ContactsPage: React.FC = () => {
  const [contacts, setContacts] = useState<Contact[]>([]);
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [copiedKey, setCopiedKey] = useState<string | null>(null);

  // Модалка создания / редактирования
  const [formOpen, setFormOpen] = useState(false);
  const [editTarget, setEditTarget] = useState<Contact | null>(null);
  const [fullName, setFullName] = useState('');
  const [phones, setPhones] = useState<string[]>(['']);
  const [organization, setOrganization] = useState('');
  const [department, setDepartment] = useState('');

  // Модалка подтверждения удаления
  const [deleteTarget, setDeleteTarget] = useState<Contact | null>(null);

  const loadContacts = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const data = await contactsApi.list(search.trim() || undefined);
      setContacts(data);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить контакты.'));
    } finally {
      setIsLoading(false);
    }
  }, [search]);

  useEffect(() => {
    setPage(1);
    const t = window.setTimeout(loadContacts, 200);
    return () => window.clearTimeout(t);
  }, [loadContacts]);

  const totalPages = Math.max(1, Math.ceil(contacts.length / PAGE_SIZE));
  const safePage = Math.min(page, totalPages);
  const visibleContacts = contacts.slice((safePage - 1) * PAGE_SIZE, safePage * PAGE_SIZE);

  const openCreate = () => {
    setEditTarget(null);
    setFullName('');
    setPhones(['']);
    setOrganization('');
    setDepartment('');
    setError(null);
    setFormOpen(true);
  };

  const openEdit = (c: Contact) => {
    setEditTarget(c);
    setFullName(c.full_name);
    setPhones(c.phones.length > 0 ? [...c.phones] : ['']);
    setOrganization(c.organization ?? '');
    setDepartment(c.department ?? '');
    setError(null);
    setFormOpen(true);
  };

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    const cleanPhones = phones.map((p) => p.trim()).filter(Boolean);
    if (!fullName.trim()) {
      setError('Укажите фамилию и инициалы.');
      return;
    }
    if (cleanPhones.length === 0) {
      setError('Укажите хотя бы один контактный номер.');
      return;
    }
    setBusy(true);
    try {
      const payload = {
        full_name: fullName.trim(),
        phones: cleanPhones,
        organization: organization.trim() || null,
        department: department.trim() || null,
      };
      if (editTarget) {
        await contactsApi.update(editTarget.id, payload);
      } else {
        await contactsApi.create(payload);
      }
      setFormOpen(false);
      await loadContacts();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить контакт.'));
    } finally {
      setBusy(false);
    }
  };

  const handleConfirmDelete = async () => {
    if (!deleteTarget) return;
    setBusy(true);
    setError(null);
    try {
      await contactsApi.delete(deleteTarget.id);
      setDeleteTarget(null);
      await loadContacts();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить контакт.'));
    } finally {
      setBusy(false);
    }
  };

  const copyPhone = (key: string, value: string) => {
    navigator.clipboard?.writeText(value).catch(() => {});
    setCopiedKey(key);
    window.setTimeout(() => setCopiedKey(null), 1300);
  };

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            Контакты
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Общий телефонный справочник — нажмите на номер, чтобы скопировать
          </p>
        </div>
        <button type="button" onClick={openCreate} className="btn-primary px-5">
          <Plus className="h-5 w-5" />
          <span>Добавить контакт</span>
        </button>
      </div>

      <div className="card-surface flex items-center justify-between gap-4 p-3.5">
        <div className="relative max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск по ФИО, номеру, организации или подразделению..."
            className="input-base pl-10 pr-9"
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch('')}
              className="absolute right-2.5 top-1/2 -translate-y-1/2 text-neutral-400 hover:text-neutral-700"
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
        <div className="text-xs font-medium text-neutral-500 dark:text-neutral-400">
          Контактов: {contacts.length}
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-2xl border border-red-200 bg-red-50 px-5 py-3.5 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-5 w-5 shrink-0" />
          <span>{error}</span>
        </div>
      )}

      <div className="card-surface overflow-hidden">
        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка контактов...</div>
        ) : contacts.length === 0 ? (
          <div className="flex flex-col items-center justify-center py-16 text-center">
            <Phone className="mb-3 h-10 w-10 text-neutral-300 dark:text-neutral-600" />
            <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
              Контакты не найдены
            </p>
          </div>
        ) : (
          <>
            <div className="overflow-x-auto">
              <table className="w-full border-collapse text-left">
                <thead>
                  <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                    <th className="px-6 py-3.5">Фамилия и инициалы</th>
                    <th className="px-6 py-3.5">Контактные номера</th>
                    <th className="px-6 py-3.5">Организация / Подразделение</th>
                    <th className="px-6 py-3.5 text-right">Действия</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
                  {visibleContacts.map((c) => (
                    <tr key={c.id} className="transition-colors hover:bg-neutral-50/70 dark:hover:bg-neutral-800/40">
                      <td className="px-6 py-4 text-sm font-semibold text-neutral-900 dark:text-white">
                        {c.full_name}
                      </td>
                      <td className="px-6 py-4">
                        <div className="flex flex-wrap gap-1.5">
                          {c.phones.map((phone, idx) => {
                            const key = `${c.id}-${idx}`;
                            const copied = copiedKey === key;
                            return (
                              <button
                                key={key}
                                type="button"
                                onClick={() => copyPhone(key, phone)}
                                title="Нажмите, чтобы скопировать"
                                className="inline-flex items-center gap-1.5 rounded-lg border border-neutral-200/90 bg-white px-2.5 py-1 text-xs font-medium tabular-nums text-neutral-800 transition-colors hover:border-accent/50 hover:text-accent dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-200"
                              >
                                {copied ? (
                                  <Check className="h-3 w-3 text-emerald-500" />
                                ) : (
                                  <Phone className="h-3 w-3 text-neutral-400" />
                                )}
                                <span>{phone}</span>
                              </button>
                            );
                          })}
                        </div>
                      </td>
                      <td className="px-6 py-4">
                        {c.organization || c.department ? (
                          <div>
                            {c.organization && (
                              <div className="text-sm font-medium text-neutral-800 dark:text-neutral-200">
                                {c.organization}
                              </div>
                            )}
                            {c.department && (
                              <div className="text-xs text-neutral-500 dark:text-neutral-400">
                                {c.department}
                              </div>
                            )}
                          </div>
                        ) : (
                          <span className="text-xs text-neutral-400">—</span>
                        )}
                      </td>
                      <td className="px-6 py-4">
                        <div className="flex items-center justify-end gap-1.5">
                          <button
                            type="button"
                            onClick={() => openEdit(c)}
                            title="Редактировать"
                            className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300"
                          >
                            <Pencil className="h-4 w-4" />
                          </button>
                          <button
                            type="button"
                            onClick={() => setDeleteTarget(c)}
                            title="Удалить"
                            className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-400 dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                          >
                            <Trash2 className="h-4 w-4" />
                          </button>
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            {totalPages > 1 && (
              <div className="flex items-center justify-between border-t border-neutral-200/80 px-6 py-3.5 dark:border-neutral-800">
                <div className="text-xs text-neutral-500 dark:text-neutral-400">
                  Страница {safePage} из {totalPages} (показано {visibleContacts.length} из {contacts.length})
                </div>
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    disabled={safePage <= 1}
                    onClick={() => setPage((p) => Math.max(1, p - 1))}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <ChevronLeft className="h-4 w-4" />
                    <span>Назад</span>
                  </button>
                  <button
                    type="button"
                    disabled={safePage >= totalPages}
                    onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <span>Вперёд</span>
                    <ChevronRight className="h-4 w-4" />
                  </button>
                </div>
              </div>
            )}
          </>
        )}
      </div>

      {/* Модалка создания / редактирования контакта */}
      {formOpen && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setFormOpen(false)}
        >
          <form
            onSubmit={handleSave}
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-5 flex items-center justify-between">
              <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
                {editTarget ? 'Редактировать контакт' : 'Новый контакт'}
              </h2>
              <button type="button" onClick={() => setFormOpen(false)} disabled={busy} className="text-neutral-400 hover:text-neutral-700">
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-4">
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Фамилия и инициалы *
                </label>
                <input
                  type="text"
                  required
                  value={fullName}
                  onChange={(e) => setFullName(e.target.value)}
                  disabled={busy}
                  placeholder="Иванов И.И."
                  className="input-base"
                />
              </div>

              <div className="space-y-2">
                <div className="flex items-center justify-between">
                  <label className="text-sm font-medium text-neutral-700 dark:text-neutral-300">
                    Контактные номера *
                  </label>
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => setPhones((prev) => [...prev, ''])}
                    className="inline-flex items-center gap-1 text-xs font-medium text-accent hover:underline dark:text-accent-dark"
                  >
                    <Plus className="h-3.5 w-3.5" />
                    Добавить номер
                  </button>
                </div>
                {phones.map((ph, idx) => (
                  <div key={idx} className="flex items-center gap-2">
                    <input
                      type="text"
                      required={idx === 0}
                      value={ph}
                      onChange={(e) =>
                        setPhones((prev) => prev.map((v, i) => (i === idx ? e.target.value : v)))
                      }
                      disabled={busy}
                      placeholder="+7 (999) 123-45-67 или доб. 101"
                      className="input-base h-10 flex-1"
                    />
                    {phones.length > 1 && (
                      <button
                        type="button"
                        disabled={busy}
                        onClick={() => setPhones((prev) => prev.filter((_, i) => i !== idx))}
                        className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-neutral-200 text-neutral-400 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700"
                      >
                        <Trash2 className="h-4 w-4" />
                      </button>
                    )}
                  </div>
                ))}
              </div>

              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Наименование организации
                </label>
                <input
                  type="text"
                  value={organization}
                  onChange={(e) => setOrganization(e.target.value)}
                  disabled={busy}
                  placeholder="Опционально"
                  className="input-base"
                />
              </div>

              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Наименование подразделения
                </label>
                <input
                  type="text"
                  value={department}
                  onChange={(e) => setDepartment(e.target.value)}
                  disabled={busy}
                  placeholder="Опционально"
                  className="input-base"
                />
              </div>
            </div>

            <div className="mt-6 flex justify-end gap-3">
              <button type="button" onClick={() => setFormOpen(false)} disabled={busy} className="btn-secondary">
                Отмена
              </button>
              <button type="submit" disabled={busy} className="btn-primary min-w-[140px]">
                <Save className="h-4 w-4" />
                <span>{busy ? 'Сохранение...' : 'Сохранить'}</span>
              </button>
            </div>
          </form>
        </div>
      )}

      {/* Окно подтверждения удаления контакта */}
      {deleteTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setDeleteTarget(null)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-6 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-3 flex items-center gap-3">
              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-red-50 text-red-600 dark:bg-red-950/60 dark:text-red-400">
                <AlertTriangle className="h-5 w-5" />
              </div>
              <h3 className="text-base font-semibold text-neutral-900 dark:text-white">
                Удалить контакт?
              </h3>
            </div>
            <p className="text-sm text-neutral-600 dark:text-neutral-300">
              Контакт <strong>{deleteTarget.full_name}</strong> будет удалён безвозвратно.
            </p>
            <div className="mt-5 flex justify-end gap-2.5">
              <button type="button" disabled={busy} onClick={() => setDeleteTarget(null)} className="btn-secondary">
                Отмена
              </button>
              <button type="button" disabled={busy} onClick={handleConfirmDelete} className="btn-danger">
                {busy ? 'Удаление...' : 'Удалить'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
