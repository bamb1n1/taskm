import React, { useRef, useState } from 'react';
import { AlertCircle, Download, FileText, Paperclip, Trash2, Upload } from 'lucide-react';
import type { Attachment } from '../../types';

interface AttachmentsSectionProps {
  isCreateMode: boolean;
  attachments: Attachment[];
  pendingFiles: File[];
  currentUserId: number;
  canUpload?: boolean;
  canDeleteAny: boolean;
  busy?: boolean;
  onUploadFile: (file: File) => Promise<void> | void;
  onDownloadFile: (attachment: Attachment) => Promise<void> | void;
  onDeleteAttachment: (attachmentId: number) => Promise<void> | void;
  onRemovePendingFile: (index: number) => void;
}

const BLOCKED_IMAGE_EXTENSIONS = [
  '.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg', '.ico',
  '.tiff', '.tif', '.heic', '.avif',
];

function isImageFile(file: File): boolean {
  if (file.type.toLowerCase().startsWith('image/')) {
    return true;
  }
  const lowerName = file.name.toLowerCase();
  return BLOCKED_IMAGE_EXTENSIONS.some((ext) => lowerName.endsWith(ext));
}

function formatFileSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} Б`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} КБ`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} МБ`;
}

export const AttachmentsSection: React.FC<AttachmentsSectionProps> = ({
  isCreateMode,
  attachments,
  pendingFiles,
  currentUserId,
  canUpload = true,
  canDeleteAny,
  busy = false,
  onUploadFile,
  onDownloadFile,
  onDeleteAttachment,
  onRemovePendingFile,
}) => {
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [localError, setLocalError] = useState<string | null>(null);

  const handleFileSelected = async (e: React.ChangeEvent<HTMLInputElement>) => {
    setLocalError(null);
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    // Строгий запрет загрузки изображений (галерея/превью не используются)
    if (isImageFile(file)) {
      setLocalError(
        'Загрузка изображений отключена. Прикрепляйте документы, таблицы, PDF, архивы и текстовые файлы.'
      );
      return;
    }
    await onUploadFile(file);
  };

  return (
    <section className="rounded-2xl border border-neutral-200/80 bg-white p-5 dark:border-neutral-800 dark:bg-surface-dark">
      <div className="mb-3 flex items-center justify-between gap-3">
        <h3 className="flex items-center gap-2 text-sm font-semibold text-neutral-900 dark:text-white">
          <Paperclip className="h-4 w-4 text-neutral-500 dark:text-neutral-400" />
          Файлы и документы
          <span className="rounded-md bg-neutral-100 px-2 py-0.5 text-xs font-semibold tabular-nums text-neutral-600 dark:bg-neutral-800 dark:text-neutral-300">
            {isCreateMode ? pendingFiles.length : attachments.length}
          </span>
        </h3>
        <input
          ref={fileInputRef}
          type="file"
          onChange={handleFileSelected}
          accept=".pdf,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.txt,.csv,.md,.zip,.rar,.7z,.json,.xml,.log"
          className="hidden"
        />
        {canUpload && (
          <button
            type="button"
            disabled={busy}
            onClick={() => fileInputRef.current?.click()}
            className="btn-secondary h-10 px-4"
          >
            <Upload className="h-4 w-4" />
            <span>Прикрепить файл</span>
          </button>
        )}
      </div>

      {localError && (
        <div className="mb-3 flex items-start gap-2 rounded-xl border border-red-200 bg-red-50 px-3.5 py-2.5 text-xs text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
          <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{localError}</span>
        </div>
      )}

      {/* Список файлов (строго без предпросмотра изображений) */}
      {isCreateMode ? (
        pendingFiles.length === 0 ? (
          <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">
            Прикреплённые файлы будут автоматически загружены после создания задачи.
          </p>
        ) : (
          <div className="space-y-2">
            {pendingFiles.map((file, idx) => (
              <div
                key={`${file.name}-${idx}`}
                className="flex items-center justify-between gap-3 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="flex min-w-0 items-center gap-3">
                  <FileText className="h-4 w-4 shrink-0 text-neutral-500 dark:text-neutral-400" />
                  <div className="min-w-0">
                    <div className="truncate text-sm font-medium text-neutral-800 dark:text-neutral-100">
                      {file.name}
                    </div>
                    <div className="text-xs text-neutral-500 dark:text-neutral-400">
                      {formatFileSize(file.size)} • Ожидает сохранения задачи
                    </div>
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => onRemovePendingFile(idx)}
                  aria-label="Убрать файл"
                  className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-neutral-400 hover:bg-red-50 hover:text-red-600 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                >
                  <Trash2 className="h-4 w-4" />
                </button>
              </div>
            ))}
          </div>
        )
      ) : attachments.length === 0 ? (
        <p className="py-2 text-xs text-neutral-400 dark:text-neutral-500">
          К задаче пока не прикреплено ни одного файла.
        </p>
      ) : (
        <div className="space-y-2">
          {attachments.map((att) => {
            const canDelete = canDeleteAny || att.uploaded_by.id === currentUserId;
            return (
              <div
                key={att.id}
                className="flex items-center justify-between gap-3 rounded-xl border border-neutral-200/80 bg-neutral-50/60 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-dark"
              >
                <div className="flex min-w-0 items-center gap-3">
                  <FileText className="h-4 w-4 shrink-0 text-neutral-500 dark:text-neutral-400" />
                  <div className="min-w-0">
                    <div
                      className="truncate text-sm font-medium text-neutral-900 dark:text-neutral-100"
                      title={att.original_filename}
                    >
                      {att.original_filename}
                    </div>
                    <div className="text-xs text-neutral-500 dark:text-neutral-400">
                      {formatFileSize(att.file_size_bytes)} • {att.uploaded_by.full_name} •{' '}
                      {new Date(att.created_at).toLocaleDateString('ru-RU')}
                    </div>
                  </div>
                </div>
                <div className="flex shrink-0 items-center gap-1.5">
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => onDownloadFile(att)}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <Download className="h-3.5 w-3.5" />
                    <span>Скачать</span>
                  </button>
                  {canDelete && (
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => onDeleteAttachment(att.id)}
                      aria-label="Удалить файл"
                      title="Удалить файл"
                      className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-400 hover:border-red-200 hover:bg-red-50 hover:text-red-600 disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:hover:border-red-900 dark:hover:bg-red-950/40 dark:hover:text-red-400"
                    >
                      <Trash2 className="h-4 w-4" />
                    </button>
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
};
