"""Petit client local, importable sans effet."""
import argparse
import json
import sys
from lecture import charger
from manifeste import produire
from exploitation import indicateurs


def main(args=None, sortie=None):
    cli = argparse.ArgumentParser(description="Escale, exploitation des navettes lacustres")
    cli.add_argument("commande", choices=("embarquer", "stats"))
    cli.add_argument("chemin")
    options = cli.parse_args(args)
    service = charger(options.chemin)
    cible = sys.stdout if sortie is None else sortie
    if options.commande == "stats":
        cible.write(json.dumps(indicateurs(service), ensure_ascii=False) + "\n")
    else:
        cible.write(produire(service))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
