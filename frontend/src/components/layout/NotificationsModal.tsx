import React, { useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { Bell, CheckCheck, X } from 'lucide-react';
import type { NotificationItem } from '../../api/endpoints';

interface NotificationsModalProps {
  isOpen: boolean;
  items: NotificationItem[];
  onClose: () => void;
  onMarkRead: (id: number) => void;
  onMarkAllRead: () => void;
  onSelectTask: (taskId: number) => void;
}

function formatTs(iso: string): string {
  const norm = iso.endsWith('Z') || iso.includes('+') ? iso : `${iso}Z`;
  const d = new Date(norm);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export const NotificationsModal: React.FC<NotificationsModalProps> = ({
  isOpen,
  items,
  onClose,
  onMarkRead,
  onMarkAllRead,
  onSelectTask,
}) => {
  const navigate = useNavigate();

  useEffect(() => {
    if (!isOpen) return;
    const handleEsc = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', handleEsc);
    return () => window.removeEventListener('keydown', handleEsc);
  }, [isOpen, onClose]);

  if (!isOpen) return null;

  const unreadExists = items.some((i) => !i.is_read);

  return (
    <div
      className="fixed inset-0 z-50 flex items-start justify-center bg-black/45 p-6 pt-16 backdrop-blur-sm"
      onClick={onClose}
    >
      <div
        onClick={(e) => e.stopPropagation()}
        className="w-full max-w-xl overflow-hidden rounded-2xl border border-neutral-200 bg-white shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
      >
        <div className="flex items-center justify-between border-b border-neutral-200/80 px-5 py-4 dark:border-neutral-800">
          <div className="flex items-center gap-2.5">
            <Bell className="h-5 w-5 text-accent dark:text-accent-dark" />
            <h3 className="text-base font-semibold text-neutral-900 dark:text-white">
              Уведомления
            </h3>
          </div>
          <div className="flex items-center gap-2">
            {unreadExists && (
              <button
                type="button"
                onClick={onMarkAllRead}
                className="btn-secondary h-9 px-3 text-xs"
              >
                <CheckCheck className="h-3.5 w-3.5" />
                <span>Прочитать все</span>
              </button>
            )}
            <button
              type="button"
              onClick={onClose}
              className="flex h-8 w-8 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>

        <div className="max-h-[65vh] divide-y divide-neutral-100 overflow-y-auto dark:divide-neutral-800">
          {items.length === 0 ? (
            <div className="py-12 text-center text-sm text-neutral-400">
              Новых уведомлений нет
            </div>
          ) : (
            items.map((item) => (
              <button
                key={item.id}
                type="button"
                onClick={() => {
                  if (!item.is_read) onMarkRead(item.id);
                  onClose();
                  if (item.entity_type === 'task' && item.entity_id) {
                    onSelectTask(item.entity_id);
                  } else if (item.entity_type === 'duty') {
                    navigate(item.entity_id ? `/duty?handover=${item.entity_id}` : '/duty');
                  }
                }}
                className={[
                  'block w-full px-5 py-3.5 text-left transition-colors hover:bg-neutral-50 dark:hover:bg-neutral-800/50',
                  !item.is_read ? 'bg-accent/5 dark:bg-accent-dark/10' : '',
                ].join(' ')}
              >
                <div className="flex items-start justify-between gap-3">
                  <div className="flex items-center gap-2">
                    {!item.is_read && (
                      <span className="h-2 w-2 shrink-0 rounded-full bg-accent dark:bg-accent-dark" />
                    )}
                    <span className="text-sm font-semibold text-neutral-900 dark:text-white">
                      {item.title}
                    </span>
                  </div>
                  <span className="shrink-0 text-[11px] tabular-nums text-neutral-400">
                    {formatTs(item.created_at)}
                  </span>
                </div>
                {item.message && (
                  <p className="mt-1 line-clamp-2 text-xs text-neutral-600 dark:text-neutral-300">
                    {item.message}
                  </p>
                )}
              </button>
            ))
          )}
        </div>
      </div>
    </div>
  );
};
