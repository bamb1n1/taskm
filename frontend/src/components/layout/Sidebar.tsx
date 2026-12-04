import React, { useMemo } from 'react';
import { NavLink } from 'react-router-dom';
import {
  BarChart3,
  Bell,
  Search,
  BookOpen,
  CalendarDays,
  Phone,
  CheckSquare,
  Kanban,
  KeyRound,
  LogOut,
  Moon,
  Repeat,
  Settings,
  Shield,
  Sun,
  Users,
} from 'lucide-react';
import { useAuth } from '../../context/AuthContext';
import { useBranding } from '../../context/BrandingContext';
import { useTheme } from '../../context/ThemeContext';

interface SidebarProps {
  onOpenChangePassword: () => void;
  onOpenSearch: () => void;
  onOpenNotifications: () => void;
  unreadCount: number;
}

interface NavItem {
  to: string;
  label: string;
  icon: React.ComponentType<{ className?: string }>;
  visible: boolean;
}

function getInitials(fullName: string): string {
  const parts = fullName.trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '?';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
}

export const Sidebar: React.FC<SidebarProps> = ({
  onOpenChangePassword,
  onOpenSearch,
  onOpenNotifications,
  unreadCount,
}) => {
  const { user, canAccessSettings, canAccessDuty, canAccessRecurring, logout } = useAuth();
  const { isDark, toggleTheme } = useTheme();
  const { appTitle, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled } = useBranding();

  const navItems = useMemo<NavItem[]>(
    () => [
      { to: '/my-tasks', label: 'Мои задачи', icon: CheckSquare, visible: true },
      { to: '/board', label: 'Канбан-доска', icon: Kanban, visible: true },
      { to: '/by-employees', label: 'Задачи по сотрудникам', icon: Users, visible: true },
      { to: '/calendar', label: 'Календарь', icon: CalendarDays, visible: true },
      { to: '/recurring', label: 'Повторяющиеся', icon: Repeat, visible: canAccessRecurring },
      { to: '/duty', label: 'Дежурства', icon: Shield, visible: dutyModuleEnabled && canAccessDuty },
      { to: '/knowledge', label: 'База знаний', icon: BookOpen, visible: kbModuleEnabled },
      { to: '/contacts', label: 'Контакты', icon: Phone, visible: contactsModuleEnabled },
      { to: '/analytics', label: 'Аналитика', icon: BarChart3, visible: true },
      {
        to: '/settings',
        label: 'Настройки',
        icon: Settings,
        visible: canAccessSettings,
      },
    ],
    [canAccessSettings, canAccessDuty, canAccessRecurring, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled]
  );

  const handleLogout = async () => {
    await logout();
  };

  return (
    <aside className="flex w-[280px] shrink-0 flex-col border-r border-neutral-200/80 bg-white px-5 py-6 dark:border-neutral-800 dark:bg-surface-dark">
      {/* Логотип / Название системы */}
      <div className="mb-6 flex items-center gap-3 px-1">
        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-neutral-900 text-white dark:bg-white dark:text-neutral-900">
          <Kanban className="h-5 w-5" />
        </div>
        <div className="min-w-0">
          <div className="truncate text-base font-semibold text-neutral-900 dark:text-white" title={appTitle}>
            {appTitle}
          </div>
          <div className="text-xs text-neutral-500 dark:text-neutral-400">
            Рабочее пространство
          </div>
        </div>
      </div>

      {/* Глобальный поиск и внутренние уведомления */}
      <div className="mb-4 grid grid-cols-2 gap-2">
        <button
          type="button"
          onClick={onOpenSearch}
          className="flex h-10 items-center justify-center gap-2 rounded-xl border border-neutral-200/90 bg-surface-lightMuted px-3 text-xs font-medium text-neutral-700 transition-colors hover:bg-neutral-200/60 dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
        >
          <Search className="h-4 w-4 shrink-0" />
          <span>Поиск</span>
        </button>
        <button
          type="button"
          onClick={onOpenNotifications}
          className="relative flex h-10 items-center justify-center gap-2 rounded-xl border border-neutral-200/90 bg-surface-lightMuted px-3 text-xs font-medium text-neutral-700 transition-colors hover:bg-neutral-200/60 dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
        >
          <Bell className="h-4 w-4 shrink-0" />
          <span>События</span>
          {unreadCount > 0 && (
            <span className="inline-flex min-w-[18px] items-center justify-center rounded-full bg-red-500 px-1.5 py-0.5 text-[10px] font-bold leading-none text-white">
              {unreadCount > 99 ? '99+' : unreadCount}
            </span>
          )}
        </button>
      </div>

      {/* Основная навигация — крупные и удобные для клика пункты */}
      <nav className="flex-1 space-y-1.5 overflow-y-auto pr-0.5" aria-label="Основная навигация">
        {navItems
          .filter((item) => item.visible)
          .map((item) => {
            const Icon = item.icon;
            return (
              <NavLink
                key={item.to}
                to={item.to}
                className={({ isActive }) =>
                  [
                    'flex h-11 items-center gap-3.5 rounded-xl px-3.5 text-sm font-medium transition-colors',
                    isActive
                      ? 'bg-accent text-white shadow-sm dark:bg-accent-dark'
                      : 'text-neutral-700 hover:bg-neutral-100 hover:text-neutral-950 dark:text-neutral-300 dark:hover:bg-neutral-800/80 dark:hover:text-white',
                  ].join(' ')
                }
              >
                <Icon className="h-[19px] w-[19px] shrink-0" />
                <span className="truncate">{item.label}</span>
              </NavLink>
            );
          })}
      </nav>

      {/* Нижний блок: переключатель темы и профиль пользователя */}
      <div className="mt-4 space-y-3 border-t border-neutral-200/80 pt-4 dark:border-neutral-800">
        {/* Переключатель Светлая / Темная тема */}
        <button
          type="button"
          onClick={toggleTheme}
          className="flex h-11 w-full items-center justify-between rounded-xl border border-neutral-200/90 bg-surface-lightMuted px-3.5 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-200/60 dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200 dark:hover:bg-neutral-800"
        >
          <span className="flex items-center gap-2.5">
            {isDark ? (
              <Moon className="h-4 w-4 text-accent-dark" />
            ) : (
              <Sun className="h-4 w-4 text-neutral-700" />
            )}
            <span>{isDark ? 'Темная тема' : 'Светлая тема'}</span>
          </span>
          <span
            className={[
              'relative inline-flex h-6 w-11 items-center rounded-full transition-colors',
              isDark ? 'bg-accent-dark' : 'bg-neutral-300',
            ].join(' ')}
          >
            <span
              className={[
                'inline-block h-4 w-4 transform rounded-full bg-white shadow transition-transform',
                isDark ? 'translate-x-6' : 'translate-x-1',
              ].join(' ')}
            />
          </span>
        </button>

        {/* Карточка текущего пользователя */}
        {user && (
          <div className="rounded-2xl border border-neutral-200/80 bg-surface-lightMuted p-3.5 dark:border-neutral-800 dark:bg-surface-darkSubtle">
            <div className="flex items-center gap-3">
              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-xs font-semibold text-white dark:bg-neutral-100 dark:text-neutral-900">
                {getInitials(user.full_name)}
              </div>
              <div className="min-w-0 flex-1">
                <div className="flex items-center gap-1.5">
                  <span className="truncate text-sm font-semibold text-neutral-900 dark:text-white">
                    {user.full_name}
                  </span>
                  {dutyModuleEnabled && user.is_current_duty && (
                    <span className="shrink-0 rounded-md bg-indigo-50 px-1.5 py-0.5 text-[10px] font-semibold text-indigo-700 dark:bg-indigo-950/70 dark:text-indigo-300">
                      Дежурный
                    </span>
                  )}
                </div>
                <div className="mt-0.5 flex items-center gap-1.5">
                  <span className="truncate text-xs text-neutral-500 dark:text-neutral-400">
                    @{user.username}
                  </span>
                  <span className="text-neutral-300 dark:text-neutral-600">•</span>
                  <span className="truncate text-xs font-medium text-neutral-600 dark:text-neutral-300">
                    {user.role.name}
                  </span>
                </div>
              </div>
            </div>
            <div className="mt-3 grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={onOpenChangePassword}
                className="flex h-10 items-center justify-center gap-1.5 rounded-xl border border-neutral-200 bg-white px-2.5 text-xs font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:bg-neutral-800"
              >
                <KeyRound className="h-3.5 w-3.5 shrink-0" />
                <span>Пароль</span>
              </button>
              <button
                type="button"
                onClick={handleLogout}
                className="flex h-10 items-center justify-center gap-1.5 rounded-xl border border-neutral-200 bg-white px-2.5 text-xs font-medium text-neutral-700 transition-colors hover:border-red-200 hover:bg-red-50 hover:text-red-600 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:border-red-900/60 dark:hover:bg-red-950/40 dark:hover:text-red-400"
              >
                <LogOut className="h-3.5 w-3.5 shrink-0" />
                <span>Выйти</span>
              </button>
            </div>
          </div>
        )}
      </div>
    </aside>
  );
};
