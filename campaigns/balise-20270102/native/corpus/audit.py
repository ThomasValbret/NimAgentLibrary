"""Read-only checks on historical books, including books created before R2."""
from collections import Counter
from dataclasses import dataclass
from typing import Iterator
from domain import Book, Statement


@dataclass(frozen=True)
class Finding:
    sequence: int
    code: str
    event_id: str = ""


def find_issues(book: Book) -> Iterator[Finding]:
    keys = {}
    cancelled = set()
    for index, row in enumerate(book.receipts, start=1):
        event = row.event
        if row.sequence != index:
            yield Finding(index, "sequence", event.event_id)
        if row.key in keys:
            yield Finding(index, "duplicate", event.event_id)
        if event.kind == "void":
            target = event.account, event.reference
            if target not in keys:
                yield Finding(index, "missing-reference", event.event_id)
            elif target in cancelled:
                yield Finding(index, "duplicate-void", event.event_id)
            else:
                previous = keys[target]
                if previous.event.parcel != event.parcel:
                    yield Finding(index, "wrong-parcel", event.event_id)
                if previous.event.kind == "void":
                    yield Finding(index, "void-of-void", event.event_id)
                if row.charge + previous.charge:
                    yield Finding(index, "unbalanced-void", event.event_id)
            cancelled.add(target)
        elif event.kind not in {"deliver", "return"}:
            yield Finding(index, "unknown-kind", event.event_id)
        elif row.charge < 0:
            yield Finding(index, "negative-charge", event.event_id)
        keys[row.key] = row
    if len(book.receipts) != book.sequence:
        yield Finding(book.sequence, "length")


def counts(book: Book):
    result = Counter(item.code for item in find_issues(book))
    return dict(sorted(result.items()))


def check_statement(statement: Statement) -> list[str]:
    issues = []
    group_total = 0
    parcels = set()
    for group in statement.groups:
        if group.parcel in parcels:
            issues.append("duplicate parcel")
        parcels.add(group.parcel)
        if group.count < 1:
            issues.append("invalid count")
        group_total += group.balance
    if group_total != statement.total:
        issues.append("groups out of balance")
    if sum(statement.shares) != statement.total:
        issues.append("shares out of balance")
    return issues


def reconcile(book: Book, statements):
    """Compare a collection of complete statements with an entire archive."""
    booked = Counter()
    reported = Counter()
    months = set()
    for row in book.receipts:
        booked[row.event.account] += row.charge
    for statement in statements:
        key = statement.account, statement.month
        if key in months:
            raise ValueError("month supplied twice")
        months.add(key)
        reported[statement.account] += statement.total
    gaps = {}
    for account in sorted(booked.keys() | reported.keys()):
        delta = booked[account] - reported[account]
        if delta:
            gaps[account] = delta
    return gaps
