import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
} from 'react';
import { UNAUTHORIZED_EVENT, tokenStorage } from '../api/client';
import { authApi } from '../api/endpoints';
import type {
  ChangeOwnPasswordRequest,
  CurrentUser,
  LoginRequest,
  PermissionCode,
  RoleCode,
} from '../types';

interface AuthContextValue {
  user: CurrentUser | null;
  isLoading: boolean;
  isAuthenticated: boolean;
  isAdmin: boolean;
  isManager: boolean;
  canAccessSettings: boolean;
  canAccessDuty: boolean;
  canAccessRecurring: boolean;
  login: (payload: LoginRequest) => Promise<CurrentUser>;
  logout: () => Promise<void>;
  refreshUser: () => Promise<CurrentUser | null>;
  changeOwnPassword: (payload: ChangeOwnPasswordRequest) => Promise<CurrentUser>;
  hasRole: (...roles: RoleCode[]) => boolean;
  hasPermission: (permission: PermissionCode) => boolean;
  hasAnyPermission: (...permissions: PermissionCode[]) => boolean;
}

const AuthContext = createContext<AuthContextValue | undefined>(undefined);

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [user, setUser] = useState<CurrentUser | null>(null);
  const [isLoading, setIsLoading] = useState(true);

  const refreshUser = useCallback(async (): Promise<CurrentUser | null> => {
    try {
      const me = await authApi.me();
      setUser(me);
      return me;
    } catch {
      setUser(null);
      return null;
    }
  }, []);

  // Первичная проверка сессии при загрузке приложения (JWT из cookie или localStorage)
  useEffect(() => {
    let active = true;
    (async () => {
      try {
        const me = await authApi.me();
        if (active) setUser(me);
      } catch {
        if (active) setUser(null);
      } finally {
        if (active) setIsLoading(false);
      }
    })();
    return () => {
      active = false;
    };
  }, []);

  // Глобальная реакция на 401 от Axios-интерцептора (например, после сброса пароля админом)
  useEffect(() => {
    const handleUnauthorized = () => {
      tokenStorage.clear();
      setUser(null);
    };
    window.addEventListener(UNAUTHORIZED_EVENT, handleUnauthorized);
    return () => window.removeEventListener(UNAUTHORIZED_EVENT, handleUnauthorized);
  }, []);

  const login = useCallback(async (payload: LoginRequest): Promise<CurrentUser> => {
    const res = await authApi.login(payload);
    setUser(res.user);
    return res.user;
  }, []);

  const logout = useCallback(async (): Promise<void> => {
    await authApi.logout();
    setUser(null);
  }, []);

  const changeOwnPassword = useCallback(
    async (payload: ChangeOwnPasswordRequest): Promise<CurrentUser> => {
      const res = await authApi.changePassword(payload);
      setUser(res.user);
      return res.user;
    },
    []
  );

  const hasRole = useCallback(
    (...roles: RoleCode[]): boolean => {
      if (!user) return false;
      return roles.includes(user.role.code);
    },
    [user]
  );

  const hasPermission = useCallback(
    (permission: PermissionCode): boolean => {
      if (!user || !user.is_active) return false;
      if (user.role.code === 'admin') return true;
      return user.effective_permissions.includes(permission);
    },
    [user]
  );

  const hasAnyPermission = useCallback(
    (...permissions: PermissionCode[]): boolean => {
      return permissions.some((perm) => hasPermission(perm));
    },
    [hasPermission]
  );

  const isAdmin = user?.role.code === 'admin';
  const isManager = user?.role.code === 'manager';

  // Раздел «Настройки / Админка» виден Администратору, Руководителю
  // или пользователю с индивидуальным правом управления колонками канбана
  const canAccessSettings = Boolean(
    isAdmin || isManager || hasPermission('kanban:manage_columns')
  );
  const canAccessDuty = Boolean(isAdmin || isManager || user?.is_duty_eligible);
  const canAccessRecurring = Boolean(isAdmin || hasPermission('recurring:manage'));

  const value = useMemo(
    () => ({
      user,
      isLoading,
      isAuthenticated: Boolean(user),
      isAdmin,
      isManager,
      canAccessSettings,
      canAccessDuty,
      canAccessRecurring,
      login,
      logout,
      refreshUser,
      changeOwnPassword,
      hasRole,
      hasPermission,
      hasAnyPermission,
    }),
    [
      user,
      isLoading,
      isAdmin,
      isManager,
      canAccessSettings,
      canAccessDuty,
      canAccessRecurring,
      login,
      logout,
      refreshUser,
      changeOwnPassword,
      hasRole,
      hasPermission,
      hasAnyPermission,
    ]
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
};

export function useAuth(): AuthContextValue {
  const ctx = useContext(AuthContext);
  if (!ctx) {
    throw new Error('useAuth должен использоваться внутри AuthProvider');
  }
  return ctx;
}
