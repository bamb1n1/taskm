import React, { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { BookOpen, CheckSquare, Phone, Search, Shield, X } from 'lucide-react';
import { searchApi, type GlobalSearchResponse } from '../../api/endpoints';

interface GlobalSearchModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSelectTask: (taskId: number) => void;
}

export const GlobalSearchModal: React.FC<GlobalSearchModalProps> = ({
  isOpen,
  onClose,
  onSelectTask,
}) => {
  const navigate = useNavigate();
  const [query, setQuery] = useState('');
  const [loading, setLoading] = useState(false);
  const [results, setResults] = useState<GlobalSearchResponse | null>(null);

  useEffect(() => {
    if (!isOpen) {
      setQuery('');
      setResults(null);
      return;
    }
    const handleEsc = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', handleEsc);
    return () => window.removeEventListener('keydown', handleEsc);
  }, [isOpen, onClose]);

  useEffect(() => {
    if (!isOpen) return;
    const q = query.trim();
    if (q.length < 2) {
      setResults(null);
      setLoading(false);
      return;
    }
    const timer = window.setTimeout(async () => {
      setLoading(true);
      try {
        const data = await searchApi.search(q);
        setResults(data);
      } catch {
        setResults({ tasks: [], duty_handovers: [], kb_pages: [], contacts: [] });
      } finally {
        setLoading(false);
      }
    }, 250);
    return () => window.clearTimeout(timer);
  }, [query, isOpen]);

  if (!isOpen) return null;

  const totalHits =
    (results?.tasks.length ?? 0) +
    (results?.duty_handovers?.length ?? 0) +
    (results?.kb_pages.length ?? 0) +
    (results?.contacts.length ?? 0);

  return (
    <div
      className="fixed inset-0 z-50 flex items-start justify-center bg-black/45 p-6 pt-20 backdrop-blur-sm"
      onClick={onClose}
    >
      <div
        onClick={(e) => e.stopPropagation()}
        className="w-full max-w-2xl overflow-hidden rounded-2xl border border-neutral-200 bg-white shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
      >
        <div className="flex items-center gap-3 border-b border-neutral-200/80 px-4 py-3.5 dark:border-neutral-800">
          <Search className="h-5 w-5 shrink-0 text-neutral-400" />
          <input
            type="text"
            autoFocus
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Поиск по задачам, карточкам дежурств, базе знаний и контактам..."
            className="w-full bg-transparent text-sm text-neutral-900 placeholder-neutral-400 outline-none dark:text-white"
          />
          <button
            type="button"
            onClick={onClose}
            className="flex h-8 w-8 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="max-h-[65vh] overflow-y-auto p-4">
          {query.trim().length < 2 ? (
            <p className="py-10 text-center text-sm text-neutral-400">
              Введите минимум 2 символа для поиска по системе
            </p>
          ) : loading ? (
            <p className="py-10 text-center text-sm text-neutral-400">Поиск...</p>
          ) : !results || totalHits === 0 ? (
            <p className="py-10 text-center text-sm text-neutral-400">Ничего не найдено</p>
          ) : (
            <div className="space-y-5">
              {results.tasks.length > 0 && (
                <div>
                  <div className="mb-2 flex items-center gap-1.5 px-1 text-xs font-semibold uppercase tracking-wide text-neutral-500">
                    <CheckSquare className="h-3.5 w-3.5" />
                    <span>Задачи ({results.tasks.length})</span>
                  </div>
                  <div className="space-y-1">
                    {results.tasks.map((t) => (
                      <button
                        key={t.id}
                        type="button"
                        onClick={() => {
                          onClose();
                          onSelectTask(t.id);
                        }}
                        className="flex w-full items-center justify-between gap-3 rounded-xl px-3 py-2.5 text-left transition-colors hover:bg-neutral-100 dark:hover:bg-neutral-800/80"
                      >
                        <div className="min-w-0">
                          <div className="truncate text-sm font-medium text-neutral-900 dark:text-white">
                            #{t.id} {t.title}
                          </div>
                          <div className="text-xs text-neutral-500 dark:text-neutral-400">
                            {t.assignee_name || 'Без исполнителя'}
                            {t.deadline ? ` • Дедлайн: ${t.deadline}` : ''}
                          </div>
                        </div>
                        <span
                          className="shrink-0 rounded-lg px-2 py-0.5 text-xs font-medium text-white"
                          style={{ backgroundColor: t.status_color || '#64748B' }}
                        >
                          {t.status_name}
                        </span>
                      </button>
                    ))}
                  </div>
                </div>
              )}

              {(results.duty_handovers?.length ?? 0) > 0 && (
                <div>
                  <div className="mb-2 flex items-center gap-1.5 px-1 text-xs font-semibold uppercase tracking-wide text-neutral-500">
                    <Shield className="h-3.5 w-3.5" />
                    <span>Карточки дежурств ({results.duty_handovers.length})</span>
                  </div>
                  <div className="space-y-1">
                    {results.duty_handovers.map((h) => (
                      <button
                        key={h.id}
                        type="button"
                        onClick={() => {
                          onClose();
                          navigate(`/duty?handover=${h.id}`);
                        }}
                        className="flex w-full items-start justify-between gap-3 rounded-xl px-3 py-2.5 text-left transition-colors hover:bg-neutral-100 dark:hover:bg-neutral-800/80"
                      >
                        <div className="min-w-0">
                          <div className="truncate text-sm font-medium text-neutral-900 dark:text-white">
                            {h.title}
                          </div>
                          <div className="mt-0.5 line-clamp-1 text-xs text-neutral-500 dark:text-neutral-400">
                            {h.snippet}
                          </div>
                        </div>
                        <span className="shrink-0 rounded-lg bg-indigo-50 px-2 py-0.5 text-xs font-medium text-indigo-700 dark:bg-indigo-950/70 dark:text-indigo-300">
                          {h.status_label}
                        </span>
                      </button>
                    ))}
                  </div>
                </div>
              )}

              {results.kb_pages.length > 0 && (
                <div>
                  <div className="mb-2 flex items-center gap-1.5 px-1 text-xs font-semibold uppercase tracking-wide text-neutral-500">
                    <BookOpen className="h-3.5 w-3.5" />
                    <span>База знаний ({results.kb_pages.length})</span>
                  </div>
                  <div className="space-y-1">
                    {results.kb_pages.map((p) => (
                      <button
                        key={p.id}
                        type="button"
                        onClick={() => {
                          onClose();
                          navigate(`/knowledge/${p.id}`);
                        }}
                        className="block w-full rounded-xl px-3 py-2.5 text-left transition-colors hover:bg-neutral-100 dark:hover:bg-neutral-800/80"
                      >
                        <div className="truncate text-sm font-medium text-neutral-900 dark:text-white">
                          {p.title}
                        </div>
                        {p.snippet && (
                          <div className="mt-0.5 line-clamp-1 text-xs text-neutral-500 dark:text-neutral-400">
                            {p.snippet}
                          </div>
                        )}
                      </button>
                    ))}
                  </div>
                </div>
              )}

              {results.contacts.length > 0 && (
                <div>
                  <div className="mb-2 flex items-center gap-1.5 px-1 text-xs font-semibold uppercase tracking-wide text-neutral-500">
                    <Phone className="h-3.5 w-3.5" />
                    <span>Контакты ({results.contacts.length})</span>
                  </div>
                  <div className="space-y-1">
                    {results.contacts.map((c) => (
                      <button
                        key={c.id}
                        type="button"
                        onClick={() => {
                          onClose();
                          navigate('/contacts');
                        }}
                        className="flex w-full items-center justify-between gap-3 rounded-xl px-3 py-2.5 text-left transition-colors hover:bg-neutral-100 dark:hover:bg-neutral-800/80"
                      >
                        <div className="min-w-0">
                          <div className="truncate text-sm font-medium text-neutral-900 dark:text-white">
                            {c.full_name}
                          </div>
                          <div className="truncate text-xs text-neutral-500 dark:text-neutral-400">
                            {[c.organization, c.department].filter(Boolean).join(' • ') || 'Контакт'}
                          </div>
                        </div>
                        <span className="shrink-0 text-xs font-medium text-neutral-700 dark:text-neutral-300">
                          {c.phones[0] || ''}
                        </span>
                      </button>
                    ))}
                  </div>
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
};
