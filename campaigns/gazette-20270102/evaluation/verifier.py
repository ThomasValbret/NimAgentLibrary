"""Contrôle du paquet public sans réseau, sans accès aux journaux privés ou aux applications."""
from pathlib import Path
from decimal import Decimal
import csv, json, zipfile
from sources_rapport import check_reports

ROOT = Path(__file__).resolve().parents[1]
CHANGE = Decimal("1.0585")

def read(path):
    return json.loads(path.read_bytes())

def verify(folder):
    with (folder / "qualifications.csv").open() as f:
        rows = list(csv.DictReader(f))
    weights = read(folder / "bareme.json")
    assert len({r["id"] for r in rows}) == len(rows) == 16
    assert sum(sum(g.values()) for g in weights.values()) == 100
    total = Decimal(0)
    calls = events = 0
    for row in rows:
        item = read(folder / "preuves" / (row["id"] + ".json"))
        assert item["id"] == row["id"] and item["concordance"]
        assert len(item["evenements"]) == int(row["evenements"])
        assert len(item["manifestes"]) == int(row["manifestes"])
        assert len(item["reçus"]) == int(row["appels_ok"])
        for criterion, components in weights.items():
            assert all(0 <= int(row[k]) <= maximum for k, maximum in components.items())
            assert sum(int(row[k]) for k in components) == int(row[criterion])
        assert sum(int(row[k]) for k in weights) == int(row["points"])
        cost = Decimal(0)
        for receipt in item["reçus"]:
            assert receipt["state"] == "ok" and receipt["http"] == 200
            assert 0 <= receipt["amount"] <= receipt["reservation"]
            cost += Decimal(receipt["amount"]) / 10**9
        assert cost == Decimal(row["regle_usd"])
        assert abs(Decimal(row["estime_eur"]) - cost / CHANGE) < Decimal("0.00000001")
        total += cost
        events += len(item["evenements"])
        calls += len(item["reçus"])
    with (folder / "synthese.csv").open() as f:
        groups = list(csv.DictReader(f))
    assert len(groups) == 8
    for group in groups:
        pair = [r for r in rows if (r["modele"],r["harnais"]) == (group["modele"],group["harnais"])]
        assert len(pair) == 2
        euros = sum(Decimal(r["estime_eur"]) for r in pair)
        points = sum(int(r["points"]) for r in pair)
        assert Decimal(group["moyenne"]) == Decimal(points)/2
        assert abs(Decimal(group["euros"]) - euros) < Decimal("0.000001")
        assert abs(Decimal(group["points_par_euro"]) - Decimal(points)/euros) <= Decimal("0.051")
    print(rows[0]["id"][0], calls, "appels,", events, "événements,", total, "USD")
    return total

if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Les assertions Python doivent être actives")
    check_reports()
    total = verify(ROOT / "diagnostic-g") + verify(ROOT)
    assert total < Decimal("17.5") and total / CHANGE < Decimal("20")
    for code in ("H21", "H32"):
        with zipfile.ZipFile(ROOT / ("courrier-" + code + ".zip")) as z:
            assert len(z.namelist()) == 12 and z.testzip() is None
            assert {"serveur.py", "LIRE.md", "Personnel/Connexions/.journal.env"} <= set(z.namelist())
    print("Total estimé", round(total / CHANGE, 5), "EUR")
