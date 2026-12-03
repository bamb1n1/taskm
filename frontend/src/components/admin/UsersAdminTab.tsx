import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  KeyRound,
  Plus,
  Search,
  Shield,
  Trash2,
  UserCheck,
  UserX,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { usersApi } from '../../api/endpoints';
import { useAuth } from '../../context/AuthContext';
import { useBranding } from '../../context/BrandingContext';
import type { RoleCode, User } from '../../types';
import { getInitials } from '../../utils/taskHelpers';

const ROLE_OPTIONS: Array<{ value: RoleCode; label: string }> = [
  { value: 'admin', label: 'Администратор' },
  { value: 'manager', label: 'Руководитель' },
  { value: 'user', label: 'Пользователь' },
];

export const UsersAdminTab: React.FC = () => {
  const { user: currentUser, refreshUser } = useAuth();
  const { dutyModuleEnabled } = useBranding();
  const [users, setUsers] = useState<User[]>([]);
  const [search, setSearch] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  // Модалка создания пользователя
  const [isCreateOpen, setIsCreateOpen] = useState(false);
  const [newUsername, setNewUsername] = useState('');
  const [newFullName, setNewFullName] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [newRole, setNewRole] = useState<RoleCode>('user');
  const [newDutyEligible, setNewDutyEligible] = useState(false);
  const [newMustChange, setNewMustChange] = useState(true);

  // Модалка сброса пароля
  const [resetTarget, setResetTarget] = useState<User | null>(null);
  const [resetPassword, setResetPassword] = useState('');
  const [resetMustChange, setResetMustChange] = useState(true);

  const loadUsers = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const list = await usersApi.list({
        include_inactive: true,
        q: search.trim() || undefined,
      });
      setUsers(list);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить список пользователей.'));
    } finally {
      setIsLoading(false);
    }
  }, [search]);

  useEffect(() => {
    const timer = window.setTimeout(loadUsers, 200);
    return () => window.clearTimeout(timer);
  }, [loadUsers]);

  const handleCreateUser = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setNotice(null);
    if (newPassword.length < 8) {
      setError('Пароль должен содержать минимум 8 символов.');
      return;
    }
    setBusy(true);
    try {
      await usersApi.create({
        username: newUsername.trim(),
        full_name: newFullName.trim(),
        password: newPassword,
        role_code: newRole,
        is_duty_eligible: newDutyEligible,
        must_change_password: newMustChange,
      });
      setIsCreateOpen(false);
      setNewUsername('');
      setNewFullName('');
      setNewPassword('');
      setNewRole('user');
      setNewDutyEligible(false);
      setNewMustChange(true);
      setNotice('Пользователь успешно создан.');
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось создать пользователя.'));
    } finally {
      setBusy(false);
    }
  };

  const handleRoleChange = async (target: User, roleCode: RoleCode) => {
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      await usersApi.update(target.id, { role_code: roleCode });
      setNotice(`Роль пользователя ${target.full_name} обновлена.`);
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось изменить роль пользователя.'));
    } finally {
      setBusy(false);
    }
  };

  const handleToggleDutyEligible = async (target: User) => {
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      await usersApi.update(target.id, { is_duty_eligible: !target.is_duty_eligible });
      setNotice(
        target.is_duty_eligible
          ? `Допуск к дежурству снят для ${target.full_name}.`
          : `Допуск к дежурству выдан для ${target.full_name}.`
      );
      if (target.id === currentUser?.id) {
        await refreshUser();
      }
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось изменить допуск к дежурству.'));
    } finally {
      setBusy(false);
    }
  };

  const handleToggleActive = async (target: User) => {
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      await usersApi.update(target.id, { is_active: !target.is_active });
      setNotice(
        target.is_active
          ? `Учётная запись ${target.full_name} отключена.`
          : `Учётная запись ${target.full_name} активирована.`
      );
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось изменить статус активности.'));
    } finally {
      setBusy(false);
    }
  };

  const handleResetPassword = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!resetTarget) return;
    setError(null);
    setNotice(null);
    if (resetPassword.length < 8) {
      setError('Новый пароль должен содержать минимум 8 символов.');
      return;
    }
    setBusy(true);
    try {
      await usersApi.resetPassword(resetTarget.id, {
        new_password: resetPassword,
        must_change_password: resetMustChange,
      });
      setNotice(`Пароль для ${resetTarget.full_name} успешно сброшен.`);
      setResetTarget(null);
      setResetPassword('');
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сбросить пароль.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDeleteUser = async (target: User) => {
    if (
      !window.confirm(
        `Удалить пользователя «${target.full_name}» (@${target.username})? Если за ним закреплены задачи, аккаунт будет безопасно деактивирован.`
      )
    ) {
      return;
    }
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      const res = await usersApi.delete(target.id);
      setNotice(res.message);
      await loadUsers();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить пользователя.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-4">
      {/* Панель поиска + кнопка создания */}
      <div className="flex items-center justify-between gap-4">
        <div className="relative max-w-md flex-1">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
          <input
            type="text"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Поиск по ФИО или логину..."
            className="input-base pl-10"
          />
        </div>
        <button
          type="button"
          onClick={() => {
            setError(null);
            setIsCreateOpen(true);
          }}
          className="btn-primary px-5"
        >
          <Plus className="h-5 w-5" />
          <span>Создать пользователя</span>
        </button>
      </div>

      {error && (
        <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="h-4 w-4 shrink-0" />
          <span>{error}</span>
        </div>
      )}
      {notice && (
        <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
          <CheckCircle2 className="h-4 w-4 shrink-0" />
          <span>{notice}</span>
        </div>
      )}

      {/* Таблица пользователей */}
      <div className="card-surface overflow-hidden">
        {isLoading ? (
          <div className="p-10 text-center text-sm text-neutral-500">Загрузка...</div>
        ) : (
          <table className="w-full border-collapse text-left">
            <thead>
              <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
                <th className="px-6 py-3.5">Сотрудник</th>
                <th className="px-6 py-3.5">Роль</th>
                {dutyModuleEnabled && <th className="px-6 py-3.5">Дежурства</th>}
                <th className="px-6 py-3.5">Статус</th>
                <th className="px-6 py-3.5 text-right">Действия</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
              {users.map((u) => {
                const isSelf = u.id === currentUser?.id;
                return (
                  <tr
                    key={u.id}
                    className="transition-colors hover:bg-neutral-50/70 dark:hover:bg-neutral-800/40"
                  >
                    <td className="px-6 py-4">
                      <div className="flex items-center gap-3">
                        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                          {getInitials(u.full_name)}
                        </div>
                        <div>
                          <div className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
                            <span>{u.full_name}</span>
                            {isSelf && (
                              <span className="rounded-md bg-accent/10 px-2 py-0.5 text-[11px] font-medium text-accent dark:bg-accent-dark/20 dark:text-accent-dark">
                                Вы
                              </span>
                            )}
                          </div>
                          <div className="text-xs text-neutral-500 dark:text-neutral-400">
                            @{u.username}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td className="px-6 py-4">
                      <select
                        value={u.role.code}
                        disabled={busy || isSelf}
                        onChange={(e) => handleRoleChange(u, e.target.value as RoleCode)}
                        className="input-base h-10 w-[180px]"
                      >
                        {ROLE_OPTIONS.map((opt) => (
                          <option key={opt.value} value={opt.value}>
                            {opt.label}
                          </option>
                        ))}
                      </select>
                    </td>
                    {dutyModuleEnabled && (
                      <td className="px-6 py-4">
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => handleToggleDutyEligible(u)}
                          className={[
                            'inline-flex items-center gap-1.5 rounded-lg border px-2.5 py-1 text-xs font-semibold transition-colors',
                            u.is_duty_eligible
                              ? 'border-indigo-200 bg-indigo-50 text-indigo-700 hover:bg-indigo-100 dark:border-indigo-800/70 dark:bg-indigo-950/50 dark:text-indigo-300'
                              : 'border-neutral-200 bg-white text-neutral-500 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-400',
                          ].join(' ')}
                        >
                          <Shield className="h-3.5 w-3.5" />
                          <span>{u.is_duty_eligible ? 'Допущен' : 'Нет допуска'}</span>
                        </button>
                      </td>
                    )}
                    <td className="px-6 py-4">
                      <span
                        className={[
                          'inline-flex items-center rounded-lg px-2.5 py-1 text-xs font-semibold',
                          u.is_active
                            ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/50 dark:text-emerald-300'
                            : 'bg-neutral-200/80 text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400',
                        ].join(' ')}
                      >
                        {u.is_active ? 'Активен' : 'Отключён'}
                      </span>
                    </td>
                    <td className="px-6 py-4">
                      <div className="flex items-center justify-end gap-2">
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => {
                            setResetTarget(u);
                            setResetPassword('');
                            setResetMustChange(true);
                          }}
                          className="btn-secondary h-10 px-3.5 text-xs"
                        >
                          <KeyRound className="h-3.5 w-3.5" />
                          <span>Сбросить пароль</span>
                        </button>
                        {!isSelf && (
                          <>
                            <button
                              type="button"
                              disabled={busy}
                              onClick={() => handleToggleActive(u)}
                              title={u.is_active ? 'Отключить аккаунт' : 'Активировать аккаунт'}
                              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300 dark:hover:bg-neutral-800"
                            >
                              {u.is_active ? (
                                <UserX className="h-4 w-4" />
                              ) : (
                                <UserCheck className="h-4 w-4" />
                              )}
                            </button>
                            <button
                              type="button"
                              disabled={busy}
                              onClick={() => handleDeleteUser(u)}
                              title="Удалить пользователя"
                              className="flex h-10 w-10 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                            >
                              <Trash2 className="h-4 w-4" />
                            </button>
                          </>
                        )}
                      </div>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </div>

      {/* Модалка создания пользователя */}
      {isCreateOpen && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setIsCreateOpen(false)}
        >
          <form
            onSubmit={handleCreateUser}
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-5 flex items-center justify-between">
              <h3 className="text-lg font-semibold text-neutral-900 dark:text-white">
                Новый пользователь
              </h3>
              <button
                type="button"
                onClick={() => setIsCreateOpen(false)}
                className="flex h-9 w-9 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 dark:hover:bg-neutral-800"
              >
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-4">
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Логин (латиница, цифры, _ . -)
                </label>
                <input
                  type="text"
                  required
                  value={newUsername}
                  onChange={(e) => setNewUsername(e.target.value)}
                  placeholder="ivanov"
                  className="input-base"
                />
              </div>
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  ФИО сотрудника
                </label>
                <input
                  type="text"
                  required
                  value={newFullName}
                  onChange={(e) => setNewFullName(e.target.value)}
                  placeholder="Иванов Иван Иванович"
                  className="input-base"
                />
              </div>
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Роль
                </label>
                <select
                  value={newRole}
                  onChange={(e) => setNewRole(e.target.value as RoleCode)}
                  className="input-base"
                >
                  {ROLE_OPTIONS.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Временный пароль (минимум 8 символов)
                </label>
                <input
                  type="password"
                  required
                  minLength={8}
                  value={newPassword}
                  onChange={(e) => setNewPassword(e.target.value)}
                  placeholder="••••••••"
                  className="input-base"
                />
              </div>
              {dutyModuleEnabled && (
                <label className="flex cursor-pointer items-center gap-2.5 text-sm text-neutral-700 dark:text-neutral-300">
                  <input
                    type="checkbox"
                    checked={newDutyEligible}
                    onChange={(e) => setNewDutyEligible(e.target.checked)}
                    className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
                  />
                  <span>Допуск к дежурству</span>
                </label>
              )}
              <label className="flex cursor-pointer items-center gap-2.5 text-sm text-neutral-700 dark:text-neutral-300">
                <input
                  type="checkbox"
                  checked={newMustChange}
                  onChange={(e) => setNewMustChange(e.target.checked)}
                  className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
                />
                <span>Потребовать смену пароля при первом входе</span>
              </label>
            </div>
            <div className="mt-6 flex justify-end gap-3">
              <button
                type="button"
                onClick={() => setIsCreateOpen(false)}
                disabled={busy}
                className="btn-secondary"
              >
                Отмена
              </button>
              <button type="submit" disabled={busy} className="btn-primary min-w-[140px]">
                {busy ? 'Создание...' : 'Создать'}
              </button>
            </div>
          </form>
        </div>
      )}

      {/* Модалка сброса пароля */}
      {resetTarget && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setResetTarget(null)}
        >
          <form
            onSubmit={handleResetPassword}
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-7 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-5 flex items-center justify-between">
              <div>
                <h3 className="text-lg font-semibold text-neutral-900 dark:text-white">
                  Сброс пароля
                </h3>
                <p className="text-xs text-neutral-500 dark:text-neutral-400">
                  {resetTarget.full_name} (@{resetTarget.username})
                </p>
              </div>
              <button
                type="button"
                onClick={() => setResetTarget(null)}
                className="flex h-9 w-9 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 dark:hover:bg-neutral-800"
              >
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-4">
              <div>
                <label className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300">
                  Новый пароль (минимум 8 символов)
                </label>
                <input
                  type="password"
                  required
                  minLength={8}
                  autoFocus
                  value={resetPassword}
                  onChange={(e) => setResetPassword(e.target.value)}
                  placeholder="Введите новый пароль"
                  className="input-base"
                />
              </div>
              <label className="flex cursor-pointer items-center gap-2.5 text-sm text-neutral-700 dark:text-neutral-300">
                <input
                  type="checkbox"
                  checked={resetMustChange}
                  onChange={(e) => setResetMustChange(e.target.checked)}
                  className="h-4 w-4 rounded border-neutral-300 text-accent focus:ring-accent"
                />
                <span>Потребовать смену пароля при следующем входе</span>
              </label>
            </div>
            <div className="mt-6 flex justify-end gap-3">
              <button
                type="button"
                onClick={() => setResetTarget(null)}
                disabled={busy}
                className="btn-secondary"
              >
                Отмена
              </button>
              <button type="submit" disabled={busy} className="btn-primary min-w-[150px]">
                {busy ? 'Сохранение...' : 'Сбросить пароль'}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
};
