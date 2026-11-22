"""
Серверный санитайзер HTML для описаний задач (защита от Stored XSS).
Использует только стандартную библиотеку Python (без внешних зависимостей).
Разрешает строго ограниченный список тегов форматирования и полностью удаляет
любые HTML-атрибуты (onclick, onerror, style, href и т.п.) и опасные теги.
"""
from __future__ import annotations

import html
from html.parser import HTMLParser

ALLOWED_TAGS = frozenset({
    "p", "br", "b", "strong", "i", "em", "u", "s", "strike",
    "h1", "h2", "h3", "ul", "ol", "li", "pre", "code", "blockquote", "div", "span",
})

VOID_TAGS = frozenset({"br"})

DROP_CONTENT_TAGS = frozenset({
    "script", "style", "iframe", "object", "embed", "svg", "math",
    "noscript", "template", "head", "title", "link", "meta",
})


class _StrictHtmlSanitizer(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._parts: list[str] = []
        self._open_stack: list[str] = []
        self._drop_depth: int = 0

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if t in DROP_CONTENT_TAGS:
            self._drop_depth += 1
            return
        if self._drop_depth > 0:
            return
        if t in ALLOWED_TAGS:
            if t in VOID_TAGS:
                self._parts.append(f"<{t}>")
            else:
                self._parts.append(f"<{t}>")
                self._open_stack.append(t)

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if self._drop_depth > 0:
            return
        if t in VOID_TAGS:
            self._parts.append(f"<{t}>")

    def handle_endtag(self, tag: str) -> None:
        t = tag.lower()
        if t in DROP_CONTENT_TAGS:
            if self._drop_depth > 0:
                self._drop_depth -= 1
            return
        if self._drop_depth > 0:
            return
        if t in ALLOWED_TAGS and t not in VOID_TAGS and t in self._open_stack:
            while self._open_stack:
                top = self._open_stack.pop()
                self._parts.append(f"</{top}>")
                if top == t:
                    break

    def handle_data(self, data: str) -> None:
        if self._drop_depth > 0:
            return
        self._parts.append(html.escape(data, quote=False))

    def get_result(self) -> str:
        while self._open_stack:
            top = self._open_stack.pop()
            self._parts.append(f"</{top}>")
        return "".join(self._parts)


class _TextExtractor(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._chunks: list[str] = []
        self._drop_depth: int = 0

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag.lower() in DROP_CONTENT_TAGS:
            self._drop_depth += 1

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() in DROP_CONTENT_TAGS and self._drop_depth > 0:
            self._drop_depth -= 1

    def handle_data(self, data: str) -> None:
        if self._drop_depth == 0:
            self._chunks.append(data)

    def get_text(self) -> str:
        return "".join(self._chunks).replace("\u00a0", " ")


def sanitize_rich_html(raw: str) -> str:
    """Очищает HTML-описание задачи от любых потенциально опасных тегов и атрибутов."""
    if not raw:
        return ""
    parser = _StrictHtmlSanitizer()
    parser.feed(raw)
    parser.close()
    return parser.get_result().strip()


def strip_html_to_text(raw: str) -> str:
    """Извлекает чистый текст из HTML для проверки непустоты описания."""
    if not raw:
        return ""
    extractor = _TextExtractor()
    extractor.feed(raw)
    extractor.close()
    return extractor.get_text()
