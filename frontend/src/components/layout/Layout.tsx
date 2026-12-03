import React, { useState } from 'react';
import { Outlet } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
import { ChangePasswordModal } from './ChangePasswordModal';
import { Sidebar } from './Sidebar';
import { APP_VERSION } from '../../version';

export const Layout: React.FC = () => {
  const { user } = useAuth();
  const [isPasswordModalOpen, setIsPasswordModalOpen] = useState(false);

  // Если Администратор выставил must_change_password=true — открываем модалку принудительно
  const forcePasswordChange = Boolean(user?.must_change_password);
  const showPasswordModal = forcePasswordChange || isPasswordModalOpen;

  return (
    <div className="flex h-screen overflow-hidden bg-surface-lightMuted dark:bg-surface-darkMuted">
      <Sidebar onOpenChangePassword={() => setIsPasswordModalOpen(true)} />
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
    </div>
  );
};
