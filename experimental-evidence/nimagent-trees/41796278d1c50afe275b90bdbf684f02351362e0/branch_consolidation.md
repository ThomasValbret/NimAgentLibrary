# Consolidation des branches

Inventaire à la base `7cce6db1482e2144884de5ee0ada51821f54dde0`. 37 branches locales, 39 distantes, 52 noms distincts avec main. Les 51 noms historiques ont été retirés (36 références locales et 38 distantes). 33 noms ne comptaient que des têtes ancêtres. Pour les 18 autres, la comparaison des contenus a établi la reprise des capacités. Aucun transfert supplémentaire. Les trois noms à SHA distinct selon la portée étaient `feat/a1-goal-resume-ci`, `feat/a2-editing` et `feat/code-zero-compatible-provider`. Les worktrees et leurs index sont conservés, les anciens HEAD sont détachés à leur SHA. Aucune PR ouverte au retrait.

| Branche | Portée | SHA | Base commune | Commits propres | PR directe | Classe et apport conservé | Statut |
| --- | --- | --- | --- | ---: | --- | --- | --- |
| docs/qa-client-audit | LR | `3907b0533a396064b7bf504220a1eda6ca637a14` | `3907b0533` | 0 | — | A. Ancêtre. docs(qa): add client audit report and provisional NimAgents manual | supprimée |
| docs/v3r1-final-receipt | LR | `3c1abe172c9a8fc70e63a480b17063cd8ef23d33` | `4703a8354` | 1 | #16 | A. Arbre identique au squash 1ed44fc. | supprimée |
| feat/a1-goal-resume-ci | L | `4f448eb625e4ee6fa49afe6a12559a8fce02fc8f` | `4f448eb62` | 0 | #20 | A. Ancêtre. Record isolated A1 consumer and cross-process qualification | supprimée |
| feat/a1-goal-resume-ci | R | `41d3e0420a3710eace0363593c4f753e6592ddbe` | `41d3e0420` | 0 | #20 | A. Ancêtre. Merge pull request #23 from ThomasValbret/integration/a1-convergence | supprimée |
| feat/a2-editing | L | `8a31cd0441d1d66c178150107cc75737818f8c0f` | `8a31cd044` | 0 | #22 | A. Ancêtre. Record isolated A2 qualification and per-strategy measurements | supprimée |
| feat/a2-editing | R | `5bda68cb437a971ffff0976a8a06c4e0022ad281` | `5bda68cb4` | 0 | #22 | A. Ancêtre. Merge pull request #24 from ThomasValbret/integration/a2-convergence | supprimée |
| feat/ab-campaign-preflight | R | `f704bd717c63483a0b21f3b74de4bb0d8ced1928` | `f704bd717` | 0 | #25 | A. Ancêtre. Record installed-package qualification on merged main and offline campaign checks | supprimée |
| feat/autonomy-goals-v0 | LR | `02997d172313b85046ab7857a015e73d8e854d42` | `02997d172` | 0 | #19 | A. Ancêtre. Record Lot A1 external CI pass on the autonomy goals candidate. | supprimée |
| feat/b3-message-composition | R | `4ae36d29659078ff4970c3989ec7ca2a2ed7dc6a` | `4ae36d296` | 0 | #31 | A. Ancêtre. Record offline B3 fidelity qualification and baseline reproductions | supprimée |
| feat/code-zero-compatible-provider | L | `50d3450977330f69621d0f9b03d589287f831b10` | `50d345097` | 0 | #4 | A. Adaptateur compatible et télémétrie usage_costs, file persistante et ACK. Les noms Chiasme sont retirés. | supprimée |
| feat/code-zero-compatible-provider | R | `1aff804d19ee6061f70b31253c99c8debdc3803f` | `76be4e053` | 4 | #4 | A. Adaptateur compatible et télémétrie usage_costs, file persistante et ACK. Les noms Chiasme sont retirés. | supprimée |
| feat/context-selection-lab | R | `a102bc0312b335dbf7be1a7cb7c2822420dfd1e5` | `3b0a7d922` | 4 | — | A. Passages, relations et cartes durcies. Banc optionnel restauré via bf22665. | supprimée |
| feat/evidence-guided-adaptation | R | `a94a43e1b684f5487850748623864df368c9d0ed` | `a94a43e1b` | 0 | #29 | A. Ancêtre. Attach clean Docker qualification and installed consumer receipts | supprimée |
| feat/integrated-editing-pilot | R | `c17dad675e459a5dd3896f91d1580634beba4ea3` | `c17dad675` | 0 | #26 | A. Ancêtre. Record integrated pilot qualification, installed Linux runs and reproducible evidence | supprimée |
| feat/observation-corrections | R | `d07843c65f05e5360bebdc86a84385f75a291679` | `d07843c65` | 0 | #30 | A. Ancêtre. Record completed offline Docker qualification and durable log hashes | supprimée |
| feat/pilot-rolling-budget | R | `24887b4d31fa5a42cebc5dafeda0e389830a980b` | `24887b4d3` | 0 | #27 | A. Ancêtre. Record the six live pilot pairs and exclude the repository key file | supprimée |
| feat/run-result | L | `0b13ace6e756e0b2cd32e8166f08137a7142a719` | `0b13ace6e` | 0 | — | A. Ancêtre. fix(runtime): enforce SQLite resume boundary on projected journals and correlate HTTP captures | supprimée |
| feat/runtime-composition-events | LR | `42f585514d6d48d7f0bbdd8f37feeb9cf4164fbe` | `42f585514` | 0 | #37 | A. Ancêtre. Record the six live inference attempts and the durable two-process oracle | supprimée |
| feat/sdk-coherent-runtime | LR | `9d06c48dc12ee21634af6110eb1504d9b26d1c3f` | `9d06c48dc` | 0 | #8 | A. Ancêtre. docs(qa): pin final validated configuration fix and refresh measurements | supprimée |
| feat/sdk-simple-api | LR | `434e9c9736609ab865930eb9e2e92bf24f72fed5` | `434e9c973` | 0 | #5 | A. Ancêtre. feat(sdk): simplify tool construction and add typed runSync | supprimée |
| feat/sdk-tool-async-meta | LR | `de886e394684e2f4d2d229f19712e0048504dd05` | `de886e394` | 0 | #6 | A. Ancêtre. fix(tools): resolve void and nested Future aliases semantically | supprimée |
| feat/ten-edit-campaign | R | `7f697025fa2a1d4211f68031e262c4f9baf57ca4` | `7f697025f` | 0 | #28 | A. Ancêtre. Record 120 editing verdicts, provider holds and verified resource restoration | supprimée |
| feat/usage-cost-qa-projection | R | `a65dd61a7be968ffb3e415d8feb8c719cb725dae` | `a65dd61a7` | 0 | #33 | A. Ancêtre. Record offline qualification of the integrated Q&A projection | supprimée |
| fix/cli-results-model-selection | LR | `f615556041ea3e0cc6d037e314106749bae9112c` | `f61555604` | 0 | #9 | A. Ancêtre. docs(cli): deliver tested model guidance and real qualification evidence | supprimée |
| fix/gemini-usage-fidelity | R | `4a7eb6f2de48ac0012d040762de583ba7273c803` | `4a7eb6f2d` | 0 | #36 | A. Ancêtre. Record the 2026-11-25 agent handoff for the Gemini usage lot. | supprimée |
| fix/sdk-installation-guide | LR | `1f5aefe9ae4cccd6a2df3a954acef52401c5b1d9` | `1f5aefe9a` | 0 | #7 | A. Ancêtre. docs(packaging): pin the verified source snapshot and record evidence | supprimée |
| integration/a1-convergence | LR | `a911b02c3edd224a2eef0dbe8946edf75b2df442` | `a911b02c3` | 0 | #23 | A. Ancêtre. Supply SQLite to the pinned Linux qualification image | supprimée |
| integration/a2-convergence | R | `7d0e392cb87e09ccc7b939383d8f51afb1ae5a53` | `7d0e392cb` | 0 | #24 | A. Ancêtre. Record full offline convergence evidence for both integration candidates | supprimée |
| integration/stack-25-31 | R | `25a13e0141017e8e15449c80bb697915b04335a0` | `25a13e014` | 0 | #32 | A. Ancêtre. Close B3 fidelity review and document the integration of PRs 25 through 31 | supprimée |
| legal/private-sdk-interim-20261121 | R | `01b68ab49e83d47c363b5e35d1ec443417d33aab` | `01b68ab49` | 0 | #21 | A. Ancêtre. docs(legal): document provenance gaps and approval gates for interim license | supprimée |
| main | LR | `7cce6db1482e2144884de5ee0ada51821f54dde0` | `7cce6db14` | 0 | — | Référence de base | conservée |
| postv3/api-chain | LR | `84b4ae523577b44c759ec6fe01fa2d092c37e0b7` | `84b4ae523` | 0 | #17 | A. Ancêtre. Close out PR #17 docs against API results and restore CI runs-on. | supprimée |
| postv3/repair-outcome | LR | `7eb2f89e27cb36a4cb08df029bfdacf6dd74da4a` | `7eb2f89e2` | 0 | #18 | A. Ancêtre. Document capture scrub coverage and private JSONL mode 0600. | supprimée |
| recovery/context-lab-20261117 | LR | `4fac55ab23b1c4605ba8fdbda998738bd3c56254` | `4fac55ab2` | 0 | #11 | A. Ancêtre. docs(recovery): include the installed Code Zero profile fix and final code diff | supprimée |
| unification/gemini-tool-turns | R | `f183e7ccdac7ec0c19da76299478693e70638805` | `f183e7ccd` | 0 | #34 | A. Ancêtre. Align Gemini tool history and truncated turns with the SDK runtime | supprimée |
| unification/truncated-content | R | `8c37ce597a28aeca69121d872a5dcd22404a318a` | `8c37ce597` | 0 | #35 | A. Ancêtre. Record offline transport and integration qualification | supprimée |
| v3r1/analysis | L | `116d38b420545e40190cca96f3c7a41685630778` | `116d38b42` | 0 | — | A. Ancêtre. Merge PR #14: qualify installed usage paths and bind delegated session identity | supprimée |
| v3r1/integration | LR | `fa8e05cccb39cd2af9d9d78f0b866cb9a897b622` | `116d38b42` | 13 | #15 | A. Arbre identique au squash 4703a83. | supprimée |
| v3r1/usability | L | `f122dde15dd3ac7180732acc168329e9243e5948` | `116d38b42` | 2 | — | A. Cinq fichiers de la recette mémoire repris dans #15. | supprimée |
| v3r1/verification | L | `d8fc4b40d7c0d7b04053dbce64368a6244f8995f` | `116d38b42` | 1 | — | A. Quatre fixtures et le vérificateur repris, lien d’archive ajouté aux critères. | supprimée |
| wave1/consumer | L | `c27415d748c2c0728094dd70e9b80c100e87598e` | `bf22665ec` | 12 | — | A. Correctifs équivalents par patch-id, intégration d7eefab. test(consumer): qualify installed composition and publish measured evidence | supprimée |
| wave1/context | L | `b42314d346602a023ac6ec7330ab386097e784be` | `bf22665ec` | 2 | — | A. Correctifs équivalents par patch-id, intégration d7eefab. feat(context): expose reusable live context selection and agent binding | supprimée |
| wave1/heritage | L | `f0ebd66168f004fa2ed1c119ca63222fc6d5e287` | `bf22665ec` | 1 | — | A. Correctifs équivalents par patch-id, intégration d7eefab. docs(heritage): seal restored archives and retire reviewed inactive clones | supprimée |
| wave1/integration | LR | `d7eefaba6bf743c366386b73b35176aa2dcbff0f` | `d7eefaba6` | 0 | #12 | A. Ancêtre. docs(wave1): distinguish standard dependencies and missing-source coverage | supprimée |
| wave1/procedures | L | `cbdf8ae97942f47fbb8dc4b9c1a1e50279443c1f` | `bf22665ec` | 6 | — | A. Correctifs équivalents par patch-id, intégration d7eefab. fix(context): budget optional completed turns after live evidence selection | supprimée |
| wave1/work-tools | L | `6519bfd2251ff905ad40b7f46de18c2a035fec6a` | `bf22665ec` | 2 | — | A. Correctifs équivalents par patch-id, intégration d7eefab. feat(worktools): compose bounded work tools on shared execution guards | supprimée |
| wave2/consumer | L | `0f4439ca3853dd872999aeedc8bb1004915772b7` | `10deff20f` | 24 | — | A. Correctifs équivalents par patch-id, intégration 00c5a18. docs(qa): publish twenty installed wave-two checks and qualified interoperability | supprimée |
| wave2/delegation | L | `482aac7ff2084196d011792422fb750447e0dbb8` | `10deff20f` | 5 | — | A. Correctifs équivalents par patch-id, intégration 00c5a18. fix(delegation): preserve parent validation and confirmation authority | supprimée |
| wave2/integration | LR | `00c5a183bcabb8f186c8ebfae34ee490e11a373d` | `00c5a183b` | 0 | #13 | A. Ancêtre. docs(wave2): publish reviewed capabilities, contracts, proofs and code diff | supprimée |
| wave2/mcp | L | `952bc7b0b614decdacbd8160431f65266ad87e85` | `10deff20f` | 3 | — | A. Correctifs équivalents par patch-id, intégration 00c5a18. fix(mcp): reject incomplete replies and retain unknown tool effects | supprimée |
| wave2/memory | L | `3f64b1f9ccccda2a1fb845768734820a450946e0` | `10deff20f` | 1 | — | A. Correctifs équivalents par patch-id, intégration 00c5a18. feat(memory): add scoped durable notes with revision checks and dependent invalidation | supprimée |
| wave3/integration | LR | `aa2f48d8b771488e4c931031dad575734a5063cc` | `aa2f48d8b` | 0 | #14 | A. Ancêtre. docs(wave3): deliver reviewed qualification, reproduction recipes and restorable code diff | supprimée |
| wave3/real-usage | LR | `5a1bdbf3c1b3e21a20839d4921ea35f2f5f7aa29` | `74c8336fe` | 13 | — | A. Correctifs équivalents par patch-id, intégration aa2f48d. docs: link independent verification of real qualification | supprimée |
| wave3/usability | LR | `42285b28a7916a4cd5dc35a810f806bf080d9512` | `74c8336fe` | 11 | — | A. Correctifs équivalents par patch-id, intégration aa2f48d. docs(wave3): close distinct final audit and delivery review | supprimée |
| wave3/verification | LR | `67dbe0da58b09e85ab14327a65a4547e3451178f` | `74c8336fe` | 8 | — | A. Correctifs équivalents par patch-id, intégration aa2f48d. docs: independently verify all real wave3 attempts and corrected receipts | supprimée |

Les deux têtes d’un même nom sont affichées séparément si elles différaient. Le détail machine associe chaque SHA aux fichiers changés depuis sa base commune, commits propres et worktree initial. Le diff depuis la base commune est vide pour les ancêtres. Le JSON fournit alors la première inclusion sur la ligne principale, la base de comparaison de cette livraison et ses chemins. Pour les divergences, il donne le commit d’intégration comparé. Pour un commit isolé, utiliser `git show --stat <SHA>`. [Inventaire détaillé](branch_inventory.json)

## Modules et contrôle du candidat intégré

Le SDK fonctionnel `32c7a96fc4e2b1a58876309b0aec058840c8cfc1` contient les extractions, les nouvelles règles de contrôle et les consommateurs compilés. La séparation entre application et primitives est exercée par deux consommateurs différents. Aucun appel payant.

| Domaine | Capacités retenues et déplacement | Vérification |
| --- | --- | --- |
| Workspace | Création et identification de worktree, mandat, empreintes, contrôles de chemin, édition CAS, commandes approuvées et vérification des révisions restent dans les modules publics. `workspace/patch_guard.confirmAppliedPatch` rapproche intention persistée, patch et état Git lors d’une réconciliation. `runtime/provider_usage` détache la télémétrie de l’application. | Test en dépôt Git réel avant écriture, après écriture et après dérive. Le `file_worker` installé édite puis rouvre pour lire sans rééditer. 72 modules du SDK vérifiés sur le candidat final. |
| Corpus | `context/corpus` et son lecteur contrôlé exposent découverte, sélection, provenance et révisions. L’agent utilise le store et le ledger communs. Les étapes du workflow et son vérificateur de synthèse résident dans l’exemple. | L’enquêteur installé cite `policy.txt@54bb70554450cb18` et extrait 30. Après retrait du seul document autorisé, il retourne `insufficient_evidence` et quitte avec le code 1. 64 modules vérifiés sur le candidat final. Les tests couvrent aussi le changement de révision d’une seule conclusion. |
| Contrôle | L’hôte fixe canaux, connexions, valeurs et permissions. Sous politique explicite, l’hôte fournit lui-même le callback de confirmation des effets. Les commandes sur des connexions configurées par l’hôte et le changement du seul modèle ont des effets distincts. | Sur la base, argv désactivait la sécurité avec les réglages verrouillés. Sur le candidat, refus avant mutation. Une modification fournisseur et vision évalue l’adaptateur sélectionné avant toute mutation. Le refus d’un outil sous approbation obligatoire conserve sa cause en compilation CLI. |
| Binaires installés | Un même petit consommateur construit deux binaires, fixe et dynamique. La recette historique vérifie aussi les statuts du processus et la compatibilité du modèle. | Huit refus avant POST, session interactive sur PTY, fragments reçus avant la fin de la réponse HTTP, seul outil exposé appelé par le modèle fixture. Deux PID distincts et trois réservations durables en fin de reprise. Six POST loopback dans le scénario de contrôle. |

Code Zero et Deep restent exécutables comme applications illustratives depuis le dépôt. Les shims historiques réexportent les primitives. Les anciens workflows, fixtures, politiques de livraison et de synthèse restent en dehors du paquet Nimble. Les limites de l’exploration du corpus, des callbacks d’hôte et du shell envisagé sont documentées. [Migration programmation](../workspace_migration.md) · [Migration corpus](../context_selection.md) · [Contrôle CLI et API](../compiled_control.md) · [Outils futurs](../work_tools.md#extensions-envisagées-du-workspace)

## Mesures de compilation

Linux amd64, Nim 2.4.0, Nimble 0.26.2, GCC 13.3. Chaque ligne compile hors checkout depuis le paquet installé, en release, avec `-d:ssl`, un seul compilateur C à la fois et un nouveau cache Nim/C. Le cache du système de fichiers est partagé. Les temps sont ceux d’une compilation par ligne sur cet hôte. La colonne C compte les unités compilées. Après une chauffe, 12 mesures alternées donnent la médiane de la durée du processus entier et de sa RSS maximale. Le cas workspace réalise une lecture contrôlée et des opérations Git pendant ce temps.

| Programme | Profil | Modules analysés (SDK / total) | Unités C | Compilation, s | Binaire, octets | Durée, ms | RSS, Kio |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| selective | standard | 47 / 144 | 95 | 27.596 | 2 307 392 | 1.650 | 6400 |
| facade | standard | 61 / 162 | 96 | 30.334 | 2 372 472 | 1.408 | 6400 |
| cli | standard | 62 / 163 | 106 | 49.904 | 4 104 432 | 1.626 | 7424 |
| worktools | standard | 71 / 173 | 115 | 39.247 | 3 129 616 | 24.146 | 8192 |
| providers | standard | 61 / 162 | 96 | 29.807 | 2 428 072 | 1.704 | 6848 |
| selective | offline | 37 / 127 | 65 | 14.126 | 1 036 520 | 1.527 | 6016 |
| facade | offline | 42 / 132 | 65 | 14.027 | 1 036 520 | 1.415 | 5888 |

Le programme sélectif et la façade réalisent la même opération sur une session. Sous `standard`, la façade ajoute 14 modules SDK, une unité C et 65 080 octets. Sous `offline`, elle ajoute cinq modules SDK et les deux exécutables ont la même taille. Les imports transitifs font donc travailler le compilateur sans entraîner une augmentation proportionnelle du binaire. La sélection du profil retire des adaptateurs dès la compilation. Une sélection de modèle ou un verrou de l’hôte agit à l’exécution dans le code déjà compilé. Aucun remplacement général de champs par des constantes ne découle de ces mesures.

Sur cet hôte, `ldd` relève libc, le chargeur ELF et le vDSO sur toutes les lignes. La ligne CLI ajoute libm. Le relevé porte sur les bibliothèques chargées au lancement. Il ne mesure pas les chargements tardifs de bibliothèques lors d’une connexion TLS. [Conducteur des profils](../../scripts/qa/compile_control_profiles.py)

## Reproduction et preuves

Les commandes s’exécutent sur une extraction propre du candidat final avec Nim 2.4.0. Les deux premières recettes démarrent des processus locaux. Les quatre compilations des consommateurs programmation et documentaire, fixe et dynamique, résolvent les modules depuis le paquet installé hors checkout.

```sh
bash scripts/qa/integration_ci.sh
python3 tests/sdk_cli_acceptance.py
unshare --net -- python3 scripts/qa/compile_control_profiles.py "$OUT"
```

Pour reproduire le contrôle des deux applications composées, installer le paquet avec `nimble --useSystemNim --offline --nimbleDir:"$PACKAGES" -y install`. Copier uniquement `tests/consumers/runtime_composition/file_worker.nim` et `examples/example_corpus_inquiry.nim` dans un répertoire en dehors du dépôt. Pour chacun, compiler dans ce répertoire avec `nim c -d:ssl --processing:filenames --listFullPaths:on --nimblePath:"$PACKAGES/pkgs2" "$PROGRAM.nim"`. Lancer `./file_worker` sans argument. Pour l’enquête, passer à `./example_corpus_inquiry` un répertoire contenant une source publique avec la ligne `RETENTION_DAYS=30` et une autre source portant l’en-tête `Data-Subject: restricted`. Retirer la source publique et relancer pour exercer le refus.

Les preuves locales conservées sont sous `/opt/NimAgentLibrary-qualification/sdk-consolidation/`. Les lignes de commandes exactes de la matrice, les listes des modules, les bibliothèques et les empreintes de chaque compilation y figurent. Les observations de processus utilisent des binaires déjà compilés. Les temps et les RSS peuvent varier d’un hôte à l’autre.

| Preuve locale (sous cette racine) | SHA-256 |
| --- | --- |
| `C7/recipe.log` | `d682d7f828c3f27747a61c09e3b17b0e75031e2c0ff673274fedcba4e78aea2b` |
| `C7/cli-after.json` | `cf8cc524f3ae87fa9c575de0729b56eb0a41e90a81c62a264a1b26f776d613a5` |
| `installed-final/origin.json` | `1de660df7dc3de6b2f28bb8df9bdd754f32c083c57cd05ac4aef07f62dfac378` |
| `installed-final/file_worker.run.log` | `5f52193e2e072ef56c35756a83cea362b6f02cd3c3e6fc4b9824e1dbd825ea03` |
| `installed-final/doc-positive.log` | `47094db9e07595ee4bca5fd04bd8821b89616a6e8e14305fcbec03cc178929ed` |
| `installed-final/doc-negative.log` | `e77c0814035977677f811bd9e343f634da846c7910be7d3cf97868d670e51c40` |
| `compilation/receipt.json` | `94405ca7d8851da4620ab78f76aefa5f01e449a20e82146ffbb36ea5b9a218a9` |
| `compilation/process-receipt.json` | `11cec037f2d4f313cbd240e3bf4dfdace27a82dc27dbcca76cdc49265a9daca4` |
| `regressions/process-measurement.py` | `e62446688d02754ab8a4b9d058402ff8d3ede6046543a22a0d4fedbe24559f23` |
| `regressions/convergence.log` | `4dedc25c2b563c556f1d9290999adfff23fa49d3105c014e2452f1e433dfae84` |
| `regressions/usage-offline.log` | `4f4612b95eb9e39917db7ca4e97f4d7467d6717fa0e01c1477d6867a617fa448` |
| `docker/summary` | `13eae3526cd383942a255b870335a6b14a18e5b85bff6587f1ee562a431c1c7a` |
| `docker/exhaustive.log` | `7787895bd1ee4e3f0c8a740316d9355059abb581e7caa7a370f3c254b5b4c4f2` |
| `docker/a1.log` | `fe23cb5c73f5bb7d275140d935b2edd0e6ba4f1e455fd403499fb6fb9aed686e` |
| `docker/a2.log` | `988f03d87805760a7875da25a01686b669d297f38dea1c18bf5c44c25547afc1` |
| `docker/logs.sha256` | `f75d2aa69841913d0755ba92d3e2b6e70aaa06174dcc62c09ece49741baed42a` |

## Qualification Docker et GitHub Actions

Le lanceur `bash scripts/qa/integration_ci.sh` a terminé avec le code 0 sur `32c7a96fc4e2b1a58876309b0aec058840c8cfc1`. Le conteneur Linux amd64 utilisait Nim 2.4.0, Nimble 0.26.2, GCC 12.2 et Python 3.11.18, sous UID 65534 et sans réseau externe. Les neuf étapes du reçu se sont terminées avec le code 0. La suite exhaustive compte 925 cas réussis. Le test MCP avec serveur de fichiers de référence a été sauté car la fixture Node facultative `NIMAGENT_MCP_FILESYSTEM_JS` était absente. Le lanceur a également exclu l’inférence réelle conformément au mandat.

La recette A1 a réussi ses 19 étapes, dont les profils installés, la reprise en deux processus et les exemples. La recette A2 a réussi ses 55 étapes, dont les stratégies d’édition, le protocole fournisseur sur fixture locale, le contrôle des budgets et les consommateurs installés.

GitHub Actions a enregistré un échec avant attribution de runner sur la première tête publiée de la PR, avec `runner_id=0` et zéro étape. L’accès aux annotations a retourné HTTP 403. Compilation et tests non exécutés par ce job. Le statut de la tête livrée figure dans la PR. [Job GitHub](https://github.com/ThomasValbret/NimAgentLibrary/actions/runs/46094738680/job/140823405447) · [PR de consolidation](https://github.com/ThomasValbret/NimAgentLibrary/pull/38)
