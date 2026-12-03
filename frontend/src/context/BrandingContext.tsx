import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { settingsApi } from '../api/endpoints';

const DEFAULT_TITLE = 'Таск-менеджер';

interface BrandingContextValue {
  appTitle: string;
  dutyModuleEnabled: boolean;
  refreshBranding: () => Promise<void>;
  updateAppTitle: (nextTitle: string) => Promise<string>;
  updateDutyModuleEnabled: (enabled: boolean) => Promise<boolean>;
}

const BrandingContext = createContext<BrandingContextValue | undefined>(undefined);

export const BrandingProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [appTitle, setAppTitle] = useState<string>(DEFAULT_TITLE);
  const [dutyModuleEnabled, setDutyModuleEnabled] = useState<boolean>(true);

  const refreshBranding = useCallback(async () => {
    try {
      const data = await settingsApi.getBranding();
      if (data.app_title && data.app_title.trim()) {
        setAppTitle(data.app_title.trim());
      }
      if (typeof data.duty_module_enabled === 'boolean') {
        setDutyModuleEnabled(data.duty_module_enabled);
      }
    } catch {
      // Оставляем значения по умолчанию при недоступности API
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
    setDutyModuleEnabled(data.duty_module_enabled);
    return data.app_title;
  }, []);

  const updateDutyModuleEnabled = useCallback(async (enabled: boolean): Promise<boolean> => {
    const data = await settingsApi.updateModules(enabled);
    setDutyModuleEnabled(data.duty_module_enabled);
    return data.duty_module_enabled;
  }, []);

  const value = useMemo(
    () => ({
      appTitle,
      dutyModuleEnabled,
      refreshBranding,
      updateAppTitle,
      updateDutyModuleEnabled,
    }),
    [appTitle, dutyModuleEnabled, refreshBranding, updateAppTitle, updateDutyModuleEnabled]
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
