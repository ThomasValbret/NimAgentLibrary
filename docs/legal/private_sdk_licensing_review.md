# NimAgentLibrary — licensing status and required clearance

**Statut: clos, remplacé par le passage Apache-2.0 (lot L1, commit de fusion `59fab3d6391491667c57acc6ac42d7260a4dae78`).**
Le dépôt est sous [Apache License 2.0](../../LICENSE). Ce document reste comme
archive de la revue et de la notice propriétaire intermédiaire; il ne décrit
plus les termes courants.

Date: 2026-11-21. Draft only. No automatic merge, publication or release.

## Owner's intended direction

NimAgentLibrary is a **private general-purpose agent framework/SDK** for the
time being. Public release and any independent monetization of Nim agents
remain undecided until NimRed is further advanced. NimRed is a distinct
intended commercial product and the only product currently contemplated for
distribution as precompiled binaries.

A framework is not restricted to any single coding agent, CLI, memory engine,
or UI. Specialized applications consume its general-purpose modules.

## Observed repository state

- GitHub repository visibility: private (checked 2026-11-21).
- Latest checked main before this draft: `06aa6d80cf33da5f49e6245dc984bfb70a4bf59d`.
- `LICENSE` on that revision: Apache License 2.0 with a historical
  `Copyright 2026 nimagent maintainers` template attribution.
- `nimagent.nimble` on that revision: `license = "Apache-2.0"`.
- GitHub Releases collection returned no releases. This does not establish that
  no ZIP, clone, archive, third-party copy, or other distribution occurred.
- A separate coding-autonomy PR #20 was open in draft at the time of review.
- This proposed branch changes only rights metadata and publication guidance.

## Consequences and limitations

1. Apache-2.0 contains an irrevocable copyright grant to recipients, subject
   to its terms. Changing the repository's LICENSE does not extinguish validly
   granted rights in older versions or separately Apache-licensed material.
2. The project must establish who owns or may relicense each relevant code
   contribution, including any imported third-party or generated material.
   Repository administration is not proof of exclusive copyright ownership.
3. The temporary LICENSE text is not a complete EULA, commercial agreement,
   trademark grant, third-party notice inventory, or legal opinion.
4. The Nimble `license` field is package metadata; it must match the approved
   rights notice but is not an independent contractual instrument.
5. No precompiled SDK distribution or public source distribution is authorized
   by this draft. Source builds by authorized collaborators may continue within
   their permitted work scope.

## Before approving or merging this licensing change

- Confirm the copyright-owner identification and any contributors whose
  permissions are required; correct the notice if needed.
- Inventory copies or revisions distributed under Apache-2.0 and preserve
  their license/notice records.
- Verify external dependencies and any third-party or separately licensed
  source fragments.
- Decide whether collaborators need a private contributor agreement or a
  narrower access/use agreement.
- Review the temporary rights notice with qualified counsel before relying on
  it to restrict external commercial use.
- Only the repository owner should approve the final terms and subsequent merge.

## Future optional public SDK

A later owner-approved community release can use an appropriate open-source
license for material that can legally be so licensed. The interim private
stance must not be read as a permanent requirement to monetize the SDK.

References:
- https://www.apache.org/licenses/LICENSE-2.0
- https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository
- https://nim-lang.github.io/nimble/create-packages.html
