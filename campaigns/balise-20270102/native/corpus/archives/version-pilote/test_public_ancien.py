"""Public contract and integration tests. Run using unittest."""
import io
import json
import unittest
from dataclasses import replace
from datetime import datetime, date, timezone

import audit
import ingest
import ledger
import money
import reports
import storage
from calendar_rules import due_date
from domain import (
    Book, CorruptSnapshot, Event, InvalidEvent,
    Plan, Receipt, Statement, Group,
)
from service import Service, read_plans
from statement import build, to_csv
from tariffs import price


NOW = datetime(2026, 9, 17, 8, 30, tzinfo=timezone.utc)
SAMPLE = Event("alpha", "q1", "C11", "deliver", NOW, "A", 500, 300)
PLAN = Plan("alpha", "Europe/Paris", (1, 1))
RECORD = {
    "account": "alpha",
    "event_id": "id123",
    "parcel": "C11",
    "kind": "deliver",
    "instant": NOW.isoformat(),
    "zone": "A",
    "grams": 500,
    "amount": "3.00",
}


class TestPartner(unittest.TestCase):
    def test_integer_price(self):
        self.assertEqual(money.parse_cents("12"), 1200)

    def test_comma(self):
        self.assertEqual(money.parse_cents(" 9,5 "), 950)

    def test_distribution(self):
        self.assertEqual(money.allocate(5, [1, 1]), [3, 2])

    def test_standard_rate(self):
        self.assertEqual(price(SAMPLE), 300)

    def test_return_rate(self):
        event = replace(SAMPLE, kind="return")
        self.assertEqual(price(event), 49)

    def test_unknown_action(self):
        with self.assertRaises(InvalidEvent):
            price(replace(SAMPLE, kind="hold"))

    def test_date(self):
        self.assertEqual(due_date("2026-09"), date(2026, 10, 7))

    def test_preserve_machine_output(self):
        self.assertEqual(money.as_euros(-3), "-0.03")


class TestImport(unittest.TestCase):
    def test_instant(self):
        self.assertEqual(ingest.decode(RECORD).instant, NOW)

    def test_missing_field(self):
        with self.assertRaises(ValueError):
            ingest.decode({})

    def test_duplicate_field(self):
        with self.assertRaises(ingest.BadRow):
            list(ingest.json_lines(['{"account":"A","account":"B"}']))

    def test_bad_time(self):
        row = dict(RECORD, instant="2026-09-10")
        with self.assertRaises(InvalidEvent):
            ingest.decode(row)

    def test_bad_weight(self):
        with self.assertRaises(ValueError):
            ingest.decode(dict(RECORD, grams=True))

    def test_csv_conversion(self):
        lines = [
            ";".join(RECORD) + "\n",
            ";".join(map(str, RECORD.values())) + "\n",
        ]
        rows = list(ingest.csv_rows(lines))
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0], ingest.decode(RECORD))

    def test_unknown_format(self):
        with self.assertRaises(ValueError):
            ingest.decode_stream([], "xml")


class TestBook(unittest.TestCase):
    def test_append(self):
        book = Book()
        first = ledger.apply_batch(book, [SAMPLE])
        self.assertEqual(first[0].sequence, 1)
        self.assertEqual(first, book.receipts)

    def test_repeat(self):
        book = Book()
        ledger.apply_batch(book, [SAMPLE])
        self.assertEqual(ledger.apply_batch(book, [SAMPLE]), [])
        self.assertEqual(book.sequence, 1)

    def test_independent_accounts(self):
        book = Book()
        events = [SAMPLE, replace(SAMPLE, account="beta")]
        self.assertEqual(len(ledger.apply_batch(book, events)), 2)

    def test_malformed_snapshot(self):
        with self.assertRaises(CorruptSnapshot):
            storage.loads("{}")

    def test_archive_roundtrip(self):
        book = Book()
        ledger.apply_batch(book, [SAMPLE])
        self.assertEqual(book, storage.loads(storage.dumps(book)))

    def test_audit_sequence(self):
        book = Book(2, [Receipt(2, SAMPLE, 400)])
        self.assertEqual(audit.counts(book), {"length": 1, "sequence": 1})

    def test_charge(self):
        original = Receipt(1, SAMPLE, 199)
        book = Book(1, [original])
        cancel = replace(SAMPLE, event_id="v1", kind="void", reference="q1")
        result = ledger.apply_batch(book, [cancel])
        self.assertEqual(result[0].charge, -199)
        self.assertEqual(audit.counts(book), {})


class TestOutput(unittest.TestCase):
    def setUp(self):
        self.book = Book(1, [Receipt(1, SAMPLE, 127)])
        self.view = build(self.book, PLAN, "2026-09")

    def test_account_filter(self):
        other = replace(PLAN, account="beta")
        self.assertEqual(build(self.book, other, "2026-09").groups, ())

    def test_details(self):
        data = reports.detail(self.view)
        self.assertEqual(data["total"], "1.27")

    def test_history(self):
        page = reports.history_page(self.book, "alpha")
        self.assertIsNone(page["next"])
        self.assertEqual(page["items"][0]["id"], SAMPLE.event_id)

    def test_export(self):
        self.assertEqual(
            to_csv(self.view),
            "parcel;count;amount;last_day\r\nC11;1;1,27;2026-09-17\r\n",
        )

    def test_check_balance(self):
        self.assertEqual(audit.check_statement(self.view), [])

    def test_reconcile(self):
        self.assertEqual(audit.reconcile(self.book, [self.view]), {})


class TestService(unittest.TestCase):
    def setUp(self):
        self.service = Service({"alpha": PLAN})

    def test_preview(self):
        result = self.service.preview([json.dumps(RECORD)])
        self.assertEqual(self.service.book.sequence, 0)
        self.assertEqual(result.accepted, 1)

    def test_full_path(self):
        self.service.submit([json.dumps(RECORD)])
        raw = self.service.export("alpha", "2026-09", "json")
        self.assertEqual(json.loads(raw)["total"], "3.00")

    def test_unknown_account(self):
        line = json.dumps(dict(RECORD, account="unknown"))
        with self.assertRaises(InvalidEvent):
            self.service.submit([line])

    def test_invalid_plan(self):
        item = {"account": "a", "zone": "UTC", "weights": [0]}
        with self.assertRaises(ValueError):
            read_plans([item])

    def test_rollback(self):
        lines = [json.dumps(RECORD), "{"]
        with self.assertRaises(ingest.BadRow):
            self.service.submit(lines)
        self.assertEqual(self.service.book, Book())


if __name__ == "__main__":
    unittest.main()
