"""Customer statements and partner-facing CSV output."""
from collections import defaultdict
from datetime import timezone
from calendar_rules import due_date
from domain import Book, Group, Plan, Statement
from money import allocate, as_euros


def build(book: Book, plan: Plan, month: str) -> Statement:
    rows = defaultdict(list)
    for receipt in book.history(plan.account):
        stamp = receipt.event.instant.astimezone(timezone.utc)
        if stamp.strftime("%Y-%m") == month:
            rows[receipt.event.parcel].append(receipt)
    groups = []
    for parcel, receipts in rows.items():
        balance = sum(row.charge for row in receipts)
        if not balance:
            continue
        groups.append(Group(
            parcel,
            len(receipts),
            balance,
            receipts[-1].event.instant.date(),
        ))
    total = sum(g.balance for g in groups)
    return Statement(
        plan.account,
        month,
        tuple(groups),
        total,
        tuple(allocate(total, plan.weights)),
        due_date(month, plan.holidays),
    )


def to_csv(statement: Statement) -> str:
    result = ["parcel,count,amount,last_day"]
    for row in statement.groups:
        result.append(f"{row.parcel},{row.count},{as_euros(row.balance)},{row.last_day}")
    return "\n".join(result) + "\n"
