"""Decode the supplier's JSONL and CSV envelopes."""
import csv
import json
from datetime import datetime
from typing import Iterable, Iterator
from domain import Event, InvalidEvent
from money import parse_cents

REQUIRED = (
    "account",
    "event_id",
    "parcel",
    "kind",
    "instant",
    "zone",
    "grams",
    "amount",
)
OPTIONAL = ("reference",)
ALLOWED = frozenset(REQUIRED + OPTIONAL)


class BadRow(ValueError):
    def __init__(self, number, reason):
        self.number = number
        self.reason = reason
        super().__init__(f"row {number}: {reason}")


def unique_pairs(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError(f"duplicate key {key}")
        result[key] = value
    return result


def text(value):
    if not isinstance(value, str):
        raise ValueError("expected text")
    if "\x00" in value:
        raise ValueError("invalid text")
    return value


def weight(raw):
    if type(raw) is int:
        return raw
    if isinstance(raw, str) and raw.isascii() and raw.isdecimal():
        return int(raw)
    raise ValueError("expected decimal grams")


def decode(row: dict) -> Event:
    if not isinstance(row, dict):
        raise ValueError("record must be an object")
    missing = set(REQUIRED) - row.keys()
    if missing:
        raise ValueError("missing " + ", ".join(sorted(missing)))
    if row.keys() - ALLOWED:
        raise ValueError("unexpected field")
    return Event(
        account=text(row["account"]),
        event_id=text(row["event_id"]),
        parcel=text(row["parcel"]),
        kind=text(row["kind"]),
        instant=datetime.fromisoformat(text(row["instant"])),
        zone=text(row["zone"]),
        grams=weight(row["grams"]),
        cents=parse_cents(row["amount"]),
        reference=text(row.get("reference", "")),
    )


def json_lines(lines: Iterable[str]) -> Iterator[Event]:
    for number, line in enumerate(lines, start=1):
        if line.strip() == "":
            continue
        try:
            raw = json.loads(line, object_pairs_hook=unique_pairs)
            yield decode(raw)
        except (ValueError, TypeError) as err:
            raise BadRow(number, str(err)) from err


def csv_rows(lines: Iterable[str]) -> Iterator[Event]:
    reader = csv.DictReader(lines, delimiter=";", strict=True)
    names = reader.fieldnames or []
    if len(set(names)) != len(names):
        raise BadRow(1, "duplicate header")
    if set(REQUIRED) - set(names) or set(names) - ALLOWED:
        raise BadRow(1, "unexpected header")
    try:
        for record in reader:
            try:
                yield decode(record)
            except (ValueError, TypeError) as err:
                raise BadRow(reader.line_num, str(err)) from err
    except csv.Error as err:
        raise BadRow(reader.line_num, str(err)) from err


def decode_stream(lines: Iterable[str], format: str):
    if format == "jsonl":
        return json_lines(lines)
    if format == "csv":
        return csv_rows(lines)
    raise ValueError("unsupported format")


def check_records(records: Iterable[Event], known_accounts):
    known = frozenset(known_accounts)
    for event in records:
        if event.account not in known:
            raise InvalidEvent("unconfigured account")
        yield event
