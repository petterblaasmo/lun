# Lun and Search

Lun began on 25 November 2026 from [Search](https://github.com/driceroland/Search) by Office Commun, under the MIT licence. It is a browser of its own now, and nothing is merged from there. Two kinds of code are left, and they are treated differently.

## Kept in step

Where the work is about the web and not about Lun, the two still share most of their code, in `Sources/Search`:

| | Lines alike |
|---|---|
| `Crx` | 98 % |
| `Reader` | 97 % |
| `Import*` | 93 % |
| `Extension*` | 86 % |
| `Vault` | 86 % |
| `Forms` | 75 % |
| `ApplePasswords*` | 73 % |
| `Shield` | 71 % |
| `YouTubeAds` | 61 % |

Counted on 27 December 2026 against Search's main, in the files both have, blank lines and indentation aside.

- These are compared at each release of Search. In a clone of it, `git diff v1.0.29 v1.0.30 -- Sources/Search/Extension*` shows what changed there.
- A fix is taken in Search's own words where it fits, so the next one fits too.
- Lun's changes in these files are kept small, and marked with a comment that starts `Lun:` and says why.

## Lun's own

Everything drawn, spaces, the sidebar, settings and agents. Search is worth looking at here, for ideas and for bugs both may have, but its code is not merged. Code in Lun is never kept only so that something of Search's would still fit.

## When Search has a release

1. `python3 scripts/upstream_changelog.py` prints what it changed as one tick list, speed and memory first. `--issue` puts the list in one issue here.
2. `python3 scripts/upstream_changelog.py --landed` prints the pull requests that reached Search's main, with their files. Most are committed by hand and then closed, so "closed" there seldom means turned down.
3. Each line worth having is checked in Lun first: often the bug isn't here, or is solved another way.
4. What was decided goes in `scripts/upstream-changelog.txt`, one word a line: `ported`, `own`, `moot` or `no`. A commit that names what it came from needs no line.

Search's issues are not copied into Lun's.

## Credit

Search's licence asks for its copyright notice to stay, and it does, in [LICENSE](LICENSE). A commit with code from Search says so in its body, with the commit there and the number of Search's issue or pull request:

    From upstream Search 0268259e (#1975)

Say "Search #1975" anywhere else: a bare #1975 is Lun's.

## Sending something back

A small fix for a site or an extension can be offered to Search when it is wanted there. A person does that, in their own name. No script or agent opens, comments on or labels anything in Search's repository.

## If Search closes

What Lun has was given under MIT and stays Lun's to use. New fixes would stop coming, and the files kept in step would become Lun's own to look after, like the rest.
