# NimAgent documentation

**Choose a path by what you want to do.** This is the documentation entry point for development main. The published tag [v0.5.1](https://github.com/ThomasValbret/NimAgentLibrary/tree/v0.5.1) is immutable; its own documentation describes its capabilities. See [version and platform reference](reference/platforms.md). [Français](README.fr.md).

| Section | Purpose |
|---|---|
| [Expedition](guides/expedition.md) · [Français](guides/expedition.fr.md) | Run one desktop and terminal agent with plans, persistent goals, two reviewers, project edits and documentary evidence |
| [Compose tabs and widgets](guides/panels.md) · [Français](guides/panels.fr.md) | Share a layout between the GUI and TUI and verify which components link |
| [Local GUI and embedded terminal](guides/gui.fr.md) | Open an agent, inspect its actual context, follow token use and estimate text costs |
| [Remote operators and telemetry](architecture/remote-composition.md) · [Français](guides/remote.fr.md) | Build one fleet console or separate HTTP and TCP clients, configure keys and choose an agent |
| [Compose a terminal agent](guides/tui.md) · [Français](guides/composition.fr.md) | Choose modules, change settings between turns, inspect receipts and replay traces |
| [SDK user manual](guides/sdk.md) · [Français](guides/sdk.fr.md) | Start without a model, test a tool, compose capabilities and migrate |
| [Construct an agent](guides/agent_construction.md) | Canonical constructors, configuration, tools, memory, interface, Nimble |
| [Get started](guides/quickstart.md) | Install, create an agent, add a tool, inspect a result |
| [Guides](guides/README.md) | Learn the building blocks and their lifecycle |
| [Recipes](recipes/README.md) | Compose a coding, research, assistant or automation application |
| [API reference map](reference/api.md) | Find the owning module, types and entry points |
| [Module inventory](reference/module-index.md) | Exact source inventory and release comparison |
| [Architecture](architecture/README.md) | Understand the runtime, authority and data boundaries |
| [Contracts](contracts/README.md) | Preconditions, effects, invariants, failure and recovery |
| [Operations](DEVOPS.md) | Deployment, profiles, resource limits and observability |
| [Qualification](qa/README.md) | Run tests and interpret evidence without mistaking skips for passes |
| [Archive](archive/README.md) | Historical audits, designs and delivery receipts, not live requirements |

## Reading and compatibility policy

- The public source signatures and contracts at your pinned revision are authoritative.
- Most features are optional imports or explicit host attachments. A module being present does not activate it or grant rights.
- The API map distinguishes the default façade, selectable profiles and opt-in modules. Exported symbols are not all equally stable in this pre-1.0 SDK.
- Current English overview and French navigation point to the same contracts; for older paired detailed guides, retain their stated French-reference convention. Historical measurements apply only to their recorded revisions.
- Detailed guides retain their established paths for existing links and consumer tests. The section indexes provide the navigation hierarchy; archived pages link to immutable originals rather than duplicating old content.

For installation by exact commit, ZIP, build flags, terminal examples and tested consumer snippets, use [the extended installation guide](getting_started.md). For public documentation maintenance, see [Contributing](../CONTRIBUTING.md).
