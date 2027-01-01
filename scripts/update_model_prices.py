"""Public USD text-token quotes. Does not read credentials or make inference calls."""
import argparse
from datetime import datetime, timezone
import json
import math
import os
from pathlib import Path
import re
import sys
import tempfile
import time
from urllib.request import Request, urlopen


SOURCES = {
    "litellm": "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json",
    "models.dev": "https://models.dev/api.json",
    "allmodels": "https://api.allmodels.io/or/endpoints",
}


def fetch(url):
    with urlopen(Request(url, headers={"User-Agent": "NimAgentLibrary-price-updater/1.0"}), timeout=30) as response:
        if not response.url.startswith("https://"):
            raise ValueError("unexpected redirect")
        raw = response.read(32 * 1024 * 1024 + 1)
        if len(raw) > 32 * 1024 * 1024:
            raise ValueError("catalogue too large")
        return json.loads(raw)


def collect(catalogues):
    rows = {}
    counts = dict.fromkeys(SOURCES, 0)

    def add(source, provider, name, threshold, rates, scale=1):
        if not re.fullmatch(r"[a-zA-Z0-9._:/+-]{1,240}", name):
            return
        if None in rates[:2]:
            return
        values = [round(float(x) * scale, 10) if x is not None else None for x in rates]
        if any(x is not None and (not math.isfinite(x) or not 0 <= x <= 1e6) for x in values):
            raise ValueError("invalid rate")
        if not isinstance(threshold, int) or not 0 <= threshold <= 1_000_000_000:
            raise ValueError("invalid threshold")
        key = (provider, name)
        if key not in rows or rows[key]["source"] != source:
            rows[key] = {"source": source, "tiers": {}}
        rows[key]["tiers"][threshold] = values
        counts[source] += 1

    for name, info in catalogues["litellm"].items():
        family = info.get("litellm_provider")
        if family not in ("openai", "anthropic", "gemini") or info.get("mode") not in (
                "chat", "responses", "completion"):
            continue
        name = name.removeprefix(family + "/")
        fields = ["input_cost_per_token", "output_cost_per_token", "cache_read_input_token_cost"]
        for key in info:
            match = re.fullmatch(r"input_cost_per_token(?:_above_(\d+)k_tokens)?", key)
            if match:
                suffix = key[len(fields[0]):]
                add("litellm", family, name, int(match[1] or 0) * 1000,
                    [info.get(field + suffix) for field in fields], 1_000_000)
    for family, provider in [("google", "gemini"), ("anthropic", "anthropic"), ("openai", "openai")]:
        for name, info in catalogues["models.dev"][family]["models"].items():
            cost = info.get("cost") or {}
            if cost.get("input") is None or cost.get("output") is None:
                continue
            tiers = [(0, cost)]
            for row in cost.get("tiers", []):
                if row["tier"]["type"] == "context":
                    tiers.append((row["tier"]["size"], row))
            if len(tiers) == 1 and cost.get("context_over_200k"):
                tiers.append((200_000, cost["context_over_200k"]))
            for size, row in tiers:
                add("models.dev", provider, name, size,
                    [row.get(k) for k in ("input", "output", "cache_read")])
    # A model-wide minimum is not evidence of which provider served a request.
    aliases = {}
    seen = set()
    for info in catalogues["allmodels"]["data"]:
        model = info["model_id"]
        tag = info["tag"].lower()
        family = "allmodels/" + tag
        if not re.fullmatch(r"[a-z0-9._-]{1,80}", tag) or (tag, model) in seen:
            raise ValueError("ambiguous endpoint")
        seen.add((tag, model))
        for alias in (tag, info["provider_name"].lower()):
            if aliases.setdefault(alias, tag) != tag:
                raise ValueError("ambiguous provider alias")
        prices = info.get("pricing") or {}
        rates = ("prompt", "completion", "input_cache_read")
        add("allmodels", family, model, 0, [prices.get(k) for k in rates], 1_000_000)
        for tier in prices.get("overrides", []):
            minimum = tier["min_prompt_tokens"]
            add("allmodels", family, model, minimum - 1,
                [tier.get(k, prices.get(k)) for k in rates], 1_000_000)
    if not all(counts.values()):
        raise ValueError("incomplete upstream catalogue")
    result = {}
    for (provider, name), row in sorted(rows.items()):
        if 0 not in row["tiers"]:
            continue
        result.setdefault(provider, {})[name] = [row["source"]] + [
            [size, *values] for size, values in sorted(row["tiers"].items())]
    for provider in ("openai", "gemini", "anthropic"):
        if len(result[provider]) < 5:
            raise ValueError("missing provider data")
    return result, aliases


def update(target):
    models, aliases = collect({key: fetch(url) for key, url in SOURCES.items()})
    payload = {"schema": 1, "date": datetime.now(timezone.utc).date().isoformat(),
               "unit": "USD/1M", "models": models, "aliases": aliases}
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False, mode="w") as out:
        path = Path(out.name)
        try:
            json.dump(payload, out, sort_keys=True, allow_nan=False, separators=(",", ":"))
            out.write("\n")
            out.flush()
            os.fsync(out.fileno())
            out.close()
            os.replace(path, target)
        finally:
            out.close()
            path.unlink(missing_ok=True)
    print(target, {key: len(rows) for key, rows in models.items()}, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path(os.environ.get(
        "APPDATA" if os.name == "nt" else "XDG_CONFIG_HOME") or Path.home() / ".config")
        / "nimagent" / "prices.json")
    parser.add_argument("--watch-hours", type=int, default=0, help="0 for a single update")
    args = parser.parse_args()
    if not 0 <= args.watch_hours <= 8760:
        parser.error("invalid refresh interval")
    while True:
        try:
            update(args.output)
        except Exception as exc:
            print("Price update failed, keeping previous file.", type(exc).__name__, file=sys.stderr)
            if not args.watch_hours:
                sys.exit(1)
        if not args.watch_hours:
            break
        time.sleep(args.watch_hours * 3600)
