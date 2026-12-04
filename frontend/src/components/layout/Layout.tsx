import React, { useCallback, useEffect, useState } from 'react';
import { Outlet } from 'react-router-dom';
import { notificationsApi, type NotificationItem } from '../../api/endpoints';
import { useAuth } from '../../context/AuthContext';
import { APP_VERSION } from '../../version';
import { ChangePasswordModal } from './ChangePasswordModal';
import { GlobalSearchModal } from './GlobalSearchModal';
import { NotificationsModal } from './NotificationsModal';
import { Sidebar } from './Sidebar';

interface LayoutProps {
  onSelectTask?: (taskId: number) => void;
}

export const Layout: React.FC<LayoutProps> = ({ onSelectTask }) => {
  const { user } = useAuth();
  const [isPasswordModalOpen, setIsPasswordModalOpen] = useState(false);
  const [isSearchOpen, setIsSearchOpen] = useState(false);
  const [isNotificationsOpen, setIsNotificationsOpen] = useState(false);
  const [notifications, setNotifications] = useState<NotificationItem[]>([]);
  const [unreadCount, setUnreadCount] = useState(0);

  const loadNotifications = useCallback(async () => {
    try {
      const res = await notificationsApi.list(30);
      setNotifications(res.items);
      setUnreadCount(res.unread_count);
    } catch {
      // игнорируем временные сетевые сбои при фоновом опросе
    }
  }, []);

  useEffect(() => {
    if (!user || user.must_change_password) return;
    loadNotifications();
    const timer = window.setInterval(loadNotifications, 30000);
    const onFocus = () => loadNotifications();
    window.addEventListener('focus', onFocus);
    return () => {
      window.clearInterval(timer);
      window.removeEventListener('focus', onFocus);
    };
  }, [user, loadNotifications]);

  const handleMarkRead = async (id: number) => {
    try {
      await notificationsApi.markRead(id);
      setNotifications((prev) => prev.map((n) => (n.id === id ? { ...n, is_read: true } : n)));
      setUnreadCount((c) => Math.max(0, c - 1));
    } catch {
      // ignore
    }
  };

  const handleMarkAllRead = async () => {
    try {
      await notificationsApi.markAllRead();
      setNotifications((prev) => prev.map((n) => ({ ...n, is_read: true })));
      setUnreadCount(0);
    } catch {
      // ignore
    }
  };

  const forcePasswordChange = Boolean(user?.must_change_password);
  const showPasswordModal = forcePasswordChange || isPasswordModalOpen;

  return (
    <div className="flex h-screen overflow-hidden bg-surface-lightMuted dark:bg-surface-darkMuted">
      <Sidebar
        onOpenChangePassword={() => setIsPasswordModalOpen(true)}
        onOpenSearch={() => setIsSearchOpen(true)}
        onOpenNotifications={() => {
          loadNotifications();
          setIsNotificationsOpen(true);
        }}
        unreadCount={unreadCount}
      />
      <main className="flex min-w-0 flex-1 flex-col overflow-hidden">
        <div className="flex flex-1 flex-col overflow-y-auto px-8 py-7">
          <div className="flex-1">{!forcePasswordChange && <Outlet />}</div>
          <footer className="mt-10 select-none pt-4 text-center text-xs font-medium tracking-wide text-neutral-400/70 [text-shadow:0_1px_0_rgba(255,255,255,0.85)] dark:text-neutral-600/80 dark:[text-shadow:0_-1px_0_rgba(0,0,0,0.65)]">
            By Bamb1n1 2026 | Task-M v{APP_VERSION}
          </footer>
        </div>
      </main>
      <ChangePasswordModal
        isOpen={showPasswordModal}
        forceChange={forcePasswordChange}
        onClose={() => setIsPasswordModalOpen(false)}
      />
      <GlobalSearchModal
        isOpen={isSearchOpen}
        onClose={() => setIsSearchOpen(false)}
        onSelectTask={(id) => onSelectTask?.(id)}
      />
      <NotificationsModal
        isOpen={isNotificationsOpen}
        items={notifications}
        onClose={() => setIsNotificationsOpen(false)}
        onMarkRead={handleMarkRead}
        onMarkAllRead={handleMarkAllRead}
        onSelectTask={(id) => onSelectTask?.(id)}
      />
    </div>
  );
};
