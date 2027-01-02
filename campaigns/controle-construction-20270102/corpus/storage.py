"""The version 1 archive is retained across tariff upgrades."""
import json
import os
import tempfile
from pathlib import Path
from datetime import datetime
from dataclasses import asdict
from domain import Book, Event, Receipt, CorruptSnapshot
from ingest import unique_pairs

VERSION = 1


def encode_row(row: Receipt) -> dict:
    item = asdict(row)
    item["event"]["instant"] = row.event.instant.isoformat()
    return item


def decode_row(item: dict) -> Receipt:
    if set(item) != {"event", "sequence", "charge"}:
        raise CorruptSnapshot("unexpected row shape")
    event = dict(item["event"])
    event["instant"] = datetime.fromisoformat(event["instant"])
    if type(item["charge"]) is not int:
        raise CorruptSnapshot("charge must be an integer")
    if type(item["sequence"]) is not int:
        raise CorruptSnapshot("sequence must be an integer")
    return Receipt(
        item["sequence"],
        Event(**event),
        item["charge"],
    )


def dumps(book: Book) -> str:
    payload = {
        "version": VERSION,
        "sequence": book.sequence,
        "receipts": [encode_row(row) for row in book.receipts],
    }
    return json.dumps(
        payload,
        sort_keys=True,
        ensure_ascii=False,
        allow_nan=False,
        separators=(",", ":"),
    ) + "\n"


def _restore(payload):
    if not isinstance(payload, dict):
        raise CorruptSnapshot("object expected")
    if payload.get("version") != VERSION:
        raise CorruptSnapshot("archive version")
    if not isinstance(payload.get("receipts"), list):
        raise CorruptSnapshot("receipt list missing")
    book = Book()
    keys = set()
    for item in payload["receipts"]:
        row = decode_row(item)
        if row.sequence != book.sequence + 1:
            raise CorruptSnapshot("non-contiguous journal")
        if row.key in keys:
            raise CorruptSnapshot("repeated event")
        keys.add(row.key)
        book.sequence = row.sequence
        book.receipts.append(row)
    if type(payload.get("sequence")) is not int:
        raise CorruptSnapshot("invalid sequence")
    if book.sequence != payload["sequence"]:
        raise CorruptSnapshot("inconsistent sequence")
    return book


def loads(raw: str) -> Book:
    try:
        return _restore(json.loads(raw, object_pairs_hook=unique_pairs))
    except CorruptSnapshot:
        raise
    except (ValueError, KeyError, TypeError) as err:
        raise CorruptSnapshot("invalid archive") from err


def load(path: Path) -> Book:
    return loads(path.read_text(encoding="utf-8"))


def save(path: Path, book: Book):
    data = dumps(book)
    staged = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=path.parent,
            prefix=path.name + ".",
            delete=False,
        ) as file:
            staged = Path(file.name)
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        staged.replace(path)
    finally:
        if staged is not None:
            staged.unlink(missing_ok=True)
