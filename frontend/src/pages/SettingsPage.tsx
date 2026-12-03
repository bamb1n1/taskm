import React, { useCallback, useEffect, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  Columns3,
  Palette,
  Save,
  Shield,
  SlidersHorizontal,
  Users,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kanbanApi } from '../api/endpoints';
import { RbacAdminTab } from '../components/admin/RbacAdminTab';
import { TaskTypesAdminTab } from '../components/admin/TaskTypesAdminTab';
import { UsersAdminTab } from '../components/admin/UsersAdminTab';
import { ColumnManagerModal } from '../components/kanban/ColumnManagerModal';
import { useAuth } from '../context/AuthContext';
import { useBranding } from '../context/BrandingContext';
import type { Column } from '../types';

type SettingsTab = 'users' | 'rbac' | 'task_types' | 'columns' | 'general';

export const SettingsPage: React.FC = () => {
  const { isAdmin, hasPermission } = useAuth();
  const { appTitle, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled, updateAppTitle, updateModules } = useBranding();
  const canManageColumns = hasPermission('kanban:manage_columns');

  const [activeTab, setActiveTab] = useState<SettingsTab>(isAdmin ? 'users' : 'columns');
  const [columns, setColumns] = useState<Column[]>([]);
  const [isColumnModalOpen, setIsColumnModalOpen] = useState(false);

  const [titleInput, setTitleInput] = useState(appTitle);
  const [titleBusy, setTitleBusy] = useState(false);
  const [titleError, setTitleError] = useState<string | null>(null);
  const [titleNotice, setTitleNotice] = useState<string | null>(null);
  const [moduleBusy, setModuleBusy] = useState(false);
  const [moduleError, setModuleError] = useState<string | null>(null);
  const [moduleNotice, setModuleNotice] = useState<string | null>(null);

  useEffect(() => {
    setTitleInput(appTitle);
  }, [appTitle]);

  const loadColumns = useCallback(async () => {
    try {
      const cols = await kanbanApi.listColumns();
      setColumns(cols);
    } catch {
      // handled gracefully
    }
  }, []);

  useEffect(() => {
    if (canManageColumns) {
      loadColumns();
    }
  }, [canManageColumns, loadColumns]);

  const handleSaveAppTitle = async (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = titleInput.trim();
    setTitleError(null);
    setTitleNotice(null);
    if (!trimmed) {
      setTitleError('Название приложения не может быть пустым.');
      return;
    }
    setTitleBusy(true);
    try {
      await updateAppTitle(trimmed);
      setTitleNotice('Название приложения успешно обновлено.');
    } catch (err) {
      setTitleError(extractApiErrorMessage(err, 'Не удалось сохранить название приложения.'));
    } finally {
      setTitleBusy(false);
    }
  };

  const handleToggleModule = async (
    key: 'duty_module_enabled' | 'kb_module_enabled' | 'contacts_module_enabled',
    currentValue: boolean,
    label: string
  ) => {
    setModuleError(null);
    setModuleNotice(null);
    setModuleBusy(true);
    try {
      await updateModules({ [key]: !currentValue });
      setModuleNotice(!currentValue ? `Модуль «${label}» включён.` : `Модуль «${label}» отключён.`);
    } catch (err) {
      setModuleError(extractApiErrorMessage(err, 'Не удалось обновить состояние модуля.'));
    } finally {
      setModuleBusy(false);
    }
  };

  const tabs: Array<{
    key: SettingsTab;
    label: string;
    icon: React.ComponentType<{ className?: string }>;
    visible: boolean;
  }> = [
    { key: 'users', label: 'Пользователи', icon: Users, visible: isAdmin },
    { key: 'rbac', label: 'Права доступа (RBAC)', icon: Shield, visible: isAdmin },
    { key: 'task_types', label: 'Типы задач и цвета', icon: Palette, visible: isAdmin },
    { key: 'columns', label: 'Колонки канбана', icon: Columns3, visible: canManageColumns },
    { key: 'general', label: 'Общие', icon: SlidersHorizontal, visible: isAdmin },
  ];

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
          Настройки
        </h1>
        <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
          {isAdmin
            ? 'Управление учётными записями, правами доступа, типами задач, колонками и названием системы'
            : 'Управление колонками и WIP-лимитами общей канбан-доски'}
        </p>
      </div>

      <div className="flex flex-wrap items-center gap-2 rounded-2xl border border-neutral-200/80 bg-white p-2 dark:border-neutral-800 dark:bg-surface-dark">
        {tabs
          .filter((t) => t.visible)
          .map((tab) => {
            const Icon = tab.icon;
            const selected = activeTab === tab.key;
            return (
              <button
                key={tab.key}
                type="button"
                onClick={() => setActiveTab(tab.key)}
                className={[
                  'flex h-11 items-center gap-2.5 rounded-xl px-5 text-sm font-medium transition-colors',
                  selected
                    ? 'bg-accent text-white shadow-sm dark:bg-accent-dark'
                    : 'text-neutral-700 hover:bg-neutral-100 dark:text-neutral-300 dark:hover:bg-neutral-800',
                ].join(' ')}
              >
                <Icon className="h-4 w-4" />
                <span>{tab.label}</span>
              </button>
            );
          })}
      </div>

      {activeTab === 'users' && isAdmin && <UsersAdminTab />}
      {activeTab === 'rbac' && isAdmin && <RbacAdminTab />}
      {activeTab === 'task_types' && isAdmin && <TaskTypesAdminTab />}
      {activeTab === 'columns' && canManageColumns && (
        <div className="card-surface p-6">
          <div className="mb-5 flex items-center justify-between gap-4">
            <div>
              <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
                Текущие колонки канбан-доски
              </h2>
              <p className="mt-0.5 text-sm text-neutral-500 dark:text-neutral-400">
                Настройте названия, порядок сортировки и WIP-лимиты колонок.
              </p>
            </div>
            <button
              type="button"
              onClick={() => setIsColumnModalOpen(true)}
              className="btn-primary px-5"
            >
              <Columns3 className="h-4 w-4" />
              <span>Редактировать колонки</span>
            </button>
          </div>
          <div className="grid grid-cols-3 gap-3">
            {columns.map((col) => (
              <div
                key={col.id}
                className="rounded-xl border border-neutral-200/80 bg-neutral-50/70 p-4 dark:border-neutral-800 dark:bg-surface-darkSubtle/60"
              >
                <div className="flex items-center gap-2.5">
                  <span
                    className="h-3 w-3 rounded-full"
                    style={{ backgroundColor: col.color_hex || '#64748B' }}
                  />
                  <span className="text-sm font-semibold text-neutral-900 dark:text-white">
                    {col.name}
                  </span>
                </div>
                <div className="mt-2 text-xs text-neutral-500 dark:text-neutral-400">
                  WIP-лимит: {col.wip_limit !== null ? col.wip_limit : 'без ограничений'}
                </div>
              </div>
            ))}
          </div>
          <ColumnManagerModal
            isOpen={isColumnModalOpen}
            columns={columns}
            onClose={() => setIsColumnModalOpen(false)}
            onColumnsChanged={loadColumns}
          />
        </div>
      )}
      {activeTab === 'general' && isAdmin && (
        <div className="space-y-5">
        <form onSubmit={handleSaveAppTitle} className="card-surface max-w-2xl space-y-4 p-6">
          <div>
            <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
              Название системы
            </h2>
            <p className="mt-0.5 text-sm text-neutral-500 dark:text-neutral-400">
              Отображается в верхнем левом углу интерфейса, на странице входа и во вкладке браузера.
            </p>
          </div>
          {titleError && (
            <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
              <AlertCircle className="h-4 w-4 shrink-0" />
              <span>{titleError}</span>
            </div>
          )}
          {titleNotice && (
            <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
              <CheckCircle2 className="h-4 w-4 shrink-0" />
              <span>{titleNotice}</span>
            </div>
          )}
          <div className="flex flex-wrap items-center gap-3">
            <input
              type="text"
              maxLength={80}
              required
              value={titleInput}
              onChange={(e) => setTitleInput(e.target.value)}
              placeholder="Например: Таск-менеджер"
              disabled={titleBusy}
              className="input-base max-w-md flex-1"
            />
            <button
              type="submit"
              disabled={titleBusy || !titleInput.trim()}
              className="btn-primary px-5"
            >
              <Save className="h-4 w-4" />
              <span>{titleBusy ? 'Сохранение...' : 'Сохранить'}</span>
            </button>
          </div>
        </form>

        <div className="card-surface max-w-2xl space-y-4 p-6">
          <div>
            <h2 className="text-base font-semibold text-neutral-900 dark:text-white">
              Модули системы
            </h2>
            <p className="mt-0.5 text-sm text-neutral-500 dark:text-neutral-400">
              Глобальное включение и отключение подключаемых модулей для всех пользователей.
            </p>
          </div>
          {moduleError && (
            <div className="flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
              <AlertCircle className="h-4 w-4 shrink-0" />
              <span>{moduleError}</span>
            </div>
          )}
          {moduleNotice && (
            <div className="flex items-center gap-2.5 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-700 dark:border-emerald-900/60 dark:bg-emerald-950/40 dark:text-emerald-300">
              <CheckCircle2 className="h-4 w-4 shrink-0" />
              <span>{moduleNotice}</span>
            </div>
          )}
          {[
            {
              key: 'duty_module_enabled' as const,
              label: 'Модуль дежурств',
              desc: 'Раздел «Дежурства», передача смен, слой в календаре и назначение задач на текущего дежурного.',
              enabled: dutyModuleEnabled,
            },
            {
              key: 'kb_module_enabled' as const,
              label: 'База знаний',
              desc: 'Иерархическая Wiki с историей правок и гибким ограничением редактирования страниц.',
              enabled: kbModuleEnabled,
            },
            {
              key: 'contacts_module_enabled' as const,
              label: 'Контакты',
              desc: 'Общий телефонный справочник сотрудников и контрагентов с поиском.',
              enabled: contactsModuleEnabled,
            },
          ].map((mod) => (
            <div
              key={mod.key}
              className="flex items-center justify-between gap-4 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-4 py-3.5 dark:border-neutral-800 dark:bg-surface-darkSubtle/60"
            >
              <div>
                <div className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
                  <Shield className="h-4 w-4 text-indigo-600 dark:text-indigo-400" />
                  <span>{mod.label}</span>
                  <span
                    className={[
                      'rounded-md px-2 py-0.5 text-[11px] font-semibold',
                      mod.enabled
                        ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300'
                        : 'bg-neutral-200 text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400',
                    ].join(' ')}
                  >
                    {mod.enabled ? 'Вкл' : 'Выкл'}
                  </span>
                </div>
                <p className="mt-1 text-xs text-neutral-500 dark:text-neutral-400">{mod.desc}</p>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={mod.enabled}
                disabled={moduleBusy}
                onClick={() => handleToggleModule(mod.key, mod.enabled, mod.label)}
                className={[
                  'relative inline-flex h-7 w-12 shrink-0 cursor-pointer items-center rounded-full transition-colors disabled:opacity-50',
                  mod.enabled ? 'bg-accent dark:bg-accent-dark' : 'bg-neutral-300 dark:bg-neutral-700',
                ].join(' ')}
              >
                <span
                  className={[
                    'inline-block h-5 w-5 transform rounded-full bg-white shadow transition-transform',
                    mod.enabled ? 'translate-x-6' : 'translate-x-1',
                  ].join(' ')}
                />
              </button>
            </div>
          ))}
        </div>
        </div>
      )}
    </div>
  );
};
