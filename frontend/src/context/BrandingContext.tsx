import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { settingsApi } from '../api/endpoints';

const DEFAULT_TITLE = 'Таск-менеджер';

interface BrandingContextValue {
  appTitle: string;
  refreshBranding: () => Promise<void>;
  updateAppTitle: (nextTitle: string) => Promise<string>;
}

const BrandingContext = createContext<BrandingContextValue | undefined>(undefined);

export const BrandingProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [appTitle, setAppTitle] = useState<string>(DEFAULT_TITLE);

  const refreshBranding = useCallback(async () => {
    try {
      const data = await settingsApi.getBranding();
      if (data.app_title && data.app_title.trim()) {
        setAppTitle(data.app_title.trim());
      }
    } catch {
      // Оставляем значение по умолчанию при недоступности API
    }
  }, []);

  useEffect(() => {
    refreshBranding();
  }, [refreshBranding]);

  useEffect(() => {
    document.title = appTitle;
  }, [appTitle]);

  const updateAppTitle = useCallback(async (nextTitle: string): Promise<string> => {
    const data = await settingsApi.updateBranding(nextTitle);
    setAppTitle(data.app_title);
    return data.app_title;
  }, []);

  const value = useMemo(
    () => ({ appTitle, refreshBranding, updateAppTitle }),
    [appTitle, refreshBranding, updateAppTitle]
  );

  return <BrandingContext.Provider value={value}>{children}</BrandingContext.Provider>;
};

export function useBranding(): BrandingContextValue {
  const ctx = useContext(BrandingContext);
  if (!ctx) {
    throw new Error('useBranding должен использоваться внутри BrandingProvider');
  }
  return ctx;
}
