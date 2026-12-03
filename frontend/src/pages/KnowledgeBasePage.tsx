import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import {
  AlertCircle,
  BookOpen,
  Check,
  ChevronDown,
  ChevronRight,
  Clock,
  FileText,
  Folder,
  FolderOpen,
  History,
  Link2,
  Lock,
  Pencil,
  Plus,
  Save,
  Search,
  Shield,
  Trash2,
  X,
} from 'lucide-react';
import { extractApiErrorMessage } from '../api/client';
import { kbApi, usersApi } from '../api/endpoints';
import { MarkdownEditor } from '../components/task/MarkdownEditor';
import { useAuth } from '../context/AuthContext';
import type { KbEditPolicy, KbPageDetail, KbRevision, KbSearchResult, KbTreeItem, UserShort } from '../types';

const KB_COLOR_PRESETS: Array<{ hex: string; label: string }> = [
  { hex: '#2563EB', label: 'Синий' },
  { hex: '#7C3AED', label: 'Фиолетовый' },
  { hex: '#059669', label: 'Изумрудный' },
  { hex: '#D97706', label: 'Янтарный' },
  { hex: '#DC2626', label: 'Красный' },
  { hex: '#DB2777', label: 'Розовый' },
  { hex: '#0891B2', label: 'Бирюзовый' },
];

function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return '—';
  const normalized = iso.endsWith('Z') || iso.includes('+') ? iso : `${iso}Z`;
  const d = new Date(normalized);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleString('ru-RU', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export const KnowledgeBasePage: React.FC = () => {
  const { pageId } = useParams<{ pageId?: string }>();
  const navigate = useNavigate();
  const { isAdmin, isManager } = useAuth();
  const isPrivileged = isAdmin || isManager;

  const [tree, setTree] = useState<KbTreeItem[]>([]);
  const [expandedIds, setExpandedIds] = useState<Record<number, boolean>>({});
  const [selectedId, setSelectedId] = useState<number | null>(pageId ? Number(pageId) : null);
  const [page, setPage] = useState<KbPageDetail | null>(null);
  const [users, setUsers] = useState<UserShort[]>([]);

  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState<KbSearchResult[]>([]);

  // Режим редактирования / создания
  const [isEditing, setIsEditing] = useState(false);
  const [isCreating, setIsCreating] = useState(false);
  const [editTitle, setEditTitle] = useState('');
  const [editColor, setEditColor] = useState<string | null>(null);
  const [editContent, setEditContent] = useState('');
  const [editParentId, setEditParentId] = useState<number | null>(null);

  // История правок и настройка доступа
  const [historyOpen, setHistoryOpen] = useState(false);
  const [historyItems, setHistoryItems] = useState<KbRevision[]>([]);
  const [accessOpen, setAccessOpen] = useState(false);
  const [accessPolicy, setAccessPolicy] = useState<KbEditPolicy>('all');
  const [accessUsers, setAccessUsers] = useState<number[]>([]);

  const [isLoadingTree, setIsLoadingTree] = useState(true);
  const [isLoadingPage, setIsLoadingPage] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [copiedLink, setCopiedLink] = useState(false);

  const hasAutoSelectedRef = useRef(false);

  const loadTree = useCallback(async () => {
    setIsLoadingTree(true);
    try {
      const data = await kbApi.getTree();
      setTree(data);
      if (data.length > 0 && !hasAutoSelectedRef.current && !pageId) {
        hasAutoSelectedRef.current = true;
        setSelectedId((prev) => prev ?? data[0].id);
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить дерево базы знаний.'));
    } finally {
      setIsLoadingTree(false);
    }
  }, [pageId]);

  useEffect(() => {
    loadTree();
  }, [loadTree]);

  useEffect(() => {
    if (isPrivileged) {
      usersApi.getDirectory().then(setUsers).catch(() => {});
    }
  }, [isPrivileged]);

  useEffect(() => {
    if (pageId) {
      const num = Number(pageId);
      if (Number.isInteger(num) && num > 0) setSelectedId(num);
    }
  }, [pageId]);

  const loadPage = useCallback(async (id: number) => {
    setIsLoadingPage(true);
    setError(null);
    setHistoryOpen(false);
    setIsEditing(false);
    setIsCreating(false);
    try {
      const data = await kbApi.getPage(id);
      setPage(data);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось загрузить страницу.'));
      setPage(null);
    } finally {
      setIsLoadingPage(false);
    }
  }, []);

  useEffect(() => {
    if (selectedId) {
      loadPage(selectedId);
    } else {
      setPage(null);
    }
  }, [selectedId, loadPage]);

  // Поиск с дебаунсом
  useEffect(() => {
    const q = searchQuery.trim();
    if (!q) {
      setSearchResults([]);
      return;
    }
    const t = window.setTimeout(async () => {
      try {
        const res = await kbApi.search(q);
        setSearchResults(res);
      } catch {
        setSearchResults([]);
      }
    }, 220);
    return () => window.clearTimeout(t);
  }, [searchQuery]);

  const byId = useMemo(() => new Map(tree.map((n) => [n.id, n])), [tree]);

  const breadcrumbs = useMemo(() => {
    if (!page) return [];
    const chain: KbTreeItem[] = [];
    let curr: number | null = page.parent_id;
    const guard = new Set<number>();
    while (curr !== null && !guard.has(curr)) {
      guard.add(curr);
      const item = byId.get(curr);
      if (!item) break;
      chain.unshift(item);
      curr = item.parent_id;
    }
    return chain;
  }, [page, byId]);

  const childPages = useMemo(
    () => (page ? tree.filter((item) => item.parent_id === page.id) : []),
    [tree, page]
  );

  const selectPage = (id: number) => {
    setSelectedId(id);
    navigate(`/knowledge/${id}`, { replace: true });
  };

  const startCreate = (parentId: number | null) => {
    setError(null);
    setIsCreating(true);
    setIsEditing(true);
    setEditTitle('');
    setEditColor(null);
    setEditContent('');
    setEditParentId(parentId);
    setHistoryOpen(false);
  };

  const startEdit = () => {
    if (!page || !page.can_edit) return;
    setError(null);
    setIsCreating(false);
    setIsEditing(true);
    setEditTitle(page.title);
    setEditColor(page.color_hex ?? null);
    setEditContent(page.content);
    setEditParentId(page.parent_id);
    setHistoryOpen(false);
  };

  const handleSave = async () => {
    if (!editTitle.trim()) {
      setError('Введите заголовок страницы.');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      if (isCreating) {
        const created = await kbApi.createPage({
          title: editTitle.trim(),
          color_hex: editColor,
          content: editContent,
          parent_id: editParentId,
        });
        if (editParentId) {
          setExpandedIds((prev) => ({ ...prev, [editParentId]: true }));
        }
        await loadTree();
        setIsEditing(false);
        setIsCreating(false);
        selectPage(created.id);
        setPage(created);
      } else if (page) {
        const updated = await kbApi.updatePage(page.id, {
          title: editTitle.trim(),
          color_hex: editColor,
          content: editContent,
          parent_id: editParentId,
        });
        await loadTree();
        setPage(updated);
        setIsEditing(false);
      }
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить страницу.'));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async () => {
    if (!page || !page.can_delete) return;
    if (!window.confirm(`Удалить страницу «${page.title}» безвозвратно?`)) return;
    setBusy(true);
    setError(null);
    try {
      const parentToSelect = page.parent_id;
      await kbApi.deletePage(page.id);
      const nextTree = await kbApi.getTree();
      setTree(nextTree);
      const nextId = parentToSelect ?? nextTree[0]?.id ?? null;
      setSelectedId(nextId);
      navigate(nextId ? `/knowledge/${nextId}` : '/knowledge', { replace: true });
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось удалить страницу.'));
    } finally {
      setBusy(false);
    }
  };

  const openHistory = async () => {
    if (!page) return;
    setHistoryOpen((prev) => !prev);
    try {
      const items = await kbApi.getHistory(page.id);
      setHistoryItems(items);
    } catch {
      setHistoryItems([]);
    }
  };

  const openAccessModal = () => {
    if (!page) return;
    setAccessPolicy(page.edit_policy);
    setAccessUsers(page.allowed_editors.map((u) => u.id));
    setAccessOpen(true);
  };

  const handleSaveAccess = async () => {
    if (!page) return;
    setBusy(true);
    setError(null);
    try {
      const updated = await kbApi.updateAccess(page.id, {
        edit_policy: accessPolicy,
        allowed_editor_ids: accessPolicy === 'specific' ? accessUsers : [],
      });
      setPage(updated);
      await loadTree();
      setAccessOpen(false);
    } catch (err) {
      setError(extractApiErrorMessage(err, 'Не удалось сохранить права доступа.'));
    } finally {
      setBusy(false);
    }
  };

  const handleCopyLink = () => {
    if (!page) return;
    const url = `${window.location.origin}/knowledge/${page.id}`;
    navigator.clipboard?.writeText(url).catch(() => {});
    setCopiedLink(true);
    window.setTimeout(() => setCopiedLink(false), 1500);
  };

  // Рекурсивный рендер дерева
  const renderTree = (parentId: number | null, depth = 0): React.ReactNode => {
    const nodes = tree.filter((n) => n.parent_id === parentId);
    return nodes.map((node) => {
      const hasChildren = node.children_count > 0;
      const isExpanded = Boolean(expandedIds[node.id]);
      const isSelected = selectedId === node.id && !isCreating;
      const rowStyle: React.CSSProperties = {
        paddingLeft: `${depth * 14 + 8}px`,
        ...(node.color_hex
          ? {
              backgroundColor: isSelected ? `${node.color_hex}2E` : `${node.color_hex}18`,
              borderColor: isSelected ? `${node.color_hex}80` : `${node.color_hex}40`,
              boxShadow: `inset 3px 0 0 0 ${node.color_hex}`,
            }
          : {}),
      };
      return (
        <div key={node.id}>
          <div
            style={rowStyle}
            onClick={() => selectPage(node.id)}
            className={[
              'group mb-0.5 flex cursor-pointer items-center justify-between gap-1 rounded-xl border py-2 pr-2 text-sm transition-colors',
              node.color_hex
                ? isSelected
                  ? 'font-semibold text-neutral-950 dark:text-white'
                  : 'text-neutral-800 hover:brightness-95 dark:text-neutral-100 dark:hover:brightness-110'
                : isSelected
                  ? 'border-accent/25 bg-accent/10 font-semibold text-accent dark:border-accent-dark/30 dark:bg-accent-dark/20 dark:text-accent-dark'
                  : 'border-transparent text-neutral-700 hover:bg-neutral-100 dark:text-neutral-300 dark:hover:bg-neutral-800/70',
            ].join(' ')}
          >
            <div className="flex min-w-0 items-center gap-1.5">
              {hasChildren ? (
                <button
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    setExpandedIds((prev) => ({ ...prev, [node.id]: !prev[node.id] }));
                  }}
                  className="flex h-5 w-5 shrink-0 items-center justify-center rounded hover:bg-neutral-200/70 dark:hover:bg-neutral-700"
                >
                  {isExpanded ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronRight className="h-3.5 w-3.5" />}
                </button>
              ) : (
                <span className="w-5 shrink-0" />
              )}
              {hasChildren ? (
                isExpanded ? (
                  <FolderOpen className="h-4 w-4 shrink-0 text-amber-500" />
                ) : (
                  <Folder className="h-4 w-4 shrink-0 text-amber-500" />
                )
              ) : (
                <FileText className="h-4 w-4 shrink-0 text-neutral-400" />
              )}
              <span className="truncate">{node.title}</span>
              {node.edit_policy !== 'all' && (
                <Lock className="h-3 w-3 shrink-0 text-amber-500" />
              )}
            </div>
            <button
              type="button"
              onClick={(e) => {
                e.stopPropagation();
                startCreate(node.id);
              }}
              title="Создать подстраницу"
              className="flex h-6 w-6 shrink-0 items-center justify-center rounded-lg text-neutral-400 opacity-0 transition-opacity hover:bg-neutral-200/80 hover:text-neutral-800 group-hover:opacity-100 dark:hover:bg-neutral-700 dark:hover:text-white"
            >
              <Plus className="h-3.5 w-3.5" />
            </button>
          </div>
          {hasChildren && isExpanded && renderTree(node.id, depth + 1)}
        </div>
      );
    });
  };

  return (
    <div className="flex h-[calc(100vh-110px)] min-h-[560px] gap-5">
      {/* Левая панель: поиск + дерево */}
      <aside className="card-surface flex w-[290px] shrink-0 flex-col overflow-hidden">
        <div className="space-y-2.5 border-b border-neutral-200/80 p-3.5 dark:border-neutral-800">
          <div className="relative">
            <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-neutral-400" />
            <input
              type="text"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder="Поиск по базе знаний..."
              className="input-base h-10 pl-9 pr-8 text-xs"
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => setSearchQuery('')}
                className="absolute right-2 top-1/2 -translate-y-1/2 text-neutral-400 hover:text-neutral-700"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            )}
          </div>
          <button
            type="button"
            onClick={() => startCreate(null)}
            className="btn-primary h-10 w-full text-xs"
          >
            <Plus className="h-4 w-4" />
            <span>Новая страница</span>
          </button>
        </div>

        <div className="flex-1 overflow-y-auto p-2.5">
          {searchQuery.trim() ? (
            searchResults.length === 0 ? (
              <div className="py-10 text-center text-xs text-neutral-400">Ничего не найдено</div>
            ) : (
              <div className="space-y-1.5">
                {searchResults.map((res) => (
                  <button
                    key={res.id}
                    type="button"
                    onClick={() => {
                      selectPage(res.id);
                      setSearchQuery('');
                    }}
                    className="w-full rounded-xl border border-neutral-200/70 bg-neutral-50/70 p-2.5 text-left transition-colors hover:border-accent/50 dark:border-neutral-800 dark:bg-surface-darkSubtle"
                  >
                    <div className="truncate text-xs font-semibold text-neutral-900 dark:text-white">
                      {res.title}
                    </div>
                    {res.snippet && (
                      <div className="mt-1 line-clamp-2 text-[11px] text-neutral-500 dark:text-neutral-400">
                        {res.snippet}
                      </div>
                    )}
                  </button>
                ))}
              </div>
            )
          ) : isLoadingTree ? (
            <div className="py-10 text-center text-xs text-neutral-400">Загрузка дерева...</div>
          ) : tree.length === 0 ? (
            <div className="py-10 text-center text-xs text-neutral-400">
              Страниц пока нет. Создайте первую!
            </div>
          ) : (
            <div className="space-y-0.5">{renderTree(null)}</div>
          )}
        </div>
      </aside>

      {/* Правая панель: чтение / редактирование */}
      <section className="card-surface relative flex min-w-0 flex-1 flex-col overflow-hidden">
        {error && (
          <div className="mx-6 mt-4 flex items-center gap-2.5 rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-300">
            <AlertCircle className="h-4 w-4 shrink-0" />
            <span>{error}</span>
          </div>
        )}

        {isEditing ? (
          <div className="flex flex-1 flex-col overflow-hidden p-6">
            <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
              <h2 className="text-lg font-semibold text-neutral-900 dark:text-white">
                {isCreating ? 'Новая страница базы знаний' : 'Редактирование страницы'}
              </h2>
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => {
                    setIsEditing(false);
                    setIsCreating(false);
                  }}
                  className="btn-secondary h-10"
                >
                  Отмена
                </button>
                <button
                  type="button"
                  disabled={busy}
                  onClick={handleSave}
                  className="btn-primary h-10 px-5"
                >
                  <Save className="h-4 w-4" />
                  <span>{busy ? 'Сохранение...' : 'Сохранить'}</span>
                </button>
              </div>
            </div>

            <div className="flex-1 space-y-4 overflow-y-auto pr-1">
              <div className="grid grid-cols-1 gap-4 sm:grid-cols-[1fr_280px]">
                <div>
                  <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                    Заголовок страницы *
                  </label>
                  <input
                    type="text"
                    value={editTitle}
                    onChange={(e) => setEditTitle(e.target.value)}
                    disabled={busy}
                    placeholder="Название статьи или раздела..."
                    className="input-base font-semibold"
                  />
                </div>
                <div>
                  <label className="mb-1.5 block text-xs font-medium text-neutral-600 dark:text-neutral-400">
                    Родительский раздел (перенос)
                  </label>
                  <select
                    value={editParentId ?? ''}
                    onChange={(e) => setEditParentId(e.target.value ? Number(e.target.value) : null)}
                    disabled={busy}
                    className="input-base"
                  >
                    <option value="">Корневой уровень</option>
                    {tree
                      .filter((n) => isCreating || n.id !== page?.id)
                      .map((n) => (
                        <option key={n.id} value={n.id}>
                          {n.title}
                        </option>
                      ))}
                  </select>
                </div>
              </div>

              <div>
                <div className="mb-1.5 text-xs font-medium text-neutral-600 dark:text-neutral-400">
                  Цвет выделения раздела в меню слева (7 цветов, опционально)
                </div>
                <div className="flex flex-wrap items-center gap-2">
                  <button
                    type="button"
                    disabled={busy}
                    onClick={() => setEditColor(null)}
                    className={[
                      'h-8 rounded-lg border px-2.5 text-xs font-medium transition-colors',
                      editColor === null
                        ? 'border-accent bg-accent/10 text-accent dark:border-accent-dark dark:bg-accent-dark/20 dark:text-accent-dark'
                        : 'border-neutral-200 bg-white text-neutral-600 hover:bg-neutral-50 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-300',
                    ].join(' ')}
                  >
                    Без цвета
                  </button>
                  {KB_COLOR_PRESETS.map(({ hex, label }) => (
                    <button
                      key={hex}
                      type="button"
                      disabled={busy}
                      onClick={() => setEditColor(hex)}
                      title={label}
                      style={{ backgroundColor: hex }}
                      className={[
                        'h-7 w-7 rounded-lg transition-transform',
                        editColor === hex
                          ? 'scale-110 ring-2 ring-neutral-900 ring-offset-2 dark:ring-white dark:ring-offset-neutral-900'
                          : 'hover:scale-105',
                      ].join(' ')}
                    />
                  ))}
                </div>
              </div>

              <MarkdownEditor
                value={editContent}
                onChange={setEditContent}
                readOnly={busy}
                label="Содержимое страницы"
                placeholder="Введите текст статьи, инструкции или регламента..."
                emptyText="Содержимое страницы пока не заполнено"
              />
            </div>
          </div>
        ) : isLoadingPage ? (
          <div className="flex flex-1 items-center justify-center text-sm text-neutral-400">
            Загрузка страницы...
          </div>
        ) : !page ? (
          <div className="flex flex-1 flex-col items-center justify-center p-10 text-center">
            <BookOpen className="mb-3 h-12 w-12 text-neutral-300 dark:text-neutral-600" />
            <p className="text-base font-medium text-neutral-700 dark:text-neutral-300">
              Выберите страницу слева или создайте новую
            </p>
          </div>
        ) : (
          <div className="flex flex-1 flex-col overflow-y-auto p-7">
            {/* Хлебные крошки */}
            {breadcrumbs.length > 0 && (
              <div className="mb-2 flex flex-wrap items-center gap-1.5 text-xs text-neutral-500 dark:text-neutral-400">
                {breadcrumbs.map((bc) => (
                  <React.Fragment key={bc.id}>
                    <button
                      type="button"
                      onClick={() => selectPage(bc.id)}
                      className="hover:text-accent dark:hover:text-accent-dark"
                    >
                      {bc.title}
                    </button>
                    <span>/</span>
                  </React.Fragment>
                ))}
                <span className="font-medium text-neutral-800 dark:text-neutral-200">{page.title}</span>
              </div>
            )}

            {/* Шапка страницы */}
            <div className="flex flex-wrap items-start justify-between gap-4 border-b border-neutral-200/80 pb-4 dark:border-neutral-800">
              <div>
                <h1 className="text-2xl font-semibold tracking-tight text-neutral-900 dark:text-white">
                  {page.title}
                </h1>
                <div className="mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-neutral-500 dark:text-neutral-400">
                  <span className="inline-flex items-center gap-1">
                    <Clock className="h-3.5 w-3.5" />
                    Обновлено: {page.updated_by.full_name}, {formatDateTime(page.updated_at)}
                  </span>
                  {page.edit_policy !== 'all' && (
                    <span className="inline-flex items-center gap-1 rounded-md bg-amber-50 px-2 py-0.5 font-medium text-amber-700 dark:bg-amber-950/60 dark:text-amber-300">
                      <Lock className="h-3 w-3" />
                      {page.edit_policy === 'privileged'
                        ? 'Правки: только Рук/Админ'
                        : 'Правки: ограниченный список'}
                    </span>
                  )}
                </div>
              </div>

              <div className="flex flex-wrap items-center gap-2">
                <button
                  type="button"
                  onClick={handleCopyLink}
                  title="Скопировать ссылку"
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  {copiedLink ? <Check className="h-3.5 w-3.5 text-emerald-500" /> : <Link2 className="h-3.5 w-3.5" />}
                  <span>{copiedLink ? 'Скопировано' : 'Ссылка'}</span>
                </button>
                <button
                  type="button"
                  onClick={openHistory}
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  <History className="h-3.5 w-3.5" />
                  <span>История</span>
                </button>
                {isPrivileged && (
                  <button
                    type="button"
                    onClick={openAccessModal}
                    className="btn-secondary h-9 px-3 text-xs"
                  >
                    <Shield className="h-3.5 w-3.5" />
                    <span>Доступ</span>
                  </button>
                )}
                <button
                  type="button"
                  onClick={() => startCreate(page.id)}
                  className="btn-secondary h-9 px-3 text-xs"
                >
                  <Plus className="h-3.5 w-3.5" />
                  <span>Подстраница</span>
                </button>
                {page.can_edit && (
                  <button
                    type="button"
                    onClick={startEdit}
                    className="btn-primary h-9 px-4 text-xs"
                  >
                    <Pencil className="h-3.5 w-3.5" />
                    <span>Редактировать</span>
                  </button>
                )}
                {page.can_edit && (
                  <button
                    type="button"
                    disabled={!page.can_delete || busy}
                    onClick={handleDelete}
                    title={
                      page.children_count > 0
                        ? 'Удаление невозможно: у страницы есть подстраницы'
                        : 'Удалить страницу'
                    }
                    className="flex h-9 w-9 items-center justify-center rounded-xl border border-neutral-200 bg-white text-neutral-500 hover:border-red-200 hover:bg-red-50 hover:text-red-600 disabled:cursor-not-allowed disabled:opacity-40 dark:border-neutral-700 dark:bg-surface-darkSubtle dark:text-neutral-400"
                  >
                    <Trash2 className="h-4 w-4" />
                  </button>
                )}
              </div>
            </div>

            {/* Панель истории правок (фактологическая: кто и когда) */}
            {historyOpen && (
              <div className="mt-4 rounded-xl border border-neutral-200/80 bg-neutral-50/80 p-4 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
                <div className="mb-2 flex items-center justify-between">
                  <span className="text-xs font-semibold uppercase tracking-wide text-neutral-500">
                    История правок (кто и когда)
                  </span>
                  <button type="button" onClick={() => setHistoryOpen(false)} className="text-neutral-400 hover:text-neutral-700">
                    <X className="h-4 w-4" />
                  </button>
                </div>
                {historyItems.length === 0 ? (
                  <p className="text-xs text-neutral-400">Записей нет.</p>
                ) : (
                  <ul className="max-h-40 space-y-1.5 overflow-y-auto text-xs text-neutral-700 dark:text-neutral-300">
                    {historyItems.map((rev) => (
                      <li key={rev.id} className="flex items-center justify-between gap-4">
                        <span className="font-medium">{rev.edited_by.full_name}</span>
                        <span className="tabular-nums text-neutral-400">{formatDateTime(rev.edited_at)}</span>
                      </li>
                    ))}
                  </ul>
                )}
              </div>
            )}

            {/* Тело статьи */}
            <div className="mt-5 flex-1">
              {page.content ? (
                <div
                  className="rich-editor-content text-sm leading-relaxed text-neutral-800 dark:text-neutral-200"
                  dangerouslySetInnerHTML={{ __html: page.content }}
                />
              ) : (
                <p className="text-sm italic text-neutral-400">Содержимое страницы пока пусто.</p>
              )}
            </div>

            {/* Дочерние подстраницы */}
            {childPages.length > 0 && (
              <div className="mt-8 border-t border-neutral-200/80 pt-5 dark:border-neutral-800">
                <div className="mb-3 text-xs font-semibold uppercase tracking-wide text-neutral-400">
                  Вложенные страницы ({childPages.length})
                </div>
                <div className="grid grid-cols-1 gap-2.5 sm:grid-cols-2">
                  {childPages.map((ch) => (
                    <button
                      key={ch.id}
                      type="button"
                      onClick={() => selectPage(ch.id)}
                      className="flex items-center justify-between gap-2 rounded-xl border border-neutral-200/80 bg-neutral-50/70 px-4 py-3 text-left text-sm font-medium text-neutral-800 transition-colors hover:border-accent/50 hover:text-accent dark:border-neutral-800 dark:bg-surface-darkSubtle dark:text-neutral-200"
                    >
                      <span className="flex min-w-0 items-center gap-2">
                        <FileText className="h-4 w-4 shrink-0 text-neutral-400" />
                        <span className="truncate">{ch.title}</span>
                      </span>
                      <ChevronRight className="h-4 w-4 shrink-0 text-neutral-400" />
                    </button>
                  ))}
                </div>
              </div>
            )}
          </div>
        )}
      </section>

      {/* Модалка настройки доступа к правкам (Рук/Админ) */}
      {accessOpen && page && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-6 backdrop-blur-sm"
          onClick={() => !busy && setAccessOpen(false)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-neutral-200 bg-white p-6 shadow-macos-lg dark:border-neutral-800 dark:bg-surface-dark"
          >
            <div className="mb-4 flex items-center justify-between">
              <h3 className="text-base font-semibold text-neutral-900 dark:text-white">
                Права на редактирование страницы
              </h3>
              <button type="button" onClick={() => setAccessOpen(false)} className="text-neutral-400 hover:text-neutral-700">
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="space-y-2.5 text-sm">
              {(
                [
                  { val: 'all', label: 'Все сотрудники (по умолчанию)' },
                  { val: 'privileged', label: 'Только руководители и администраторы' },
                  { val: 'specific', label: 'Только конкретные сотрудники (+ Рук/Админ)' },
                ] as const
              ).map((opt) => (
                <label
                  key={opt.val}
                  className="flex cursor-pointer items-center gap-2.5 rounded-xl border border-neutral-200/80 px-3.5 py-2.5 dark:border-neutral-800"
                >
                  <input
                    type="radio"
                    name="kb_policy"
                    checked={accessPolicy === opt.val}
                    onChange={() => setAccessPolicy(opt.val)}
                    className="h-4 w-4 text-accent focus:ring-accent"
                  />
                  <span className="text-neutral-800 dark:text-neutral-200">{opt.label}</span>
                </label>
              ))}
            </div>

            {accessPolicy === 'specific' && (
              <div className="mt-4 max-h-48 space-y-1.5 overflow-y-auto rounded-xl border border-neutral-200/80 p-3 dark:border-neutral-800">
                {users.map((u) => {
                  const checked = accessUsers.includes(u.id);
                  return (
                    <label key={u.id} className="flex cursor-pointer items-center gap-2.5 text-xs text-neutral-700 dark:text-neutral-300">
                      <input
                        type="checkbox"
                        checked={checked}
                        onChange={() =>
                          setAccessUsers((prev) =>
                            prev.includes(u.id) ? prev.filter((id) => id !== u.id) : [...prev, u.id]
                          )
                        }
                        className="h-4 w-4 rounded border-neutral-300 text-accent"
                      />
                      <span>{u.full_name} (@{u.username})</span>
                    </label>
                  );
                })}
              </div>
            )}

            <div className="mt-5 flex justify-end gap-2.5">
              <button type="button" onClick={() => setAccessOpen(false)} disabled={busy} className="btn-secondary">
                Отмена
              </button>
              <button type="button" onClick={handleSaveAccess} disabled={busy} className="btn-primary">
                {busy ? 'Сохранение...' : 'Сохранить'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
