"""Утилита генерации CSV (UTF-8 с BOM, разделитель ';') для Excel / LibreOffice."""
from __future__ import annotations

import csv
import io
from typing import Iterable, Sequence

from fastapi.responses import Response


def build_csv_response(filename: str, headers: Sequence[str], rows: Iterable[Sequence[object]]) -> Response:
    buf = io.StringIO()
    buf.write("\ufeff")
    writer = csv.writer(buf, delimiter=";", quoting=csv.QUOTE_MINIMAL)
    writer.writerow(headers)
    for row in rows:
        cleaned = []
        for val in row:
            s = "" if val is None else str(val).replace("\r\n", " ").replace("\n", " ")
            # Защита от CSV-инъекций формул в Excel
            if s and s[0] in ("=", "+", "-", "@"):
                s = "'" + s
            cleaned.append(s)
        writer.writerow(cleaned)
    return Response(
        content=buf.getvalue().encode("utf-8"),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )
