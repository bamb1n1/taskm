import React, { useState } from 'react';
import { Check, MessageSquare, Pencil, Send, Trash2, X } from 'lucide-react';
import type { Comment } from '../../types';
import { getInitials } from '../../utils/taskHelpers';

interface CommentsSectionProps {
  comments: Comment[];
  currentUserId: number;
  isAdmin: boolean;
  busy?: boolean;
  onAddComment: (body: string) => Promise<boolean | void>;
  onUpdateComment: (commentId: number, body: string) => Promise<boolean | void>;
  onDeleteComment: (commentId: number) => Promise<void>;
}

function formatCommentTime(isoString: string): string {
  const date = new Date(isoString);
  if (Number.isNaN(date.getTime())) return isoString;
  return date.toLocaleString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export const CommentsSection: React.FC<CommentsSectionProps> = ({
  comments,
  currentUserId,
  isAdmin,
  busy = false,
  onAddComment,
  onUpdateComment,
  onDeleteComment,
}) => {
  const [newBody, setNewBody] = useState('');
  const [editingId, setEditingId] = useState<number | null>(null);
  const [editBody, setEditBody] = useState('');

  const submitNewComment = async () => {
    const trimmed = newBody.trim();
    if (!trimmed || busy) return;
    const ok = await onAddComment(trimmed);
    if (ok !== false) {
      setNewBody('');
    }
  };

  const handleSubmitNew = async (e: React.FormEvent) => {
    e.preventDefault();
    e.stopPropagation();
    await submitNewComment();
  };

  const handleKeyDownNew = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if ((e.ctrlKey || e.metaKey) && e.key === 'Enter' && newBody.trim()) {
      e.preventDefault();
      e.stopPropagation();
      void submitNewComment();
    }
  };

  const startEdit = (comment: Comment) => {
    setEditingId(comment.id);
    setEditBody(comment.body);
  };

  const handleSaveEdit = async (commentId: number) => {
    const trimmed = editBody.trim();
    if (!trimmed || busy) return;
    const ok = await onUpdateComment(commentId, trimmed);
    if (ok !== false) {
      setEditingId(null);
      setEditBody('');
    }
  };

  return (
    <section className="rounded-2xl border border-neutral-200/80 bg-white p-5 dark:border-neutral-800 dark:bg-surface-dark">
      <h3 className="mb-3 flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
        <MessageSquare className="h-4 w-4 text-neutral-500 dark:text-neutral-400" />
        Комментарии
        <span className="rounded-md bg-neutral-100 px-2 py-0.5 text-xs font-semibold tabular-nums text-neutral-600 dark:bg-neutral-800 dark:text-neutral-300">
          {comments.length}
        </span>
      </h3>

      {/* Лента сообщений */}
      <div className="mb-4 space-y-3">
        {comments.length === 0 ? (
          <p className="py-3 text-center text-xs text-neutral-400 dark:text-neutral-500">
            Комментариев пока нет. Напишите первый комментарий ниже.
          </p>
        ) : (
          comments.map((comment) => {
            const canEdit = comment.author.id === currentUserId;
            const canDelete = isAdmin || comment.author.id === currentUserId;
            const isEditing = editingId === comment.id;
            return (
              <div
                key={comment.id}
                className="rounded-xl border border-neutral-200/80 bg-neutral-50/70 p-3.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="mb-2 flex items-center justify-between gap-3">
                  <div className="flex items-center gap-2.5">
                    <div className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-[11px] font-semibold text-white dark:bg-neutral-200 dark:text-neutral-900">
                      {getInitials(comment.author.full_name)}
                    </div>
                    <div>
                      <span className="text-xs font-semibold text-neutral-900 dark:text-white">
                        {comment.author.full_name}
                      </span>
                      <span className="ml-2 text-[11px] text-neutral-400 dark:text-neutral-500">
                        {formatCommentTime(comment.created_at)}
                        {comment.is_edited ? ' (изменён)' : ''}
                      </span>
                    </div>
                  </div>
                  {(canEdit || canDelete) && !isEditing && (
                    <div className="flex items-center gap-1">
                      {canEdit && (
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => startEdit(comment)}
                          title="Редактировать"
                          className="flex h-7 w-7 items-center justify-center rounded-lg text-neutral-400 hover:bg-neutral-200/70 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
                        >
                          <Pencil className="h-3.5 w-3.5" />
                        </button>
                      )}
                      {canDelete && (
                        <button
                          type="button"
                          disabled={busy}
                          onClick={() => onDeleteComment(comment.id)}
                          title="Удалить"
                          className="flex h-7 w-7 items-center justify-center rounded-lg text-neutral-400 hover:bg-red-50 hover:text-red-600 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                        >
                          <Trash2 className="h-3.5 w-3.5" />
                        </button>
                      )}
                    </div>
                  )}
                </div>
                {isEditing ? (
                  <div className="space-y-2">
                    <textarea
                      value={editBody}
                      onChange={(e) => setEditBody(e.target.value)}
                      rows={3}
                      disabled={busy}
                      className="w-full rounded-xl border border-neutral-300 bg-white px-3 py-2 text-sm text-neutral-900 focus:border-accent focus:outline-none dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100"
                    />
                    <div className="flex justify-end gap-2">
                      <button
                        type="button"
                        onClick={() => setEditingId(null)}
                        className="btn-secondary h-9 px-3 text-xs"
                      >
                        <X className="h-3.5 w-3.5" />
                        Отмена
                      </button>
                      <button
                        type="button"
                        disabled={busy || !editBody.trim()}
                        onClick={() => handleSaveEdit(comment.id)}
                        className="btn-primary h-9 px-3.5 text-xs"
                      >
                        <Check className="h-3.5 w-3.5" />
                        Сохранить
                      </button>
                    </div>
                  </div>
                ) : (
                  <p className="whitespace-pre-wrap text-sm leading-relaxed text-neutral-800 dark:text-neutral-200">
                    {comment.body}
                  </p>
                )}
              </div>
            );
          })
        )}
      </div>

      {/* Форма нового комментария */}
      <form onSubmit={handleSubmitNew} className="space-y-2.5">
        <textarea
          value={newBody}
          onChange={(e) => setNewBody(e.target.value)}
          onKeyDown={handleKeyDownNew}
          rows={3}
          disabled={busy}
          placeholder="Напишите комментарий... (Ctrl+Enter для отправки)"
          className="w-full resize-none rounded-xl border border-neutral-200 bg-white px-3.5 py-2.5 text-sm text-neutral-900 placeholder:text-neutral-400 focus:border-accent focus:outline-none focus:ring-2 focus:ring-accent/20 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-100 dark:placeholder:text-neutral-500"
        />
        <div className="flex justify-end">
          <button type="submit" disabled={busy || !newBody.trim()} className="btn-primary h-10 px-5">
            <Send className="h-4 w-4" />
            <span>Отправить</span>
          </button>
        </div>
      </form>
    </section>
  );
};
