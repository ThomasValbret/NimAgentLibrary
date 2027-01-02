"""Run a local operator command against the archive."""
import argparse
import sys
from dataclasses import asdict
from pathlib import Path

from reports import dump, history_page
from service import Service


def parser():
    top = argparse.ArgumentParser(prog="relais")
    top.add_argument("--config", type=Path, required=True)
    top.add_argument("--book", type=Path, required=True)
    commands = top.add_subparsers(dest="command", required=True)

    for name in ("submit", "preview"):
        ingest = commands.add_parser(name)
        ingest.add_argument("events", type=Path)
        ingest.add_argument(
            "--format",
            choices=("jsonl", "csv"),
            default="jsonl",
        )

    export = commands.add_parser("export")
    export.add_argument("account")
    export.add_argument("month")
    export.add_argument(
        "--format",
        choices=("csv", "json"),
        default="csv",
    )

    verify = commands.add_parser("verify")
    verify.add_argument("--month")
    commands.add_parser("summary")

    history = commands.add_parser("history")
    history.add_argument("account")
    history.add_argument("--after", type=int, default=0)
    history.add_argument("--size", type=int, default=50)

    return top


def dispatch(options, service):
    name = options.command
    if name in {"preview", "submit"}:
        with options.events.open("r", encoding="utf-8-sig", newline="") as source:
            if name == "preview":
                summary = service.preview(source, options.format)
            else:
                summary = service.submit(source, options.format)
                service.store(options.book)
        return dump(asdict(summary))
    if name == "export":
        return service.export(
            options.account,
            options.month,
            options.format,
        )
    if name == "history":
        page = history_page(
            service.book,
            options.account,
            options.after,
            options.size,
        )
        return dump(page)
    if name == "summary":
        return dump(service.summary())
    if name == "verify":
        return dump(service.verify(options.month))
    raise ValueError("unknown command")


def main(argv=None):
    options = parser().parse_args(argv)
    try:
        service = Service.open(options.config, options.book)
        output = dispatch(options, service)
    except (KeyError, OSError, ValueError) as error:
        print(f"relais: {error}", file=sys.stderr)
        return 2
    sys.stdout.write(output)
    return 0


if __name__ == "__main__":
    sys.exit(main())
