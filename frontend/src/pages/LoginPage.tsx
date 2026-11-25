import React, { useState } from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { AlertCircle, Kanban, Moon, Sun } from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { useAuth } from '../context/AuthContext';
import { useBranding } from '../context/BrandingContext';
import { useTheme } from '../context/ThemeContext';

export const LoginPage: React.FC = () => {
  const { isAuthenticated, login } = useAuth();
  const { appTitle } = useBranding();
  const { isDark, toggleTheme } = useTheme();
  const location = useLocation();
  const [username, setUsername] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [isSubmitting, setIsSubmitting] = useState(false);

  const from =
    (location.state as { from?: { pathname?: string } } | null)?.from?.pathname || '/my-tasks';

  if (isAuthenticated) {
    return <Navigate to={from} replace />;
  }

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setIsSubmitting(true);
    try {
      await login({ username: username.trim(), password });
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Неверный логин или пароль.'));
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <div className="relative flex min-h-screen items-center justify-center bg-surface-lightMuted p-6 dark:bg-surface-darkMuted">
      <button
        type="button"
        onClick={toggleTheme}
        className="absolute right-5 top-5 flex h-11 items-center gap-2.5 rounded-xl border border-neutral-200 bg-white px-4 text-sm font-medium text-neutral-700 transition-colors hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-dark dark:text-neutral-200 dark:hover:bg-neutral-800"
      >
        {isDark ? <Sun className="h-4 w-4" /> : <Moon className="h-4 w-4" />}
        <span>{isDark ? 'Светлая тема' : 'Темная тема'}</span>
      </button>

      <div className="card-surface w-full max-w-md p-8">
        <div className="mb-7 flex flex-col items-center text-center">
          <div className="mb-4 flex h-14 w-14 items-center justify-center rounded-2xl bg-neutral-900 text-white dark:bg-white dark:text-neutral-900">
            <Kanban className="h-7 w-7" />
          </div>
          <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
            {appTitle}
          </h1>
          <p className="mt-1 text-sm text-neutral-500 dark:text-neutral-400">
            Вход в корпоративное рабочее пространство
          </p>
        </div>

        {error && (
          <div className="mb-5 flex items-start gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
            <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
            <span>{error}</span>
          </div>
        )}

        <form onSubmit={handleSubmit} className="space-y-4">
          <div>
            <label
              htmlFor="login-username"
              className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300"
            >
              Логин
            </label>
            <input
              id="login-username"
              type="text"
              required
              autoFocus
              autoComplete="username"
              value={username}
              onChange={(e) => setUsername(e.target.value)}
              placeholder="Введите ваш логин"
              className="input-base"
              disabled={isSubmitting}
            />
          </div>
          <div>
            <label
              htmlFor="login-password"
              className="mb-1.5 block text-sm font-medium text-neutral-700 dark:text-neutral-300"
            >
              Пароль
            </label>
            <input
              id="login-password"
              type="password"
              required
              autoComplete="current-password"
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              placeholder="Введите пароль"
              className="input-base"
              disabled={isSubmitting}
            />
          </div>
          <button type="submit" disabled={isSubmitting} className="btn-primary mt-2 w-full">
            {isSubmitting ? 'Выполняется вход...' : 'Войти'}
          </button>
        </form>

        <p className="mt-6 text-center text-xs text-neutral-400 dark:text-neutral-500">
          Учётные записи создаёт и сбрасывает пароли только Администратор системы.
        </p>
      </div>
    </div>
  );
};
