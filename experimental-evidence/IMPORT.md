# Import des preuves publiées

Le script [import_published.py](import_published.py) lit les révisions figées de [source-refs.json](source-refs.json), reprend les arbres Git originaux, et prépare un commit exclusivement sur la branche `qa/consolidated-test-evidence`. Aucun essai ni appel à un fournisseur n'est exécuté.

- `omnitest/runs/` : arbres complets des exécutions attribuées à NimAgentLibrary d'après leur rapport original ; autres projets exclus.
- `nimagent-trees/`, `nimagent-blobs/` : objets Git des répertoires de preuves et des sources de harnais, par empreinte, sans duplication d'objets identiques.
- `index/` : inventaire, correspondance des révisions et fichiers, contrôles des manifestes, configurations déclarées, graphes observés, snapshots, descripteurs et champs qui varient entre agents d'une même campagne.
- `legacy/`, `planned/` : archives historiques et plans non exécutés séparés.

Les rapports et traces historiques restent inchangés. Les champs absents restent absents ; les empreintes des arbres importés sont vérifiées avant commit. La liste des chemins de collecte est dans le script. Les branches sont celles recensées au 28 décembre 2026 ; les révisions supplémentaires des essais sont récupérées lorsque leur SHA est publié. Les données non versionnées (archives locales privées, journaux non publiés, artefacts expirés) ne sont pas incluses. Aucun classement ni interprétation n'est ajouté.

Le workflow est limité à cette branche et à la modification du script ou de la liste des sources. Il ne modifie pas `main`.

Pour une exécution manuelle, dans un nouveau clone propre de la branche dédiée :

```sh
git clone --branch qa/consolidated-test-evidence --single-branch https://github.com/ThomasValbret/NimAgentLibrary.git nimagent-evidence
cd nimagent-evidence
python3 experimental-evidence/import_published.py
git diff --cached --stat
git commit -m "Archive published test evidence and factual harness indexes"
git push origin HEAD:refs/heads/qa/consolidated-test-evidence
```

Le script importe directement les objets dans l'index Git ; ne pas exécuter `git add -A` avant le commit. Les fichiers importés apparaissent dans un nouveau checkout de la révision résultante.
