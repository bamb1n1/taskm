import React, { useCallback, useState } from 'react';
import { Navigate, Route, Routes, useLocation } from 'react-router-dom';
import { Layout } from './components/layout/Layout';
import { TaskModal } from './components/task/TaskModal';
import { useAuth } from './context/AuthContext';
import { useBranding } from './context/BrandingContext';
import { AnalyticsPage } from './pages/AnalyticsPage';
import { BoardPage } from './pages/BoardPage';
import { CalendarPage } from './pages/CalendarPage';
import { ContactsPage } from './pages/ContactsPage';
import { DutyPage } from './pages/DutyPage';
import { KnowledgeBasePage } from './pages/KnowledgeBasePage';
import { EmployeeDetailTasksPage } from './pages/EmployeeDetailTasksPage';
import { EmployeeTasksPage } from './pages/EmployeeTasksPage';
import { LoginPage } from './pages/LoginPage';
import { MyTasksPage } from './pages/MyTasksPage';
import { RecurringTasksPage } from './pages/RecurringTasksPage';
import { SettingsPage } from './pages/SettingsPage';

/** Защита маршрутов для авторизованных пользователей */
const RequireAuth: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { isAuthenticated, isLoading } = useAuth();
  const location = useLocation();

  if (isLoading) {
    return (
      <div className="flex min-h-screen items-center justify-center text-sm text-neutral-500 dark:text-neutral-400">
        Проверка сессии...
      </div>
    );
  }
  if (!isAuthenticated) {
    return <Navigate to="/login" state={{ from: location }} replace />;
  }
  return children;
};

/** Защита маршрута настроек / админки (Администратор, Руководитель или право управления колонками) */
const RequireSettingsAccess: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { canAccessSettings } = useAuth();
  if (!canAccessSettings) {
    return <Navigate to="/my-tasks" replace />;
  }
  return children;
};

const RequireDutyAccess: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { canAccessDuty } = useAuth();
  const { dutyModuleEnabled } = useBranding();
  if (!dutyModuleEnabled || !canAccessDuty) {
    return <Navigate to="/my-tasks" replace />;
  }
  return children;
};

const RequireRecurringAccess: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { canAccessRecurring } = useAuth();
  if (!canAccessRecurring) {
    return <Navigate to="/my-tasks" replace />;
  }
  return children;
};

const RequireKbEnabled: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { kbModuleEnabled } = useBranding();
  if (!kbModuleEnabled) return <Navigate to="/my-tasks" replace />;
  return children;
};

const RequireContactsEnabled: React.FC<{ children: React.ReactElement }> = ({ children }) => {
  const { contactsModuleEnabled } = useBranding();
  if (!contactsModuleEnabled) return <Navigate to="/my-tasks" replace />;
  return children;
};

interface TaskModalState {
  isOpen: boolean;
  taskId: number | null;
  defaultStatusId?: number;
}

export const App: React.FC = () => {
  const [modalState, setModalState] = useState<TaskModalState>({
    isOpen: false,
    taskId: null,
    defaultStatusId: undefined,
  });
  const [refreshKey, setRefreshKey] = useState(0);

  const openTask = useCallback((taskId: number) => {
    setModalState({ isOpen: true, taskId, defaultStatusId: undefined });
  }, []);

  const openCreateTask = useCallback((defaultStatusId?: number) => {
    setModalState({ isOpen: true, taskId: null, defaultStatusId });
  }, []);

  const closeModal = useCallback(() => {
    setModalState((prev) => ({ ...prev, isOpen: false }));
  }, []);

  const handleTaskSaved = useCallback(() => {
    setRefreshKey((k) => k + 1);
  }, []);

  return (
    <>
      <Routes>
        <Route path="/login" element={<LoginPage />} />
        <Route
          path="/"
          element={
            <RequireAuth>
              <Layout onSelectTask={openTask} />
            </RequireAuth>
          }
        >
          <Route index element={<Navigate to="/my-tasks" replace />} />
          <Route
            path="board"
            element={
              <BoardPage
                onSelectTask={openTask}
                onCreateTask={openCreateTask}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="my-tasks"
            element={
              <MyTasksPage
                onSelectTask={openTask}
                onCreateTask={() => openCreateTask()}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="by-employees"
            element={
              <EmployeeTasksPage
                onSelectTask={openTask}
                onCreateTask={() => openCreateTask()}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="by-employees/:userId"
            element={
              <EmployeeDetailTasksPage
                onSelectTask={openTask}
                onCreateTask={() => openCreateTask()}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="calendar"
            element={
              <CalendarPage
                onSelectTask={openTask}
                onCreateTask={() => openCreateTask()}
                refreshKey={refreshKey}
              />
            }
          />
          <Route
            path="recurring"
            element={
              <RequireRecurringAccess>
                <RecurringTasksPage onSelectTask={openTask} onTaskCreated={handleTaskSaved} />
              </RequireRecurringAccess>
            }
          />
          <Route
            path="duty"
            element={
              <RequireDutyAccess>
                <DutyPage />
              </RequireDutyAccess>
            }
          />
          <Route
            path="knowledge"
            element={
              <RequireKbEnabled>
                <KnowledgeBasePage />
              </RequireKbEnabled>
            }
          />
          <Route
            path="knowledge/:pageId"
            element={
              <RequireKbEnabled>
                <KnowledgeBasePage />
              </RequireKbEnabled>
            }
          />
          <Route
            path="contacts"
            element={
              <RequireContactsEnabled>
                <ContactsPage />
              </RequireContactsEnabled>
            }
          />
          <Route path="analytics" element={<AnalyticsPage />} />
          <Route
            path="settings"
            element={
              <RequireSettingsAccess>
                <SettingsPage />
              </RequireSettingsAccess>
            }
          />
        </Route>
        <Route path="*" element={<Navigate to="/my-tasks" replace />} />
      </Routes>

      {/* Единое модальное окно задачи, доступное со всех экранов */}
      <TaskModal
        isOpen={modalState.isOpen}
        taskId={modalState.taskId}
        defaultStatusId={modalState.defaultStatusId}
        onClose={closeModal}
        onSaved={handleTaskSaved}
      />
    </>
  );
};

export default App;
