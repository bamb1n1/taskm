import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { settingsApi, type AppModulesFlags } from '../api/endpoints';

const DEFAULT_TITLE = 'Таск-менеджер';

interface BrandingContextValue {
  appTitle: string;
  dutyModuleEnabled: boolean;
  kbModuleEnabled: boolean;
  contactsModuleEnabled: boolean;
  allowDbReset: boolean;
  refreshBranding: () => Promise<void>;
  updateAppTitle: (nextTitle: string) => Promise<string>;
  updateModules: (payload: Partial<AppModulesFlags>) => Promise<AppModulesFlags>;
}

const BrandingContext = createContext<BrandingContextValue | undefined>(undefined);

export const BrandingProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [appTitle, setAppTitle] = useState<string>(DEFAULT_TITLE);
  const [dutyModuleEnabled, setDutyModuleEnabled] = useState<boolean>(true);
  const [kbModuleEnabled, setKbModuleEnabled] = useState<boolean>(true);
  const [contactsModuleEnabled, setContactsModuleEnabled] = useState<boolean>(true);
  const [allowDbReset, setAllowDbReset] = useState<boolean>(false);

  const applyFlags = (data: Partial<AppModulesFlags>) => {
    if (typeof data.duty_module_enabled === 'boolean') setDutyModuleEnabled(data.duty_module_enabled);
    if (typeof data.kb_module_enabled === 'boolean') setKbModuleEnabled(data.kb_module_enabled);
    if (typeof data.contacts_module_enabled === 'boolean') setContactsModuleEnabled(data.contacts_module_enabled);
  };

  const refreshBranding = useCallback(async () => {
    try {
      const data = await settingsApi.getBranding();
      if (data.app_title && data.app_title.trim()) setAppTitle(data.app_title.trim());
      if (typeof data.allow_db_reset === 'boolean') setAllowDbReset(data.allow_db_reset);
      applyFlags(data);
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
    applyFlags(data);
    return data.app_title;
  }, []);

  const updateModules = useCallback(async (payload: Partial<AppModulesFlags>): Promise<AppModulesFlags> => {
    const data = await settingsApi.updateModules(payload);
    applyFlags(data);
    return data;
  }, []);

  const value = useMemo(
    () => ({
      appTitle,
      dutyModuleEnabled,
      kbModuleEnabled,
      contactsModuleEnabled,
      allowDbReset,
      refreshBranding,
      updateAppTitle,
      updateModules,
    }),
    [appTitle, dutyModuleEnabled, kbModuleEnabled, contactsModuleEnabled, allowDbReset, refreshBranding, updateAppTitle, updateModules]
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
