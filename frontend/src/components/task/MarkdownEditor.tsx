import React, { useEffect, useRef } from 'react';
import {
  Bold,
  Code2,
  Eraser,
  Heading2,
  Italic,
  List,
  ListOrdered,
  Lock,
  Type,
  Underline,
} from 'lucide-react';

interface MarkdownEditorProps {
  value: string;
  onChange: (nextValue: string) => void;
  readOnly?: boolean;
  label?: string;
  placeholder?: string;
  emptyText?: string;
}

const ALLOWED_TAGS = new Set([
  'p', 'br', 'b', 'strong', 'i', 'em', 'u', 's', 'strike',
  'h1', 'h2', 'h3', 'ul', 'ol', 'li', 'pre', 'code', 'blockquote', 'div', 'span',
]);

const DROP_TAGS = new Set([
  'script', 'style', 'iframe', 'object', 'embed', 'svg', 'math',
  'link', 'meta', 'form', 'input', 'button', 'textarea', 'select', 'option', 'noscript',
]);

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function sanitizeRichHtml(rawHtml: string): string {
  if (!rawHtml || !rawHtml.trim()) return '';
  const parser = new DOMParser();
  const doc = parser.parseFromString(rawHtml, 'text/html');

  const sanitizeNode = (node: Node): Node | null => {
    if (node.nodeType === Node.TEXT_NODE) {
      return document.createTextNode(node.textContent ?? '');
    }
    if (node.nodeType !== Node.ELEMENT_NODE) {
      return null;
    }
    const el = node as Element;
    const tag = el.tagName.toLowerCase();
    if (DROP_TAGS.has(tag)) {
      return null;
    }
    if (ALLOWED_TAGS.has(tag)) {
      const clean = document.createElement(tag);
      for (const child of Array.from(el.childNodes)) {
        const sanitizedChild = sanitizeNode(child);
        if (sanitizedChild) clean.appendChild(sanitizedChild);
      }
      return clean;
    }
    const fragment = document.createDocumentFragment();
    for (const child of Array.from(el.childNodes)) {
      const sanitizedChild = sanitizeNode(child);
      if (sanitizedChild) fragment.appendChild(sanitizedChild);
    }
    return fragment;
  };

  const container = document.createElement('div');
  for (const child of Array.from(doc.body.childNodes)) {
    const sanitized = sanitizeNode(child);
    if (sanitized) container.appendChild(sanitized);
  }
  return container.innerHTML;
}

function legacyMarkdownToHtml(text: string): string {
  const renderInline = (line: string): string => {
    const escaped = escapeHtml(line);
    return escaped
      .replace(/`([^`]+)`/g, '<code>$1</code>')
      .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
      .replace(/\*([^*]+)\*/g, '<em>$1</em>');
  };

  const lines = text.replace(/\r\n/g, '\n').split('\n');
  const out: string[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    if (line.trim().startsWith('```')) {
      const codeLines: string[] = [];
      i += 1;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.push(lines[i]);
        i += 1;
      }
      i += 1;
      out.push(`<pre><code>${escapeHtml(codeLines.join('\n'))}</code></pre>`);
      continue;
    }
    const hMatch = line.match(/^(#{1,3})\s+(.+)$/);
    if (hMatch) {
      const lvl = hMatch[1].length;
      out.push(`<h${lvl}>${renderInline(hMatch[2])}</h${lvl}>`);
      i += 1;
      continue;
    }
    if (/^\s*[-*]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*[-*]\s+/.test(lines[i])) {
        items.push(`<li>${renderInline(lines[i].replace(/^\s*[-*]\s+/, ''))}</li>`);
        i += 1;
      }
      out.push(`<ul>${items.join('')}</ul>`);
      continue;
    }
    if (/^\s*\d+\.\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*\d+\.\s+/.test(lines[i])) {
        items.push(`<li>${renderInline(lines[i].replace(/^\s*\d+\.\s+/, ''))}</li>`);
        i += 1;
      }
      out.push(`<ol>${items.join('')}</ol>`);
      continue;
    }
    if (!line.trim()) {
      i += 1;
      continue;
    }
    out.push(`<p>${renderInline(line)}</p>`);
    i += 1;
  }
  return out.join('');
}

function normalizeDescriptionToHtml(raw: string): string {
  if (!raw || !raw.trim()) return '';
  if (/<\/?(p|div|h[1-3]|ul|ol|li|pre|code|b|strong|i|em|u|s|br|blockquote)\b/i.test(raw)) {
    return sanitizeRichHtml(raw);
  }
  return sanitizeRichHtml(legacyMarkdownToHtml(raw));
}

export function stripHtmlToText(raw: string): string {
  if (!raw) return '';
  const parser = new DOMParser();
  const doc = parser.parseFromString(raw, 'text/html');
  return (doc.body.textContent ?? '').replace(/\u00a0/g, ' ');
}

export const MarkdownEditor: React.FC<MarkdownEditorProps> = ({
  value,
  onChange,
  readOnly = false,
  label = 'Описание задачи',
  placeholder = 'Опишите задачу, требования и ожидаемый результат...',
  emptyText = 'Описание пока не заполнено',
}) => {
  const editorRef = useRef<HTMLDivElement>(null);
  const lastEmittedValueRef = useRef<string | null>(null);

  const safeHtml = readOnly ? normalizeDescriptionToHtml(value) : '';

  useEffect(() => {
    if (readOnly) {
      lastEmittedValueRef.current = null;
      return;
    }
    const el = editorRef.current;
    if (!el) return;
    if (value === lastEmittedValueRef.current) {
      return;
    }
    el.innerHTML = normalizeDescriptionToHtml(value);
    lastEmittedValueRef.current = value;
  }, [value, readOnly]);

  const emitChangeFromDom = () => {
    const el = editorRef.current;
    if (!el) return;
    const plain = (el.textContent ?? '').replace(/\u00a0/g, ' ').trim();
    const cleaned = plain ? sanitizeRichHtml(el.innerHTML) : '';
    lastEmittedValueRef.current = cleaned;
    onChange(cleaned);
  };

  const handleBlur = () => {
    const el = editorRef.current;
    if (el) {
      const plain = (el.textContent ?? '').replace(/\u00a0/g, ' ').trim();
      if (!plain && el.innerHTML) {
        el.innerHTML = '';
      }
    }
    emitChangeFromDom();
  };

  const applyCommand = (command: string, commandValue?: string) => {
    if (readOnly || !editorRef.current) return;
    editorRef.current.focus();
    document.execCommand(command, false, commandValue);
    emitChangeFromDom();
  };

  const insertCodeBlock = () => {
    if (readOnly || !editorRef.current) return;
    editorRef.current.focus();
    const sel = window.getSelection();
    const selectedText = sel && sel.toString() ? sel.toString() : 'код или команда';
    document.execCommand(
      'insertHTML',
      false,
      `<pre><code>${escapeHtml(selectedText)}</code></pre><p><br></p>`
    );
    emitChangeFromDom();
  };

  const handlePaste = (e: React.ClipboardEvent<HTMLDivElement>) => {
    if (readOnly) return;
    e.preventDefault();
    const text = e.clipboardData.getData('text/plain');
    if (text) {
      document.execCommand('insertText', false, text);
      emitChangeFromDom();
    }
  };

  const toolbarBtnClass =
    'flex h-9 items-center gap-1.5 rounded-lg px-2.5 text-xs font-medium text-neutral-700 hover:bg-neutral-100 dark:text-neutral-200 dark:hover:bg-neutral-800';

  return (
    <div className="overflow-hidden rounded-2xl border border-neutral-200/80 bg-white dark:border-neutral-800 dark:bg-surface-dark">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-neutral-200/70 bg-neutral-50/70 px-3.5 py-2.5 dark:border-neutral-800 dark:bg-surface-darkSubtle/60">
        <span className="flex items-center gap-2 text-xs font-semibold uppercase tracking-wide text-neutral-500 dark:text-neutral-400">
          {label}
          {readOnly && (
            <span className="inline-flex items-center gap-1 rounded-md bg-neutral-200/80 px-2 py-0.5 text-[11px] font-medium normal-case text-neutral-600 dark:bg-neutral-800 dark:text-neutral-400">
              <Lock className="h-3 w-3" />
              Только чтение
            </span>
          )}
        </span>
      </div>

      {!readOnly && (
        <div className="flex flex-wrap items-center gap-1 border-b border-neutral-200/70 bg-white px-3 py-2 dark:border-neutral-800 dark:bg-surface-dark">
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('bold')} title="Жирный" className={toolbarBtnClass}>
            <Bold className="h-4 w-4" /><span>Жирный</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('italic')} title="Курсив" className={toolbarBtnClass}>
            <Italic className="h-4 w-4" /><span>Курсив</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('underline')} title="Подчёркнутый" className={toolbarBtnClass}>
            <Underline className="h-4 w-4" />
          </button>
          <div className="mx-1 h-5 w-px bg-neutral-200 dark:bg-neutral-800" />
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('formatBlock', 'H2')} title="Заголовок" className={toolbarBtnClass}>
            <Heading2 className="h-4 w-4" /><span>Заголовок</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('formatBlock', 'P')} title="Обычный текст" className={toolbarBtnClass}>
            <Type className="h-4 w-4" /><span>Текст</span>
          </button>
          <div className="mx-1 h-5 w-px bg-neutral-200 dark:bg-neutral-800" />
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('insertUnorderedList')} title="Маркированный список" className={toolbarBtnClass}>
            <List className="h-4 w-4" /><span>Список</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('insertOrderedList')} title="Нумерованный список" className={toolbarBtnClass}>
            <ListOrdered className="h-4 w-4" /><span>Нумерация</span>
          </button>
          <div className="mx-1 h-5 w-px bg-neutral-200 dark:bg-neutral-800" />
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={insertCodeBlock} title="Блок кода" className={toolbarBtnClass}>
            <Code2 className="h-4 w-4" /><span>Код</span>
          </button>
          <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => applyCommand('removeFormat')} title="Сбросить форматирование" className={toolbarBtnClass}>
            <Eraser className="h-4 w-4" />
          </button>
        </div>
      )}

      {readOnly ? (
        safeHtml ? (
          <div
            className="rich-editor-content min-h-[140px] px-4 py-3.5 text-sm leading-relaxed text-neutral-800 dark:text-neutral-200"
            dangerouslySetInnerHTML={{ __html: safeHtml }}
          />
        ) : (
          <p className="min-h-[100px] px-4 py-3.5 text-sm italic text-neutral-400 dark:text-neutral-500">
            {emptyText}
          </p>
        )
      ) : (
        <div
          ref={editorRef}
          contentEditable
          suppressContentEditableWarning
          role="textbox"
          aria-multiline="true"
          data-placeholder={placeholder}
          onInput={emitChangeFromDom}
          onBlur={handleBlur}
          onPaste={handlePaste}
          className="rich-editor-content min-h-[168px] max-h-[360px] overflow-y-auto px-4 py-3.5 text-sm leading-relaxed text-neutral-900 focus:outline-none dark:text-neutral-100"
        />
      )}
    </div>
  );
};
