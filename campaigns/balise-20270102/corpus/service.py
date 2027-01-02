"""API facade shared by the batch and CLI clients."""
from pathlib import Path
from datetime import date
from typing import Iterable
from zoneinfo import ZoneInfo
import json

import audit
import ingest
import ledger
import reports
import statement
import storage
from domain import Book, ImportSummary, Plan


def read_plans(config):
    if not isinstance(config, list):
        raise ValueError("list of plans required")
    plans = {}
    for item in config:
        if not isinstance(item, dict):
            raise ValueError("invalid plan")
        name = ingest.text(item["account"])
        if not name or name in plans:
            raise ValueError("duplicate or empty account")
        zone = ingest.text(item["zone"])
        ZoneInfo(zone)
        weights = tuple(item["weights"])
        if any(type(n) is not int or n < 0 for n in weights):
            raise ValueError("weights")
        if not sum(weights):
            raise ValueError("zero total weight")
        closed = tuple(date.fromisoformat(d) for d in item.get("closed", ()))
        plans[name] = Plan(name, zone, weights, closed)
    return plans


class Service:
    def __init__(self, plans, book=None):
        self.plans = dict(plans)
        self.book = Book() if book is None else book

    @classmethod
    def open(cls, config_path: Path, book_path: Path):
        raw = json.loads(
            config_path.read_text(encoding="utf-8"),
            object_pairs_hook=ingest.unique_pairs,
        )
        plans = read_plans(raw)
        book = storage.load(book_path) if book_path.exists() else Book()
        return cls(plans, book)

    def store(self, path: Path):
        storage.save(path, self.book)

    def submit(self, lines: Iterable[str], format="jsonl") -> ImportSummary:
        count = 0

        def checked():
            nonlocal count
            source = ingest.decode_stream(lines, format)
            for event in ingest.check_records(source, self.plans):
                count += 1
                yield event

        added = ledger.apply_batch(self.book, checked())
        return ImportSummary(
            count,
            len(added),
            sum(row.charge for row in added),
            self.book.sequence,
        )

    def preview(self, lines, format="jsonl"):
        simulation = Service(
            self.plans,
            Book(self.book.sequence, list(self.book.receipts)),
        )
        return simulation.submit(lines, format)

    def invoice(self, account, month):
        return statement.build(self.book, self.plans[account], month)

    def invoices(self, month):
        for account in sorted(self.plans):
            yield self.invoice(account, month)

    def export(self, account, month, format="csv"):
        result = self.invoice(account, month)
        if format == "csv":
            return statement.to_csv(result)
        if format == "json":
            return reports.dump(reports.detail(result))
        raise ValueError("unsupported format")

    def verify(self, month=None):
        result = {"archive": audit.counts(self.book)}
        if month:
            result["statements"] = {
                invoice.account: audit.check_statement(invoice)
                for invoice in self.invoices(month)
            }
        return result

    def handover(self, account, day):
        """Bordereau de remise du jour, au format CSV."""
        raise NotImplementedError("Balise V2")

    def summary(self):
        return {
            "sequence": self.book.sequence,
            "totals": reports.totals(self.book),
            "distribution": reports.distribution(self.book),
        }
