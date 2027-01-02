"""Read-only administrative views. Export format is independent of partner CSV."""
import json
from collections import Counter
from datetime import timezone
from domain import Book, Statement
from money import as_euros


def totals(book: Book):
    balances = Counter()
    counts = Counter()
    for row in book.receipts:
        balances[row.event.account] += row.charge
        counts[row.event.account] += 1
    return [
        {
            "account": name,
            "count": counts[name],
            "balance": as_euros(balances[name]),
        }
        for name in sorted(counts)
    ]


def distribution(book: Book, account=None):
    """Break down all historical events by recorded time and type."""
    by_hour = Counter()
    by_kind = Counter()
    by_zone = Counter()
    rows = book.receipts if account is None else book.history(account)
    for row in rows:
        event = row.event
        by_hour[event.instant.astimezone(timezone.utc).hour] += 1
        by_kind[event.kind] += 1
        if event.kind != "void":
            by_zone[event.zone] += 1
    return {
        "hours_utc": [by_hour[h] for h in range(24)],
        "kinds": dict(sorted(by_kind.items())),
        "zones": dict(sorted(by_zone.items())),
    }


def history_page(book: Book, account: str, after=0, size=50):
    if not 0 <= after <= book.sequence:
        raise ValueError("invalid cursor")
    if not 0 < size <= 100:
        raise ValueError("invalid page size")
    items = []
    cursor = None
    for row in book.history(account):
        if row.sequence <= after:
            continue
        if len(items) == size:
            cursor = items[-1]["seq"]
            break
        items.append({
            "seq": row.sequence,
            "id": row.event.event_id,
            "parcel": row.event.parcel,
            "charged": as_euros(row.charge),
        })
    return {"items": items, "next": cursor}


def detail(statement: Statement):
    groups = []
    for group in statement.groups:
        groups.append({
            "parcel": group.parcel,
            "event_count": group.count,
            "amount": as_euros(group.balance),
            "last_day": group.last_day.isoformat(),
        })
    return {
        "account": statement.account,
        "period": statement.month,
        "settle_on": statement.due.isoformat(),
        "total": as_euros(statement.total),
        "shares": list(map(as_euros, statement.shares)),
        "groups": groups,
    }


def dump(value) -> str:
    return json.dumps(
        value,
        sort_keys=True,
        ensure_ascii=False,
        allow_nan=False,
        indent=2,
    ) + "\n"
