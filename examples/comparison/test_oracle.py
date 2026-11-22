"""Run development controls through the installed SDK confinement CLI."""
import argparse
import os
from pathlib import Path
from verify import preflight

if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("gateway", type=Path)
    cli.add_argument("receipts", type=Path)
    args = cli.parse_args()
    os.environ["NIMAGENT_PREFLIGHT_HOST_ONLY"] = "synthetic-control"
    raise SystemExit(preflight(args.gateway.resolve(),args.receipts.resolve()))
