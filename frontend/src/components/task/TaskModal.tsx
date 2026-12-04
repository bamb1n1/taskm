import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  AlertCircle,
  Calendar,
  Check,
  Clock,
  Lock,
  Repeat,
  RotateCcw,
  Save,
  Tag as TagIcon,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../../api/client';
import { kanbanApi, tagsApi, taskTypesApi, tasksApi, usersApi } from '../../api/endpoints';
import { useAuth } from '../../context/AuthContext';
import { useBranding } from '../../context/BrandingContext';
import type {
  Attachment,
  Column,
  Subtask,
  Tag,
  TaskDetail,
  TaskPriority,
  TaskType,
  UserShort,
} from '../../types';
import { PRIORITY_OPTIONS, formatTaskStartDate } from '../../utils/taskHelpers';
import { AttachmentsSection } from './AttachmentsSection';
import { ChecklistSection, type LocalChecklistDraft } from './ChecklistSection';
import { CommentsSection } from './CommentsSection';
import { MarkdownEditor, stripHtmlToText } from './MarkdownEditor';

export interface TaskModalProps {
  isOpen: boolean;
  /** null — создание новой задачи; number — просмотр/редактирование существующей */
  taskId: number | null;
  /** Предвыбранная колонка при создании задачи с канбан-доски */
  defaultStatusId?: number;
  onClose: () => void;
  /** Вызывается после создания/изменения/удаления задачи для обновления списков и доски */
  onSaved: () => void;
}

function getTodayIsoDate(): string {
  const now = new Date();
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, '0');
  const d = String(now.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export const TaskModal: React.FC<TaskModalProps> = ({
  isOpen,
  taskId,
  defaultStatusId,
  onClose,
  onSaved,
}) => {
  const { user, isAdmin, isManager, hasPermission } = useAuth();
  const { dutyModuleEnabled } = useBranding();
  const isCreateMode = taskId === null;

  // Права текущего пользователя
  const canEditFields = isCreateMode ? hasPermission('task:create') : hasPermission('task:edit');
  const canAssignOthers = isAdmin || isManager;
  const canCloseTask = hasPermission('task:close');
  const canReopenTask = hasPermission('task:reopen');
  const canDeleteTask = !isCreateMode && hasPermission('task:delete');

  // Справочники
  const [users, setUsers] = useState<UserShort[]>([]);
  const [taskTypes, setTaskTypes] = useState<TaskType[]>([]);
  const [columns, setColumns] = useState<Column[]>([]);
  const [tags, setTags] = useState<Tag[]>([]);

  // Данные существующей задачи
  const [task, setTask] = useState<TaskDetail | null>(null);

  // Поля формы
  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [authorId, setAuthorId] = useState<number>(user?.id ?? 0);
  const [assigneeId, setAssigneeId] = useState<number>(user?.id ?? 0);
  const [isDutyTask, setIsDutyTask] = useState<boolean>(false);
  const [priority, setPriority] = useState<TaskPriority>('medium');
  const [taskTypeId, setTaskTypeId] = useState<number>(0);
  const [statusId, setStatusId] = useState<number>(0);
  const [deadline, setDeadline] = useState<string>(getTodayIsoDate());
  const [selectedTagIds, setSelectedTagIds] = useState<number[]>([]);

  // Черновики чек-листа и файлов для режима создания новой задачи
  const [draftChecklist, setDraftChecklist] = useState<LocalChecklistDraft[]>([]);
  const [pendingFiles, setPendingFiles] = useState<File[]>([]);

  // Состояния UI
  const [isLoading, setIsLoading] = useState(false);
  const [isSaving, setIsSaving] = useState(false);
  const [subBusy, setSubBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [returnOpen, setReturnOpen] = useState(false);
  const [returnReason, setReturnReason] = useState('');

  // Закрытие по Escape
  useEffect(() => {
    if (!isOpen) return;
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && !isSaving) {
        onClose();
      }
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [isOpen, isSaving, onClose]);

  const applyTaskToForm = useCallback((detail: TaskDetail) => {
    setTask(detail);
    setTitle(detail.title);
    setDescription(detail.description);
    setAuthorId(detail.author.id);
    setAssigneeId(detail.assignee?.id ?? 0);
    setIsDutyTask(Boolean(detail.is_duty_task));
    setPriority(detail.priority);
    setTaskTypeId(detail.task_type.id);
    setStatusId(detail.status.id);
    setDeadline(detail.deadline);
    setSelectedTagIds(detail.tags.map((t) => t.id));
  }, []);

  // Загрузка справочников и карточки задачи при открытии
  useEffect(() => {
    if (!isOpen) return;
    let active = true;
    setIsLoading(true);
    setIsSaving(false);
    setSubBusy(false);
    setError(null);
    setDraftChecklist([]);
    setPendingFiles([]);
    setReturnOpen(false);
    setReturnReason('');
    (async () => {
      try {
        const [usersData, typesData, colsData, tagsData] = await Promise.all([
          usersApi.getDirectory(),
          taskTypesApi.list(isCreateMode),
          kanbanApi.listColumns(),
          tagsApi.list(),
        ]);
        if (!active) return;
        setUsers(usersData);
        setTaskTypes(typesData);
        setColumns(colsData);
        setTags(tagsData);

        if (taskId !== null) {
          const detail = await tasksApi.getById(taskId);
          if (!active) return;
          applyTaskToForm(detail);
        } else {
          setTask(null);
          setTitle('');
          setDescription('');
          setAuthorId(user?.id ?? usersData[0]?.id ?? 0);
          setAssigneeId(user?.id ?? usersData[0]?.id ?? 0);
          setIsDutyTask(false);
          setPriority('medium');
          setTaskTypeId(typesData[0]?.id ?? 0);
          const defaultCol =
            colsData.find((c) => c.id === defaultStatusId) ||
            colsData.find((c) => c.code === 'new') ||
            colsData[0];
          setStatusId(defaultCol?.id ?? 0);
          setDeadline(getTodayIsoDate());
          setSelectedTagIds([]);
        }
      } catch (err) {
        if (active) {
          setError(extractApiErrorMessage(err, 'Не удалось загрузить данные задачи.'));
        }
      } finally {
        if (active) setIsLoading(false);
      }
    })();
    return () => {
      active = false;
    };
  }, [isOpen, taskId, isCreateMode, defaultStatusId, user?.id, applyTaskToForm]);

  // Вычисляем блокирующие условия для статусов
  const incompleteChecklistCount = useMemo(() => {
    if (isCreateMode) return draftChecklist.length;
    if (!task) return 0;
    return task.checklist_items.filter((i) => !i.is_completed).length;
  }, [isCreateMode, draftChecklist.length, task]);

  const isCurrentlyClosed = Boolean(task?.status.is_closed);
  const isOwnTask = Boolean(
    task &&
      user &&
      task.assignee &&
      (dutyModuleEnabled && task.is_duty_task
        ? user.is_current_duty && task.assignee.id === user.id
        : task.assignee.id === user.id)
  );
  const isDutyAssigneeFixed = Boolean(
    !isCreateMode &&
      task &&
      (task.status.is_closed || task.status.code === 'in_review')
  );
  const canSelectDutyOption =
    dutyModuleEnabled && (canAssignOthers || Boolean(user?.is_current_duty));
  const isTaskAuthor = Boolean(task && user && task.author.id === user.id);
  const canChangeStatus = isCreateMode
    ? canEditFields
    : isAdmin || isManager
      ? !isCurrentlyClosed || canReopenTask
      : isOwnTask && !isCurrentlyClosed;
  const isStatusSelectLocked = !isCreateMode && !canChangeStatus;
  const canModifyChecklist = isCreateMode
    ? canEditFields
    : isAdmin || isManager || canEditFields || (isOwnTask && !isCurrentlyClosed);
  const canUploadAttachments = isCreateMode
    ? canEditFields
    : isAdmin || isManager || canEditFields || ((isOwnTask || isTaskAuthor) && !isCurrentlyClosed);

  const isStatusOptionDisabled = (col: Column): { disabled: boolean; reason?: string } => {
    // Текущий статус задачи всегда разрешён как выбранное значение
    if (task && col.id === task.status.id) {
      return { disabled: false };
    }
    if (col.is_closed && !canCloseTask) {
      return { disabled: true, reason: 'Нет права закрытия' };
    }
    if (col.requires_completed_checklist && incompleteChecklistCount > 0) {
      return { disabled: true, reason: `Не выполнено подзадач: ${incompleteChecklistCount}` };
    }
    return { disabled: false };
  };

  // =========================================================================
  // Сохранение и удаление задачи
  // =========================================================================
  const handleSave = async () => {
    setError(null);

    if (canEditFields) {
      if (!title.trim()) {
        setError('Введите заголовок задачи.');
        return;
      }
      if (!stripHtmlToText(description).trim()) {
        setError('Заполните описание задачи.');
        return;
      }
      if ((!isDutyTask && !assigneeId) || !taskTypeId || !deadline) {
        setError('Заполните обязательные поля: исполнитель, тип задачи и дедлайн.');
        return;
      }
    }

    // Фронтенд-проверка блокирующего чек-листа перед отправкой
    const selectedCol = columns.find((c) => c.id === statusId);
    if (
      selectedCol &&
      (!task || selectedCol.id !== task.status.id) &&
      selectedCol.requires_completed_checklist &&
      incompleteChecklistCount > 0
    ) {
      setError(
        `Невозможно перевести задачу в статус «${selectedCol.name}»: выполните все пункты чек-листа (осталось ${incompleteChecklistCount}).`
      );
      return;
    }

    setIsSaving(true);
    try {
      if (isCreateMode) {
        const created = await tasksApi.create({
          title: title.trim(),
          description: description.trim(),
          author_id: canAssignOthers ? (authorId || undefined) : (user?.id ?? undefined),
          assignee_id: dutyModuleEnabled && isDutyTask ? undefined : canAssignOthers ? assigneeId : (user?.id ?? assigneeId),
          is_duty_task: dutyModuleEnabled ? isDutyTask : false,
          priority,
          task_type_id: taskTypeId,
          status_id: statusId || undefined,
          deadline,
          tag_ids: selectedTagIds,
          checklist_items: draftChecklist.map((d) => d.title),
        });
        // Загружаем прикреплённые файлы, если пользователь добавил их до создания
        for (const file of pendingFiles) {
          await tasksApi.uploadAttachment(created.id, file);
        }
        onSaved();
        onClose();
      } else if (task) {
        if (canEditFields) {
          const updated = await tasksApi.update(task.id, {
            title: title.trim(),
            description: description.trim(),
            author_id: authorId,
            assignee_id: dutyModuleEnabled && isDutyTask && !isDutyAssigneeFixed ? undefined : (assigneeId || undefined),
            is_duty_task: dutyModuleEnabled ? isDutyTask : undefined,
            priority,
            task_type_id: taskTypeId,
            status_id: statusId,
            deadline,
            tag_ids: selectedTagIds,
          });
          applyTaskToForm(updated);
          onSaved();
          onClose();
        } else if (statusId !== task.status.id) {
          // У пользователя нет права task:edit, но он может сменить статус
          const updated = await tasksApi.update(task.id, { status_id: statusId });
          applyTaskToForm(updated);
          onSaved();
          onClose();
        } else {
          onClose();
        }
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить задачу.'));
    } finally {
      setIsSaving(false);
    }
  };

  const handleDeleteTask = async () => {
    if (!task || !canDeleteTask) return;
    if (!window.confirm(`Удалить задачу «${task.title}» безвозвратно?`)) return;
    setIsSaving(true);
    setError(null);
    try {
      await tasksApi.delete(task.id);
      onSaved();
      onClose();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить задачу.'));
    } finally {
      setIsSaving(false);
    }
  };

  // =========================================================================
  // Обработчики чек-листа, файлов и комментариев
  // =========================================================================
  const handleAddChecklist = async (itemTitle: string): Promise<boolean> => {
    setError(null);
    if (isCreateMode) {
      setDraftChecklist((prev) => [
        ...prev,
        { tempId: `${Date.now()}-${Math.random()}`, title: itemTitle },
      ]);
      return true;
    }
    if (!task) return false;
    setSubBusy(true);
    try {
      const created = await tasksApi.addSubtask(task.id, { title: itemTitle });
      setTask((prev) =>
        prev
          ? {
              ...prev,
              checklist_items: [...prev.checklist_items, created],
              checklist_total: prev.checklist_total + 1,
            }
          : prev
      );
      onSaved();
      return true;
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось добавить подзадачу.'));
      return false;
    } finally {
      setSubBusy(false);
    }
  };

  const handleToggleChecklist = async (item: Subtask) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      const updated = await tasksApi.updateSubtask(task.id, item.id, {
        is_completed: !item.is_completed,
      });
      setTask((prev) => {
        if (!prev) return prev;
        const nextItems = prev.checklist_items.map((i) => (i.id === item.id ? updated : i));
        return {
          ...prev,
          checklist_items: nextItems,
          checklist_completed: nextItems.filter((i) => i.is_completed).length,
        };
      });
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить подзадачу.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleDeleteChecklist = async (itemId: number) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      await tasksApi.deleteSubtask(task.id, itemId);
      setTask((prev) => {
        if (!prev) return prev;
        const nextItems = prev.checklist_items.filter((i) => i.id !== itemId);
        return {
          ...prev,
          checklist_items: nextItems,
          checklist_total: nextItems.length,
          checklist_completed: nextItems.filter((i) => i.is_completed).length,
        };
      });
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить подзадачу.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleUploadFile = async (file: File) => {
    setError(null);
    if (isCreateMode) {
      setPendingFiles((prev) => [...prev, file]);
      return;
    }
    if (!task) return;
    setSubBusy(true);
    try {
      const uploaded = await tasksApi.uploadAttachment(task.id, file);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              attachments: [uploaded, ...prev.attachments],
              attachments_count: prev.attachments_count + 1,
            }
          : prev
      );
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить файл.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleDownloadFile = async (attachment: Attachment) => {
    if (!task) return;
    setError(null);
    try {
      await tasksApi.downloadAttachment(task.id, attachment.id, attachment.original_filename);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось скачать файл.'));
    }
  };

  const handleDeleteAttachment = async (attachmentId: number) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      await tasksApi.deleteAttachment(task.id, attachmentId);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              attachments: prev.attachments.filter((a) => a.id !== attachmentId),
              attachments_count: Math.max(0, prev.attachments_count - 1),
            }
          : prev
      );
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить файл.'));
    } finally {
      setSubBusy(false);
    }
  };

  const handleAddComment = async (body: string): Promise<boolean> => {
    if (!task) return false;
    setError(null);
    setSubBusy(true);
    try {
      const created = await tasksApi.addComment(task.id, body);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              comments: [...prev.comments, created],
              comments_count: prev.comments_count + 1,
            }
          : prev
      );
      onSaved();
      return true;
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось добавить комментарий.'));
      return false;
    } finally {
      setSubBusy(false);
    }
  };

  const handleUpdateComment = async (commentId: number, body: string): Promise<boolean> => {
    if (!task) return false;
    setError(null);
    setSubBusy(true);
    try {
      const updated = await tasksApi.updateComment(task.id, commentId, body);
      setTask((prev) =>
        prev
          ? { ...prev, comments: prev.comments.map((c) => (c.id === commentId ? updated : c)) }
          : prev
      );
      return true;
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось обновить комментарий.'));
      return false;
    } finally {
      setSubBusy(false);
    }
  };

  const handleDeleteComment = async (commentId: number) => {
    if (!task) return;
    setError(null);
    setSubBusy(true);
    try {
      await tasksApi.deleteComment(task.id, commentId);
      setTask((prev) =>
        prev
          ? {
              ...prev,
              comments: prev.comments.filter((c) => c.id !== commentId),
              comments_count: Math.max(0, prev.comments_count - 1),
            }
          : prev
      );
      onSaved();
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить комментарий.'));
    } finally {
      setSubBusy(false);
    }
  };

  const toggleTag = (tagId: number) => {
    if (!canEditFields) return;
    setSelectedTagIds((prev) =>
      prev.includes(tagId) ? prev.filter((id) => id !== tagId) : [...prev, tagId]
    );
  };

  if (!isOpen) return null;

  const canSaveAnything =
    isCreateMode ||
    canEditFields ||
    (!isStatusSelectLocked && task && statusId !== task.status.id);

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
      onClick={() => {
        if (!isSaving) onClose();
      }}
    >
      <div
        onClick={(e) => e.stopPropagation()}
        className="flex h-[90vh] w-full max-w-6xl flex-col overflow-hidden rounded-2xl border border-neutral-200 bg-surface-lightMuted shadow-macos-lg dark:border-neutral-800 dark:bg-surface-darkMuted"
      >
        {/* Шапка модального окна */}
        <header className="flex items-center justify-between gap-4 border-b border-neutral-200/80 bg-white px-7 py-4 dark:border-neutral-800 dark:bg-surface-dark">
          <div className="flex min-w-0 items-center gap-3">
            <h2 className="truncate text-base font-semibold tracking-wide text-neutral-900 dark:text-white">
              {isCreateMode ? 'НОВАЯ ЗАДАЧА' : `ЗАДАЧА #${task?.id ?? taskId}`}
            </h2>
            {!isCreateMode && !canEditFields && (
              <span className="inline-flex items-center gap-1.5 rounded-md bg-neutral-100 px-2.5 py-1 text-[11px] font-medium text-neutral-500 dark:bg-neutral-800 dark:text-neutral-400">
                <Lock className="h-3 w-3" />
                Редактирование параметров ограничено правами
              </span>
            )}
          </div>
          <div className="flex items-center gap-2.5">
            {canDeleteTask && (
              <button
                type="button"
                disabled={isSaving}
                onClick={handleDeleteTask}
                className="btn-secondary h-10 border-red-200 px-3.5 text-red-600 hover:bg-red-50 dark:border-red-900/60 dark:text-red-400 dark:hover:bg-red-950/40"
              >
                <Trash2 className="h-4 w-4" />
                <span>Удалить</span>
              </button>
            )}
            <button
              type="button"
              onClick={onClose}
              disabled={isSaving}
              aria-label="Закрыть"
              className="flex h-10 w-10 items-center justify-center rounded-xl text-neutral-400 hover:bg-neutral-100 hover:text-neutral-700 dark:hover:bg-neutral-800 dark:hover:text-neutral-200"
            >
              <X className="h-5 w-5" />
            </button>
          </div>
        </header>

        {/* Основная двухколоночная область */}
        {isLoading ? (
          <div className="flex flex-1 items-center justify-center">
            <div className="text-sm text-neutral-500 dark:text-neutral-400">Загрузка задачи...</div>
          </div>
        ) : (
          <div className="grid min-h-0 flex-1 grid-cols-[1fr_340px] divide-x divide-neutral-200/80 dark:divide-neutral-800">
            {/* Левая колонка: Заголовок, Markdown-описание, Чек-лист, Файлы, Комментарии */}
            <div className="space-y-5 overflow-y-auto px-7 py-6">
              {error && (
                <div className="flex items-start gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
                  <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" />
                  <span>{error}</span>
                </div>
              )}

              {/* Заголовок */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-title-input"
                    className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400"
                  >
                    Заголовок задачи
                  </label>
                  {!canEditFields && (
                    <span className="inline-flex items-center gap-1 text-xs text-neutral-400">
                      <Lock className="h-3 w-3" />
                      Заблокировано
                    </span>
                  )}
                </div>
                <input
                  id="task-title-input"
                  type="text"
                  value={title}
                  onChange={(e) => setTitle(e.target.value)}
                  disabled={!canEditFields || isSaving}
                  placeholder="Кратко и понятно сформулируйте задачу..."
                  className="input-base h-12 text-base font-semibold"
                />
              </div>

              {/* Гибридный редактор Markdown */}
              <MarkdownEditor
                value={description}
                onChange={setDescription}
                readOnly={!canEditFields || isSaving}
              />

              {/* Блок чек-листа (подзадач) */}
              <ChecklistSection
                isCreateMode={isCreateMode}
                items={task?.checklist_items ?? []}
                draftItems={draftChecklist}
                isTaskClosedWithChecklistLock={Boolean(task?.status.requires_completed_checklist)}
                canModify={canModifyChecklist}
                canDelete={isAdmin || isManager}
                busy={subBusy || isSaving}
                onAddItem={handleAddChecklist}
                onToggleItem={handleToggleChecklist}
                onDeleteItem={handleDeleteChecklist}
                onRemoveDraftItem={(tempId) =>
                  setDraftChecklist((prev) => prev.filter((i) => i.tempId !== tempId))
                }
              />

              {/* Блок вложений (без изображений) */}
              <AttachmentsSection
                isCreateMode={isCreateMode}
                attachments={task?.attachments ?? []}
                pendingFiles={pendingFiles}
                currentUserId={user?.id ?? 0}
                canUpload={canUploadAttachments}
                canDeleteAny={isAdmin || hasPermission('task:edit')}
                busy={subBusy || isSaving}
                onUploadFile={handleUploadFile}
                onDownloadFile={handleDownloadFile}
                onDeleteAttachment={handleDeleteAttachment}
                onRemovePendingFile={(index) =>
                  setPendingFiles((prev) => prev.filter((_, i) => i !== index))
                }
              />

              {/* Лента комментариев (для существующих задач) */}
              {!isCreateMode && task && (
                <CommentsSection
                  comments={task.comments}
                  currentUserId={user?.id ?? 0}
                  isAdmin={isAdmin}
                  busy={subBusy || isSaving}
                  onAddComment={handleAddComment}
                  onUpdateComment={handleUpdateComment}
                  onDeleteComment={handleDeleteComment}
                />
              )}
            </div>

            {/* Правая колонка: Панель полей задачи с визуальной блокировкой по RBAC */}
            <aside className="space-y-4 overflow-y-auto bg-white px-6 py-6 dark:bg-surface-dark">
              <div className="flex items-center justify-between gap-2">
                <div className="text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
                  Параметры задачи
                </div>
                {!isCreateMode && task?.recurring_rule_id !== null && task?.recurring_rule_id !== undefined && (
                  <span
                    title="Создана автоматически по правилу повторения"
                    className="inline-flex items-center gap-1 rounded-md bg-sky-50 px-2 py-0.5 text-[11px] font-semibold text-sky-700 dark:bg-sky-950/60 dark:text-sky-300"
                  >
                    <Repeat className="h-3 w-3" />
                    Автозадача
                  </span>
                )}
              </div>

              {/* Статус */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-status-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Статус
                  </label>
                  {(isStatusSelectLocked || !canCloseTask) && (
                    <span
                      title={
                        isStatusSelectLocked
                          ? !isOwnTask && !isAdmin && !isManager
                            ? 'Изменять статус может только исполнитель задачи или руководитель'
                            : 'Нельзя изменять статус закрытой задачи'
                          : 'Закрывающие статусы недоступны по вашим правам'
                      }
                      className="inline-flex items-center gap-1 text-[11px] font-medium text-neutral-400"
                    >
                      <Lock className="h-3 w-3" />
                      {isStatusSelectLocked ? 'Заблокировано' : 'Закрытие ограничено'}
                    </span>
                  )}
                </div>
                <select
                  id="task-status-select"
                  value={statusId}
                  disabled={isStatusSelectLocked || isSaving}
                  onChange={(e) => setStatusId(Number(e.target.value))}
                  className="input-base"
                >
                  {columns.map((col) => {
                    const check = isStatusOptionDisabled(col);
                    return (
                      <option key={col.id} value={col.id} disabled={check.disabled}>
                        {col.name}
                        {check.disabled && check.reason ? ` — 🔒 ${check.reason}` : ''}
                      </option>
                    );
                  })}
                </select>
                {incompleteChecklistCount > 0 && (
                  <p className="mt-1.5 text-[11px] text-amber-600 dark:text-amber-400">
                    Статус «Закрыта» заблокирован до выполнения всех подзадач ({incompleteChecklistCount}).
                  </p>
                )}
                {!isCreateMode && task && task.status.code === 'in_review' && (isAdmin || isManager) && (
                  <div className="mt-2.5 rounded-xl border border-amber-200/80 bg-amber-50/70 p-2.5 dark:border-amber-900/50 dark:bg-amber-950/30">
                    {!returnOpen ? (
                      <button
                        type="button"
                        disabled={isSaving || subBusy}
                        onClick={() => {
                          setReturnReason('');
                          setReturnOpen(true);
                        }}
                        className="flex w-full items-center justify-center gap-1.5 rounded-lg bg-amber-600 px-3 py-2 text-xs font-semibold text-white transition-colors hover:bg-amber-700 disabled:opacity-50"
                      >
                        <RotateCcw className="h-3.5 w-3.5" />
                        <span>Вернуть в работу</span>
                      </button>
                    ) : (
                      <div className="space-y-2">
                        <textarea
                          rows={2}
                          value={returnReason}
                          onChange={(e) => setReturnReason(e.target.value)}
                          placeholder="Укажите причину возврата с проверки..."
                          className="input-base h-auto py-2 text-xs"
                        />
                        <div className="flex justify-end gap-1.5">
                          <button
                            type="button"
                            onClick={() => setReturnOpen(false)}
                            className="btn-secondary h-8 px-2.5 text-xs"
                          >
                            Отмена
                          </button>
                          <button
                            type="button"
                            disabled={subBusy || returnReason.trim().length < 2}
                            onClick={async () => {
                              setError(null);
                              setSubBusy(true);
                              try {
                                const updated = await tasksApi.returnFromReview(task.id, returnReason.trim());
                                applyTaskToForm(updated);
                                setReturnOpen(false);
                                setReturnReason('');
                                onSaved();
                              } catch (err) {
                                setError(extractApiErrorMessage(err, 'Не удалось вернуть задачу с проверки.'));
                              } finally {
                                setSubBusy(false);
                              }
                            }}
                            className="flex h-8 items-center gap-1 rounded-lg bg-amber-600 px-3 text-xs font-semibold text-white hover:bg-amber-700 disabled:opacity-50"
                          >
                            Отправить
                          </button>
                        </div>
                      </div>
                    )}
                  </div>
                )}
              </div>

              {/* Тип задачи */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-type-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Тип задачи
                  </label>
                  {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                </div>
                <select
                  id="task-type-select"
                  value={taskTypeId}
                  disabled={!canEditFields || isSaving}
                  onChange={(e) => setTaskTypeId(Number(e.target.value))}
                  className="input-base"
                >
                  {taskTypes.map((tt) => (
                    <option key={tt.id} value={tt.id}>
                      {tt.name}
                    </option>
                  ))}
                </select>
              </div>

              {/* Приоритет */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-priority-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Приоритет
                  </label>
                  {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                </div>
                <select
                  id="task-priority-select"
                  value={priority}
                  disabled={!canEditFields || isSaving}
                  onChange={(e) => setPriority(e.target.value as TaskPriority)}
                  className="input-base"
                >
                  {PRIORITY_OPTIONS.map((opt) => (
                    <option key={opt.value} value={opt.value}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>

              {/* Исполнитель */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-assignee-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Исполнитель
                  </label>
                  {(!canEditFields || !canAssignOthers) && (
                    <span
                      title={
                        !canAssignOthers
                          ? 'Обычный пользователь может назначить задачу только себе'
                          : 'Заблокировано'
                      }
                      className="inline-flex items-center gap-1 text-[11px] font-medium text-neutral-400"
                    >
                      <Lock className="h-3 w-3" />
                      {!canAssignOthers && isCreateMode ? 'Только себе' : ''}
                    </span>
                  )}
                </div>
                <select
                  id="task-assignee-select"
                  value={
                    dutyModuleEnabled && isDutyTask && !isDutyAssigneeFixed
                      ? '__duty__'
                      : String(canAssignOthers || !isCreateMode ? assigneeId : (user?.id ?? assigneeId))
                  }
                  disabled={
                    !canEditFields ||
                    (!canAssignOthers && !(isCreateMode && dutyModuleEnabled && user?.is_current_duty)) ||
                    isSaving
                  }
                  onChange={(e) => {
                    if (e.target.value === '__duty__') {
                      setIsDutyTask(true);
                    } else {
                      setAssigneeId(Number(e.target.value));
                      if (!isDutyAssigneeFixed) {
                        setIsDutyTask(false);
                      }
                    }
                  }}
                  className="input-base"
                >
                  {assigneeId === 0 && !isDutyTask && (
                    <option value="0">Не назначен</option>
                  )}
                  {dutyModuleEnabled && (canSelectDutyOption || (isDutyTask && !isDutyAssigneeFixed)) && !isDutyAssigneeFixed && (
                    <option value="__duty__">
                      {!isCreateMode && task?.is_duty_task && task.assignee
                        ? `Дежурный (${task.assignee.full_name})`
                        : 'Дежурный (текущий активный)'}
                    </option>
                  )}
                  {(canAssignOthers || !isCreateMode
                    ? users
                    : user
                      ? [{ id: user.id, full_name: user.full_name }]
                      : []
                  ).map((u) => (
                    <option key={u.id} value={String(u.id)}>
                      {u.full_name}
                    </option>
                  ))}
                </select>
                {dutyModuleEnabled && isDutyTask && (
                  <p className="mt-1 text-[11px] text-indigo-600 dark:text-indigo-400">
                    {isDutyAssigneeFixed
                      ? 'Дежурная задача (исполнитель зафиксирован для ревью/аналитики)'
                      : 'Дежурная задача автоматически переходит новому дежурному при смене'}
                  </p>
                )}
              </div>

              {/* От кого задача (автор) */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-author-select"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    От кого задача
                  </label>
                  {(!canEditFields || !canAssignOthers) && (
                    <span
                      title={
                        !canAssignOthers
                          ? 'Выбирать постановщика может только руководитель или администратор'
                          : 'Заблокировано'
                      }
                      className="inline-flex items-center gap-1 text-[11px] font-medium text-neutral-400"
                    >
                      <Lock className="h-3 w-3" />
                      {!canAssignOthers && isCreateMode ? 'Только вы' : ''}
                    </span>
                  )}
                </div>
                <select
                  id="task-author-select"
                  value={canAssignOthers || !isCreateMode ? authorId : (user?.id ?? authorId)}
                  disabled={!canEditFields || !canAssignOthers || isSaving}
                  onChange={(e) => setAuthorId(Number(e.target.value))}
                  className="input-base"
                >
                  {(() => {
                    if (!canAssignOthers && isCreateMode) {
                      return user ? [{ id: user.id, full_name: user.full_name }] : [];
                    }
                    const privileged = users.filter(
                      (u) => u.role_code === 'admin' || u.role_code === 'manager'
                    );
                    if (task && !privileged.some((u) => u.id === task.author.id)) {
                      return [task.author, ...privileged];
                    }
                    return privileged;
                  })().map((u) => (
                    <option key={u.id} value={u.id}>
                      {u.full_name}
                    </option>
                  ))}
                </select>
              </div>

              {/* Дата начала (= дата создания, только чтение) */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <span className="text-sm font-medium text-neutral-700 dark:text-neutral-300">
                    Дата начала
                  </span>
                  <span className="inline-flex items-center gap-1 text-[11px] text-neutral-400">
                    <Lock className="h-3 w-3" />
                    Дата создания
                  </span>
                </div>
                <div className="flex h-11 items-center gap-2.5 rounded-xl border border-neutral-200/80 bg-neutral-100/80 px-3.5 text-sm text-neutral-600 dark:border-neutral-800 dark:bg-neutral-800/60 dark:text-neutral-400">
                  <Clock className="h-4 w-4 shrink-0" />
                  <span className="tabular-nums">
                    {task ? formatTaskStartDate(task) : `${new Date().toLocaleDateString('ru-RU')} (авто)`}
                  </span>
                </div>
              </div>

              {/* Дедлайн */}
              <div>
                <div className="mb-1.5 flex items-center justify-between">
                  <label
                    htmlFor="task-deadline-input"
                    className="text-sm font-medium text-neutral-700 dark:text-neutral-300"
                  >
                    Дедлайн
                  </label>
                  {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                </div>
                <div className="relative">
                  <Calendar className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
                  <input
                    id="task-deadline-input"
                    type="date"
                    value={deadline}
                    disabled={!canEditFields || isSaving}
                    onChange={(e) => setDeadline(e.target.value)}
                    className="input-base pl-10 tabular-nums"
                  />
                </div>
              </div>

              {/* Теги */}
              {tags.length > 0 && (
                <div>
                  <div className="mb-2 flex items-center justify-between">
                    <span className="inline-flex items-center gap-1.5 text-sm font-medium text-neutral-700 dark:text-neutral-300">
                      <TagIcon className="h-3.5 w-3.5" />
                      Теги
                    </span>
                    {!canEditFields && <Lock className="h-3.5 w-3.5 text-neutral-400" />}
                  </div>
                  <div className="flex flex-wrap gap-1.5">
                    {tags.map((tag) => {
                      const active = selectedTagIds.includes(tag.id);
                      return (
                        <button
                          key={tag.id}
                          type="button"
                          disabled={!canEditFields || isSaving}
                          onClick={() => toggleTag(tag.id)}
                          className={[
                            'inline-flex h-8 items-center gap-1.5 rounded-lg border px-2.5 text-xs font-medium transition-colors disabled:cursor-not-allowed',
                            active
                              ? 'border-neutral-900 bg-neutral-900 text-white dark:border-white dark:bg-white dark:text-neutral-900'
                              : 'border-neutral-200 bg-white text-neutral-700 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300',
                          ].join(' ')}
                        >
                          <span
                            className="h-2 w-2 rounded-full"
                            style={{ backgroundColor: tag.color_hex }}
                          />
                          <span>#{tag.name}</span>
                          {active && <Check className="h-3 w-3" />}
                        </button>
                      );
                    })}
                  </div>
                </div>
              )}
            </aside>
          </div>
        )}

        {/* Подвал модального окна */}
        <footer className="flex items-center justify-between border-t border-neutral-200/80 bg-white px-7 py-4 dark:border-neutral-800 dark:bg-surface-dark">
          <div className="text-xs text-neutral-400 dark:text-neutral-500">
            {task?.closed_at && task.closed_by
              ? `Закрыта: ${new Date(task.closed_at).toLocaleDateString('ru-RU')} (${task.closed_by.full_name})`
              : 'Все изменения сохраняются напрямую в базе данных'}
          </div>
          <div className="flex items-center gap-3">
            <button
              type="button"
              onClick={onClose}
              disabled={isSaving}
              className="btn-secondary min-w-[110px]"
            >
              Закрыть
            </button>
            {canSaveAnything && (
              <button
                type="button"
                onClick={handleSave}
                disabled={isSaving || isLoading}
                className="btn-primary min-w-[175px]"
              >
                <Save className="h-4 w-4" />
                <span>
                  {isSaving ? 'Сохранение...' : isCreateMode ? 'Создать задачу' : 'Сохранить изменения'}
                </span>
              </button>
            )}
          </div>
        </footer>
      </div>
    </div>
  );
};
