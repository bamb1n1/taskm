import React, { useCallback, useEffect, useState } from 'react';
import { AlertCircle, CheckCircle2, Shield, UserCog } from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { rbacApi, usersApi } from '../../api/endpoints';
import type {
  PermissionCode,
  RoleCode,
  RolePermissionsMatrix,
  User,
  UserPermissions,
} from '../../types';

export const RbacAdminTab: React.FC = () => {
  const [matrix, setMatrix] = useState<RolePermissionsMatrix[]>([]);
  const [users, setUsers] = useState<User[]>([]);
  const [selectedUserId, setSelectedUserId] = useState<number | ''>('');
  const [userPerms, setUserPerms] = useState<UserPermissions | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const loadInitial = useCallback(async () => {
    setIsLoading(true);
    setError(null);
    try {
      const [matrixData, usersData] = await Promise.all([
        rbacApi.getMatrix(),
        usersApi.list({ include_inactive: false }),
      ]);
      setMatrix(matrixData);
      const nonAdmins = usersData.filter((u) => u.role.code !== 'admin');
      setUsers(nonAdmins);
      if (nonAdmins.length > 0 && selectedUserId === '') {
        setSelectedUserId(nonAdmins[0].id);
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить матрицу прав доступа.'));
    } finally {
      setIsLoading(false);
    }
  }, [selectedUserId]);

  useEffect(() => {
    loadInitial();
  }, [loadInitial]);

  const loadUserPerms = useCallback(async (uid: number) => {
    try {
      const data = await rbacApi.getUserPermissions(uid);
      setUserPerms(data);
    } catch (err) {
      setError(
        extractApiErrorMessage(err, 'Не удалось загрузить индивидуальные права пользователя.')
      );
    }
  }, []);

  useEffect(() => {
    if (selectedUserId !== '') {
      loadUserPerms(selectedUserId);
    } else {
      setUserPerms(null);
    }
  }, [selectedUserId, loadUserPerms]);

  const handleToggleRolePermission = async (
    roleCode: RoleCode,
    permCode: PermissionCode,
    currentVal: boolean
  ) => {
    if (roleCode === 'admin') return;
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      const updatedRole = await rbacApi.updateRolePermissions(roleCode, {
        [permCode]: !currentVal,
      });
      setMatrix((prev) => prev.map((m) => (m.role.code === roleCode ? updatedRole : m)));
      if (selectedUserId !== '') {
        await loadUserPerms(selectedUserId);
      }
      setNotice('Права группы обновлены.');
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить права группы.'));
    } finally {
      setBusy(false);
    }
  };

  const handleSetUserOverride = async (
    permCode: PermissionCode,
    nextOverride: boolean | null
  ) => {
    if (selectedUserId === '') return;
    setError(null);
    setNotice(null);
    setBusy(true);
    try {
      const updated = await rbacApi.updateUserOverrides(selectedUserId, {
        [permCode]: nextOverride,
      });
      setUserPerms(updated);
      setNotice('Индивидуальные права пользователя обновлены.');
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить индивидуальные права.'));
    } finally {
      setBusy(false);
    }
  };

  if (isLoading) {
    return (
      <div className="card-surface p-10 text-center text-sm text-neutral-500">
        Загрузка матрицы прав...
      </div>
    );
  }

  const editableRoles = matrix.filter((m) => m.role.code !== 'admin');
  const permissionList = editableRoles[0]?.permissions ?? [];

  return (
    <div className="space-y-5">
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

      {/* 1. Матрица прав для групп */}
      <section className="card-surface overflow-hidden">
        <div className="flex items-center gap-3 border-b border-neutral-200/80 px-6 py-4 dark:border-neutral-800">
          <Shield className="h-5 w-5 text-accent dark:text-accent-dark" />
          <div>
            <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
              Права по умолчанию для групп (ролей)
            </h2>
            <p className="text-xs text-neutral-500 dark:text-neutral-400">
              Роль «Администратор» всегда обладает полным доступом ко всем функциям системы.
            </p>
          </div>
        </div>
        <table className="w-full border-collapse text-left">
          <thead>
            <tr className="border-b border-neutral-200/80 bg-neutral-50/80 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:border-neutral-800 dark:bg-surface-darkSubtle/60 dark:text-neutral-400">
              <th className="px-6 py-3.5">Право доступа</th>
              {editableRoles.map((roleBlock) => (
                <th key={roleBlock.role.code} className="w-48 px-6 py-3.5 text-center">
                  {roleBlock.role.name}
                </th>
              ))}
            </tr>
          </thead>
          <tbody className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {permissionList.map((perm) => (
              <tr
                key={perm.permission_code}
                className="transition-colors hover:bg-neutral-50/60 dark:hover:bg-neutral-800/30"
              >
                <td className="px-6 py-4">
                  <div className="text-sm font-semibold text-neutral-900 dark:text-white">
                    {perm.permission_name}
                  </div>
                  {perm.description && (
                    <div className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                      {perm.description}
                    </div>
                  )}
                </td>
                {editableRoles.map((roleBlock) => {
                  const item = roleBlock.permissions.find(
                    (p) => p.permission_code === perm.permission_code
                  );
                  const checked = Boolean(item?.is_granted);
                  return (
                    <td key={roleBlock.role.code} className="px-6 py-4 text-center">
                      <button
                        type="button"
                        role="switch"
                        aria-checked={checked}
                        disabled={busy}
                        onClick={() =>
                          handleToggleRolePermission(
                            roleBlock.role.code,
                            perm.permission_code,
                            checked
                          )
                        }
                        className={[
                          'relative inline-flex h-7 items-center rounded-full transition-colors disabled:opacity-50',
                          checked ? 'bg-accent dark:bg-accent-dark' : 'bg-neutral-300 dark:bg-neutral-700',
                        ].join(' ')}
                        style={{ width: '52px' }}
                      >
                        <span
                          className={[
                            'inline-block h-5 w-5 transform rounded-full bg-white shadow transition-transform',
                            checked ? 'translate-x-7' : 'translate-x-1',
                          ].join(' ')}
                        />
                      </button>
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      {/* 2. Индивидуальные переопределения для конкретного сотрудника */}
      <section className="card-surface overflow-hidden">
        <div className="flex flex-wrap items-center justify-between gap-4 border-b border-neutral-200/80 px-6 py-4 dark:border-neutral-800">
          <div className="flex items-center gap-3">
            <UserCog className="h-5 w-5 text-accent dark:text-accent-dark" />
            <div>
              <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
                Индивидуальные права сотрудника
              </h2>
              <p className="text-xs text-neutral-500 dark:text-neutral-400">
                Индивидуальные настройки имеют приоритет выше прав группы.
              </p>
            </div>
          </div>
          <select
            value={selectedUserId}
            onChange={(e) => setSelectedUserId(e.target.value ? Number(e.target.value) : '')}
            className="input-base w-[280px]"
          >
            {users.length === 0 ? (
              <option value="">Нет пользователей (кроме Админов)</option>
            ) : (
              users.map((u) => (
                <option key={u.id} value={u.id}>
                  {u.full_name} ({u.role.name})
                </option>
              ))
            )}
          </select>
        </div>
        {!userPerms ? (
          <div className="p-10 text-center text-sm text-neutral-500">
            Выберите сотрудника для настройки индивидуальных прав.
          </div>
        ) : (
          <div className="divide-y divide-neutral-100 dark:divide-neutral-800/80">
            {userPerms.permissions.map((item) => {
              const mode: 'role' | 'allow' | 'deny' =
                item.override_granted === null
                  ? 'role'
                  : item.override_granted
                    ? 'allow'
                    : 'deny';
              return (
                <div
                  key={item.permission_code}
                  className="flex flex-wrap items-center justify-between gap-4 px-6 py-4"
                >
                  <div className="min-w-0 flex-1">
                    <div className="flex items-center gap-2.5">
                      <span className="text-sm font-semibold text-neutral-900 dark:text-white">
                        {item.permission_name}
                      </span>
                      <span
                        className={[
                          'rounded-md px-2 py-0.5 text-[11px] font-semibold',
                          item.effective_granted
                            ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/50 dark:text-emerald-300'
                            : 'bg-neutral-100 text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400',
                        ].join(' ')}
                      >
                        Итого: {item.effective_granted ? 'Разрешено' : 'Запрещено'}
                      </span>
                    </div>
                    <div className="mt-0.5 text-xs text-neutral-500 dark:text-neutral-400">
                      По роли «{userPerms.role.name}»: {item.role_granted ? 'разрешено' : 'запрещено'}
                    </div>
                  </div>
                  {/* Крупный 3-позиционный переключатель */}
                  <div className="flex items-center gap-1 rounded-xl bg-surface-lightMuted p-1 dark:bg-surface-darkSubtle">
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => handleSetUserOverride(item.permission_code, null)}
                      className={[
                        'h-9 rounded-lg px-3.5 text-xs font-medium transition-colors',
                        mode === 'role'
                          ? 'bg-white text-neutral-900 shadow-sm dark:bg-surface-dark dark:text-white'
                          : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                      ].join(' ')}
                    >
                      По роли
                    </button>
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => handleSetUserOverride(item.permission_code, true)}
                      className={[
                        'h-9 rounded-lg px-3.5 text-xs font-medium transition-colors',
                        mode === 'allow'
                          ? 'bg-emerald-600 text-white shadow-sm'
                          : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                      ].join(' ')}
                    >
                      Разрешить
                    </button>
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => handleSetUserOverride(item.permission_code, false)}
                      className={[
                        'h-9 rounded-lg px-3.5 text-xs font-medium transition-colors',
                        mode === 'deny'
                          ? 'bg-red-600 text-white shadow-sm'
                          : 'text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-white',
                      ].join(' ')}
                    >
                      Запретить
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </section>
    </div>
  );
};
