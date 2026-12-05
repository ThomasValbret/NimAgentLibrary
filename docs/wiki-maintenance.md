# GitHub wiki maintenance

The canonical documentation lives in the repository. The wiki is a curated entry/navigation layer with pages under [docs/wiki](wiki/Home.md), not a duplicated technical manual. GitHub stores wiki content in a separate Git repository. The Wiki feature is enabled, but the first page must exist before Git-based publication is possible ([GitHub documentation](https://docs.github.com/en/communities/documenting-your-project-with-wikis/adding-or-editing-wiki-pages)).

## Initialize and publish

1. If the wiki is empty, create its initial Home page in the [GitHub wiki](https://github.com/ThomasValbret/NimAgentLibrary/wiki) with the marker `<!-- nimagent-wiki-managed -->`. Save it.
2. From a clean checkout of merged main, with Git credentials authorized to edit the wiki, run the dry-run then apply:

```bash
python3 scripts/docs/sync_wiki.py
python3 scripts/docs/sync_wiki.py --apply
```

3. Verify [Home](https://github.com/ThomasValbret/NimAgentLibrary/wiki), sidebar and representative links. Do not mark the wiki published before verifying the separate remote.

The manual **Publish wiki** workflow runs the same script on main. It tries the workflow token with repository contents write permission; if that installation cannot edit the separate wiki remote, use local Git credentials or the optional repository secret `WIKI_TOKEN` with the minimum permissions supported for wiki editing. Do not paste credentials into source or chat. There is no automatic publish on pull requests.

The script only manages the listed pages carrying the marker. It refuses to overwrite an existing unmarked page, unless the operator explicitly chooses `--adopt-existing` after reviewing it; previous versions remain in wiki Git history. It preserves unrelated wiki pages, uses a normal non-force push and stops on conflicts. Use a reviewed branch/PR to change canonical guides and wiki pages together.

[Documentation home](README.md) · [Contributing](../CONTRIBUTING.md).
