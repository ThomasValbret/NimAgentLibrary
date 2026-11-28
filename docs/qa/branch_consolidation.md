# Consolidation des branches

Inventaire à la base `7cce6db1482e2144884de5ee0ada51821f54dde0`. 37 branches locales, 39 distantes, 52 noms distincts avec main. Les 51 noms historiques ont été retirés (36 références locales et 38 distantes). Aucun transfert supplémentaire. Les références divergentes ont été comparées en contenu. Les worktrees et leurs index sont conservés, les anciens HEAD sont détachés à leur SHA. Aucune PR ouverte au retrait.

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

Les deux têtes d’un même nom sont affichées séparément si elles différaient. Le détail machine associe chaque SHA aux fichiers changés depuis sa base commune, commits propres et worktree initial. Pour les ancêtres, ce diff est vide par définition. Les fichiers d’une livraison fusionnée se consultent dans sa PR. Pour un commit isolé, utiliser `git show --stat <SHA>`. [Inventaire détaillé](branch_inventory.json)
