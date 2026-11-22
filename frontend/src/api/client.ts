import axios, { AxiosError, InternalAxiosRequestConfig } from 'axios';

export const ACCESS_TOKEN_STORAGE_KEY = 'tm_access_token';
export const UNAUTHORIZED_EVENT = 'tm:auth:unauthorized';

const API_BASE_URL =
  import.meta.env.VITE_API_BASE_URL?.replace(/\/+$/, '') || '/api/v1';

export const tokenStorage = {
  get(): string | null {
    try {
      return localStorage.getItem(ACCESS_TOKEN_STORAGE_KEY);
    } catch {
      return null;
    }
  },
  set(token: string): void {
    try {
      localStorage.setItem(ACCESS_TOKEN_STORAGE_KEY, token);
    } catch {
      // Игнорируем ограничения storage; HTTP-only cookie продолжит работать
    }
  },
  clear(): void {
    try {
      localStorage.removeItem(ACCESS_TOKEN_STORAGE_KEY);
    } catch {
      // no-op
    }
  },
};

export const apiClient = axios.create({
  baseURL: API_BASE_URL,
  withCredentials: true, // Передача HTTP-only cookie tm_access_token
  timeout: 30000,
  paramsSerializer: {
    // FastAPI ожидает повторяющиеся параметры: ?tag_ids=1&tag_ids=2
    indexes: null,
  },
});

// Интерцептор запросов: добавляем Authorization: Bearer, если токен сохранен
apiClient.interceptors.request.use(
  (config: InternalAxiosRequestConfig) => {
    const token = tokenStorage.get();
    if (token && !config.headers.Authorization) {
      config.headers.Authorization = `Bearer ${token}`;
    }
    return config;
  },
  (error) => Promise.reject(error)
);

// Интерцептор ответов: централизованная обработка 401 (отзыв/истечение JWT)
apiClient.interceptors.response.use(
  (response) => response,
  (error: AxiosError<{ detail?: string | Array<{ msg: string }> }>) => {
    const status = error.response?.status;
    const requestUrl = error.config?.url ?? '';
    if (status === 401 && !requestUrl.includes('/auth/login')) {
      tokenStorage.clear();
      window.dispatchEvent(new CustomEvent(UNAUTHORIZED_EVENT));
    }
    return Promise.reject(error);
  }
);

/**
 * Извлекает понятное пользователю сообщение об ошибке из ответа FastAPI.
 */
export function extractApiErrorMessage(
  error: unknown,
  fallback = 'Произошла ошибка при обращении к серверу.'
): string {
  if (axios.isAxiosError(error)) {
    const detail = error.response?.data?.detail;
    if (typeof detail === 'string' && detail.trim()) {
      return detail;
    }
    if (Array.isArray(detail) && detail.length > 0) {
      return detail.map((item) => item.msg).join('; ');
    }
    if (error.code === 'ERR_NETWORK') {
      return 'Нет соединения с сервером. Проверьте доступность локальной сети.';
    }
  }
  if (error instanceof Error && error.message) {
    return error.message;
  }
  return fallback;
}
