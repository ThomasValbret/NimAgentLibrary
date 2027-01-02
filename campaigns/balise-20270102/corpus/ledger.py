"""Apply gateway operations in the order received."""
from typing import Iterable
from domain import Book, Event, Receipt, Conflict, InvalidEvent
from tariffs import price


def apply_batch(book: Book, events: Iterable[Event]) -> list[Receipt]:
    """Append receipts and return only those created by this batch."""
    added = []
    for event in events:
        if any(row.event.event_id == event.event_id for row in book.receipts):
            continue
        if event.kind == "void":
            original = book.lookup(event.account, event.reference)
            if original is None:
                raise InvalidEvent("missing original")
            charge = -original.event.cents
        else:
            charge = price(event)
        book.sequence += 1
        row = Receipt(book.sequence, event, charge)
        book.receipts.append(row)
        added.append(row)
    return added
