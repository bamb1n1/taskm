import React, { useState } from 'react';
import { Outlet } from 'react-router-dom';
import { useAuth } from '../../context/AuthContext';
import { ChangePasswordModal } from './ChangePasswordModal';
import { Sidebar } from './Sidebar';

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
        <div className="flex-1 overflow-y-auto px-8 py-7">
          {!forcePasswordChange && <Outlet />}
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
