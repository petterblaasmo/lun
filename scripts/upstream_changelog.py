#!/usr/bin/env python3
"""Reads what a release of upstream Search changed, as one tick list for Lun.

    python3 scripts/upstream_changelog.py                the newest release
    python3 scripts/upstream_changelog.py 1.0.30         that one
    python3 scripts/upstream_changelog.py unreleased     what waits on main
    python3 scripts/upstream_changelog.py --landed       pull requests landed
                                                         since that release
    python3 scripts/upstream_changelog.py --landed 2026-12-20    since a day
    python3 scripts/upstream_changelog.py --landed 2700  from a number on
    python3 scripts/upstream_changelog.py 1.0.31 --issue one issue in Lun
    python3 scripts/upstream_changelog.py --self-test    checks the reading

Run by hand with `gh` signed in, when Search has a release (UPSTREAM.md).
It prints, and changes nothing anywhere, but for `--issue`, which opens one
issue in Lun with the list in it. Nothing is ever written to Search.

The list is Search's own CHANGELOG.md, each line cut to its first sentence.
Speed and memory come first, then the web and what Lun keeps in step with
Search, then the rest. Which of the three a line is in is guessed from its
words: it is there to sort by, and says nothing about the line.

A line is ticked when Lun has dealt with it, and says how:
    ported   Lun has Search's code for it
    own      Lun has its own way of doing it
    moot     Lun doesn't have the thing it fixes
    no       Lun chose not to
That comes from two places. Lun's history: a commit that says which of
Search's it came from ("From upstream Search <sha> (#N)"). Only a number
said to be Search's counts, since a bare #N is Lun's; a commit of Search's
is looked up there for its numbers. And scripts/upstream-changelog.txt, a
number and one of those words on each line, for what the history can't say.
The file wins. A line with no number upstream can't be ticked.

`--landed` is for what never gets a line of its own. Search's maintainer
commits most pull requests by hand and then closes them, so GitHub calls
them closed, not merged. Here a pull request has landed if it was merged,
if a commit on Search's main names it, or if the maintainer's last comment
on it says it landed. Each comes with the files it touched.

Everything is quiet upstream: Search's numbers are written in code, links
are dropped and @names are broken, so nobody is notified and no page there
gets a "mentioned this issue".
"""
import argparse
import json
import re
import subprocess
import sys
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

UPSTREAM = "driceroland/Search"
MAINTAINER = "driceroland"
REPO = "petterblaasmo/lun"
ROOT = Path(__file__).resolve().parents[1]
FILE = Path(__file__).with_name("upstream-changelog.txt")
WORDS = ("ported", "own", "moot", "no")
# Lun began from Search's main on the day this version was cut, with all of
# its lines already there.
BEGAN = (1, 0, 21)
UNRELEASED = "unreleased"
ZWSP = "\u200b"
# A line in the list is cut to about this many characters.
LENGTH = 210
# GitHub takes 65,536 characters in an issue.
MAX_BODY = 65000

SPEED, WEB, REST = "Speed and memory", "The web, and what is kept in step", "The rest"
GROUPS = (SPEED, WEB, REST)


# Reading Search's changelog

SECTION = re.compile(r"^## (?:(\d+(?:\.\d+)+)(?: — (.+))?|Unreleased)\s*$", re.M)
LINK = re.compile(r"!?\[([^\]]*)\]\([^)\s]*\)")
# What was run to check the line: of use in Search's repository only.
COMMAND = re.compile(r"`(?:[A-Z_]+=\S+ )*(?:swift (?:test|build|run)|python3|node|bash|sh|\./|Tests/)[^`]*`(?:\s*,\s*|\s*;\s*|\s+and\s+)?")
CREDIT = re.compile(r"\s*\(?\b(?:Thanks|Thank you|Asked for by|Reported by|Found by|Written by|From|By) (?:to )?\[?@.*$", re.S)
# "(#12, #34)", "(idea 56)", "(reported by email)": said after the line.
ASIDE = re.compile(r"\s*\((?:(?:closes |fixes |and |,|;|\s|#\d+|ideas? \d+)+|reported by [^)]*)\)")
NUMBER = re.compile(r"(?<![\w&/])#(\d+)\b")
IDEA = re.compile(r"\bideas? (\d+)\b")
SPAN = re.compile(r"`[^`\n]*`")
# A sentence ends at a full stop with a new one after it. Not after a
# shortening, which goes on.
STOP = re.compile(r"(?<!\be\.g)(?<!\bi\.e)(?<!\bvs)(?<!\betc)[.!?][\"”)*]*\s+(?=[^a-z\s])")


def sections(text):
    """Each version's (name, date, body), newest first."""
    marks = list(SECTION.finditer(text))
    for mark, after in zip(marks, marks[1:] + [None]):
        body = text[mark.end():after.start() if after else len(text)]
        yield mark.group(1) or UNRELEASED, mark.group(2) or "", body


def lines(body):
    """A version's lines, each with the heading it stands under. One that
    runs over several rows is put back on one."""
    kind, out = "", []
    for row in body.splitlines():
        if row.startswith("### "):
            kind = row[4:].strip()
        elif re.match(r"[-*] ", row):
            out.append((kind, row[2:].strip()))
        elif row.startswith("  ") and row.strip() and out:
            out[-1] = (out[-1][0], f"{out[-1][1]} {row.strip()}")
    return out


def numbers(line):
    """What Search calls the line: its issues and pull requests, as numbers,
    and its ideas, as "idea 12", in the order they are written."""
    line = SPAN.sub(" ", LINK.sub(r"\1", line))
    found = [(m.start(), int(m.group(1))) for m in NUMBER.finditer(line)]
    found += [(m.start(), f"idea {m.group(1)}") for m in IDEA.finditer(line)]
    return list(dict.fromkeys(number for _, number in sorted(found, key=lambda f: f[0])))


def hidden(text):
    """The text with its code spans blanked, each as long as it was."""
    return SPAN.sub(lambda m: "x" * len(m.group()), text)


def quiet(text):
    """Breaks @names and puts Search's numbers in code, outside code."""
    parts = re.split(r"(`[^`\n]*`)", text)
    for i in range(0, len(parts), 2):
        parts[i] = re.sub(r"(?:https?://)?github\.com/([\w.-]+/[\w.-]+)/(?:issues|pull|discussions)/(\d+)(?:#[\w-]+)?", r"\1#\2", parts[i])
        parts[i] = re.sub(r"(?<![\w`/])([\w.-]+/[\w.-]+#\d+)", r"`\1`", parts[i])
        parts[i] = re.sub(r"(?<!\w)@(?=[A-Za-z0-9])", "@" + ZWSP, parts[i])
        parts[i] = NUMBER.sub(r"`Search #\1`", parts[i])
    return "".join(parts)


def balanced(text):
    """Whether bold, code and brackets that are opened are closed again."""
    return (text.count("**") % 2 == 0 and text.count("`") % 2 == 0
            and hidden(text).count("(") <= hidden(text).count(")"))


def short(line):
    """The line's first sentence, or as much of it as reads on its own."""
    text = CREDIT.sub("", COMMAND.sub("", line))
    text = ASIDE.sub("", LINK.sub(r"\1", text))
    text = re.sub(r"\s+", " ", text).strip()
    # Where a switch sits in Search's Settings is no help in Lun's.
    text = re.sub(r"^Settings › [^*]*› (?=\*\*)", "Settings › … › ", text)
    ends = [m.end() for m in STOP.finditer(hidden(text))] + [len(text)]
    first = next((end for end in ends if balanced(text[:end])), len(text))
    # A few words that need the next sentence to say anything.
    after = next((end for end in ends if end > first), first)
    if first < 45 and after <= LENGTH and balanced(text[:after]):
        first = after
    text = text[:first].strip()
    if len(text) > LENGTH:
        # At a pause near the end if there is one, else between two words.
        pauses = [m.start() for m in re.finditer(r"[:;,] | \(| — ", hidden(text)) if LENGTH - 50 <= m.start() <= LENGTH]
        spaces = [m.start() for m in re.finditer(r" ", hidden(text)) if m.start() <= LENGTH]
        cut = next((c for c in pauses[::-1] + spaces[::-1] if balanced(text[:c])), None)
        if cut:
            text = text[:cut].rstrip(" ,;:") + " …"
    return quiet(text)


# Sorting

# Said anywhere in a line, these are what it is about.
COST = re.compile(
    r"\b(?:in memory|(?:less|more|its|much|of|use[sd]?|the app's) memory|cpu|gpu|battery|wake-?ups?|leak(?:s|ed|ing)?|stutter\w*|main thread|dropped frames?"
    r"|(?:less|more|much|ten times less) work|less (?:time|often)|\d+(?:\.\d+)? ?(?:ms|milliseconds)|(?:grew|grows|grow) (?:with|without|by|for|to)|pile[sd]? (?:them )?up"
    r"|lets? go of|faster|once for (?:the whole|all)|fewer (?:times|views|reads|writes|requests))\b", re.I)
# These only in its first sentence: further on they are said in passing.
FAST = re.compile(
    r"\b(?:memory|slow(?:er|ly|ed|s|ness)?|quicker|speed(?:s|ed) up|smooth(?:er|ly)|jank\w*|lag(?:s|ged|gy)?|hitch\w*|freez\w+|frames? a second|on every frame|hz"
    r"|redraw\w*|rebuil\w+|re-?reads?|reus(?:es?|ing)|(?:drawn|draws|laid out|made|built|read|reads|searched|searches|counted|worked out|written|saved) (?:\w+ ){0,3}(?:again|once|twice)"
    r"|only what (?:changed|follows)|updates? the list once|stops? (?:reading|choosing|asking|looking|watching)|skips? (?:searching|reading|history|the rest)|keeps? only|only (?:tracks|reads|draws|keeps|asks|follows)"
    r"|no longer (?:makes every|keeps?|held|kept|walks?|reads?|counts?|polls?|scans?|copies|copied|asks every|searches|does|builds?|measures?|loads?)|at once when)\b", re.I)
# Checked with one of Search's measuring scripts.
MEASURED = re.compile(r"\bTests/(?:perf|mem|cpu|pace)_\w+\.py")
SITES = re.compile(
    r"\b(?:extensions?|crx|chrome\.\w+|web store|1password|bitwarden|proton ?pass|lastpass|dashlane|tampermonkey|violentmonkey|ublock|metamask|vimium"
    r"|passwords?|passkeys?|sign(?:ed|s|ing)?[- ]in|log(?:s|ged)?[- ]in|autofill|fills?|usernames?|one-time|captcha|cookies?|keychain"
    r"|webkit|websites?|web pages?|web apps?|(?:a|the|some|other|which|that|every|its) sites?|sites that|site's|(?:a|the) page's|pages? that|a page|embedded|iframes?|service workers?|javascript|user ?agent|certificates?|https?|proxy|proxies|vpn|dns|caches?"
    r"|ads?|ad block\w*|blocker|shield|trackers?|banners?|filter lists?"
    r"|youtube|netflix|twitch|spotify|google \w+|gmail|github|whatsapp|discord|slack|notion|figma|reddit|x\.com|twitter|instagram|facebook|cloudflare|hugging face|outlook"
    r"|imports?|importing|imported|bring things over|from arc|from chrome|from safari|from firefox"
    r"|reading mode|reader|darken\w*|dark pages|translat\w+|pdfs?|print\w*|web inspector|developer tools|file chooser|uploads?|pop-?ups?|camera|microphone|clipboard|notifications?)\b",
    re.I)
# Lun's own ground (UPSTREAM.md): these words weigh against the two above.
DRAWN = re.compile(
    r"\b(?:sidebar|column|spaces?|pins?|pinned|favourites?|folders?|tabs? (?:across|bar|row|strip)|tab's|new tab|split view|peeks?|floating field|address (?:bar|field|line)"
    r"|command (?:bar|field)|bookmarks? (?:bar|button)|toolbar|traffic lights|window buttons|window's buttons|site cards?|glass|liquid|theme|colours?|animation|animated|glides?|hover\w*"
    r"|settings ›|off unless turned on|off by default|shortcut|menu|little window|small window|agents?|mcp|bench|profiles?|icons?|tooltip|downloads? (?:button|row|line)|full screen)\b",
    re.I)
# Files Lun compares at each release (UPSTREAM.md).
IN_STEP = re.compile(r"^(?:Extension\w*|Crx|ApplePasswords\w*|Vault\w*|Import\w*|Reader\w*|Forms?|FormFill\w*|Shield\w*|YouTubeAds)\.swift$")


def group(text, files=()):
    """Where a line is listed: a guess from its words, to sort by."""
    whole, head = LINK.sub(r"\1", CREDIT.sub("", text)), short(text)
    if COST.search(COMMAND.sub("", whole)) or FAST.search(head) or MEASURED.search(" ".join([whole, *files])):
        return SPEED
    kept = sum(1 for f in files if IN_STEP.match(f.rsplit("/", 1)[-1]))
    web = 2 * len(SITES.findall(head)) + len(SITES.findall(whole)) + 4 * kept
    own = 2 * len(DRAWN.findall(head)) + len(DRAWN.findall(whole))
    return WEB if web and web >= own else REST


# What Lun has dealt with

def words(text, name="scripts/upstream-changelog.txt"):
    """The file: a number, a word and a note, a line each."""
    out = {}
    for at, line in enumerate(text.splitlines(), 1):
        entry = line.split("#", 1)[0].split()
        if not entry:
            continue
        key = " ".join(entry[:-1])
        if entry[-1] not in WORDS or not re.fullmatch(r"(?:idea )?\d+", key):
            sys.exit(f"{name}:{at}: a line is a number of Search's, or idea and its number, "
                     f"then {', '.join(WORDS[:-1])} or {WORDS[-1]}: {line}")
        out[int(key) if key.isdigit() else key] = entry[-1]
    return out


THEIRS = re.compile(r"\b(?:driceroland/Search|upstream|Search)\b")
# A number is Search's when it is said to be: "Search #12", "upstream PR
# #12", "driceroland/Search#12, #34".
CALLED = re.compile(r"\b(?:driceroland/Search|[Uu]pstream|Search)(?:'s)? ?(?:(?:PRs?|issues?|pull requests?) #?|#)(\d+)((?:(?:,| and|, and) #\d+)*)")
SHA = re.compile(r"\b(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{7,40}\b")
PICKED = re.compile(r"\(cherry picked from commit ([0-9a-f]{40})\)")
# Said of what Lun left where it was.
UNTAKEN = re.compile(r"\b(?:not ported|not taken|declined|left out|leaves? out|stays? out|would undo)\b", re.I)
TAKEN = re.compile(r"\bport(?:s|ed)?\b|\bfrom (?:upstream|driceroland|Search)\b|\btaken from\b", re.I)


def said(message):
    """What a commit of Lun's says of Search: numbers, and commits there,
    each with the word for it."""
    found, shas = {}, {sha: "ported" for sha in PICKED.findall(message)}
    for paragraph in re.split(r"\n\s*\n", message):
        for sentence in re.split(r"(?<=[.;]) +(?=[A-Z])", " ".join(paragraph.split())):
            if not THEIRS.search(sentence) or UNTAKEN.search(sentence):
                continue
            word = "ported" if TAKEN.search(sentence) else "own"
            for first, more in CALLED.findall(sentence):
                for number in [first, *re.findall(r"\d+", more)]:
                    found.setdefault(int(number), word)
            for idea in IDEA.findall(sentence):
                found.setdefault(f"idea {idea}", word)
            # A commit is theirs only if it is said to be, right there.
            if TAKEN.search(sentence):
                for sha in SHA.findall(sentence):
                    shas.setdefault(sha, word)
    return found, shas


def named(message):
    """The numbers a commit of Search's is about: in its first line, and
    those it says it closes."""
    head = message.split("\n", 1)[0]
    closes = re.findall(r"\b(?:close|fixe?|resolve)[sd]? #(\d+)", message, re.I)
    return numbers(head) + [int(n) for n in closes]


def dealt():
    """Every number Lun has dealt with, and the word for it."""
    log = subprocess.run(["git", "-C", str(ROOT), "log", "--format=%x00%B"], capture_output=True, text=True, errors="replace")
    if log.returncode != 0:
        sys.exit(f"git log: {log.stderr.strip()}")
    out, shas = {}, {}
    for message in log.stdout.split("\0"):
        if "upstream" in message.lower() or "Search" in message or "cherry picked" in message:
            for into, some in zip((out, shas), said(message)):
                for key, word in some.items():
                    into.setdefault(key, word)
    for sha, message in upstream_commits(sorted(shas)):
        for number in named(message):
            out[number] = "ported" if shas[sha] == "ported" else out.get(number, shas[sha])
    out.update(words(FILE.read_text()) if FILE.exists() else {})
    return out


# GitHub

def gh(*args, stdin=None):
    out = subprocess.run(["gh", *args], input=stdin, capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"gh {' '.join(args[:3])}: {out.stderr.strip()}")
    return out.stdout


def graphql(query, **values):
    fields = [arg for name, value in values.items() if value for arg in ("-f", f"{name}={value}")]
    return json.loads(gh("api", "graphql", "-f", f"query={query}", *fields))["data"]["repository"]


def upstream_commits(shas):
    """Search's commits by sha, short or whole: (sha, message). One that
    isn't there, Lun's own say, is passed over."""
    owner, name = UPSTREAM.split("/")
    for start in range(0, len(shas), 100):
        some = shas[start:start + 100]
        asked = " ".join(f'c{i}: object(expression: "{sha}") {{ ... on Commit {{ message }} }}' for i, sha in enumerate(some))
        found = graphql(f'{{ repository(owner: "{owner}", name: "{name}") {{ {asked} }} }}')
        for i, sha in enumerate(some):
            if (found.get(f"c{i}") or {}).get("message"):
                yield sha, found[f"c{i}"]["message"]


def changelog():
    return gh("api", f"repos/{UPSTREAM}/contents/CHANGELOG.md?ref=main", "-H", "Accept: application/vnd.github.raw")


def main_names(since):
    """Numbers named by the commits on Search's main since then, each with
    the newest commit that names it."""
    query = """query($since: GitTimestamp, $after: String) { repository(owner: "%s", name: "%s") {
      ref(qualifiedName: "refs/heads/main") { target { ... on Commit {
        history(first: 100, since: $since, after: $after) { pageInfo { hasNextPage endCursor } nodes { oid message } } } } } } }""" % tuple(UPSTREAM.split("/"))
    out, after = {}, None
    while True:
        page = graphql(query, since=since, after=after)["ref"]["target"]["history"]
        for commit in page["nodes"]:
            for number in NUMBER.findall(commit["message"]):
                out.setdefault(int(number), commit["oid"][:8])
        after = page["pageInfo"]["endCursor"]
        if not page["pageInfo"]["hasNextPage"]:
            return out


def pull_requests(since=None, first=None):
    """Search's pull requests touched since a day, or from a number on. A
    page of 50 at a time, no further than it has to go."""
    query = """query($after: String) { repository(owner: "%s", name: "%s") {
      pullRequests(first: 50, after: $after, orderBy: {field: %s, direction: DESC}) { pageInfo { hasNextPage endCursor }
        nodes { number title state createdAt updatedAt closedAt mergedAt mergeCommit { oid }
          comments(last: 5) { nodes { author { login } body } } files(first: 20) { totalCount nodes { path } } } } } }""" % (
        *UPSTREAM.split("/"), "CREATED_AT" if first else "UPDATED_AT")
    out, after = [], None
    while True:
        page = graphql(query, after=after)["pullRequests"]
        for pr in page["nodes"]:
            if (pr["number"] < first) if first else (pr["updatedAt"] < since):
                return out
            out.append(pr)
        after = page["pageInfo"]["endCursor"]
        if not page["pageInfo"]["hasNextPage"]:
            return out


# Pull requests that landed

LANDED = re.compile(r"\blanded\b|\b(?:in|on|to|into|в) main (?:as|как) `?[0-9a-f]{7,40}", re.I)


def landed(pr, commits):
    """How a pull request reached Search's main, or None if it hasn't:
    ("merged" or "landed", the commit if one is named)."""
    if pr["mergedAt"]:
        return "merged", ((pr.get("mergeCommit") or {}).get("oid") or "")[:8]
    if pr["state"] != "CLOSED":
        return None
    theirs = [c["body"] for c in pr["comments"]["nodes"] if (c["author"] or {}).get("login") == MAINTAINER]
    last = theirs[-1] if theirs else ""
    if LANDED.search(last):
        sha = SHA.search(last)
        return "landed", sha.group()[:8] if sha else commits.get(pr["number"], "")
    if pr["number"] in commits:
        return "landed", commits[pr["number"]]
    return None


def touched(files):
    """The app's own files by name, the rest as a count."""
    paths = [f["path"] for f in files["nodes"]]
    code = [p.rsplit("/", 1)[-1] for p in paths if p.startswith("Sources/")]
    others = files["totalCount"] - len(code)
    said = ", ".join(f"`{name}`" for name in code)
    if others:
        said += (" and " if said else "") + f"{others} other{'s' if others > 1 and code else ' file' if others == 1 else ' files'}"
    return said


# Writing the list

def tag(keys):
    return ", ".join(f"`Search #{k}`" if isinstance(k, int) else f"`{k}`" for k in keys)


def tick(keys, have):
    """The word for a line, from the first of its numbers that has one."""
    return next((have[key] for key in keys if key in have), None)


def grouped(rows):
    """The rows under their headings, what is left first in each. A row is
    (group, word or None, text)."""
    out = []
    for name in GROUPS:
        here = [row for row in rows if row[0] == name]
        if not here:
            continue
        left = [row for row in here if not row[1]]
        out += ["", f"## {name}: {len(left)} left of {len(here)}", ""]
        out += [f"- [ ] {text}" for _, _, text in left]
        out += [f"- [x] *{word}:* {text}" for _, word, text in here if word]
    return out


def counts(rows):
    tally = Counter(word for _, word, _ in rows if word)
    done = sum(tally.values())
    how = ", ".join(f"{tally[word]} {word}" for word in WORDS if tally[word])
    return f"{len(rows) - done} left, {done} dealt with" + (f" ({how})" if how else "")


HOW = ("Tick a line for good by naming its number in `scripts/upstream-changelog.txt`, "
       "or in the commit that ports it (UPSTREAM.md). The order is a guess from the words.")


def release_list(version, date, body, have):
    rows = []
    for kind, line in lines(body):
        keys = numbers(line)
        parts = (short(line), tag(keys), {"Added": "new", "Fixed": "fix"}.get(kind, kind.lower()))
        rows.append((group(line), tick(keys, have), " · ".join(part for part in parts if part)))
    name = "Search, not released yet" if version == UNRELEASED else f"Search {version}"
    when = f" of {date}" if date else ""
    return "\n".join([f"# {name}: what to take", "",
                      f"{len(rows)} lines in Search's changelog{when}: {counts(rows)}.", "", HOW, *grouped(rows)]) + "\n"


def together(versions):
    """What each number shares a line of the changelog with: the issue a
    pull request was for, and the other way round."""
    out = {}
    for _, _, body in versions:
        for _, line in lines(body):
            keys = numbers(line)
            for key in keys:
                out.setdefault(key, []).extend(k for k in keys if k != key)
    return out


def landed_list(prs, commits, have, since, shared):
    rows, how = [], Counter()
    for pr in sorted(prs, key=lambda pr: pr["closedAt"] or "", reverse=True):
        done = landed(pr, commits)
        if not done:
            continue
        how[done[0]] += 1
        paths = [f["path"] for f in pr["files"]["nodes"]]
        sha = f" as `{done[1]}`" if done[1] else ""
        parts = [quiet(pr["title"].strip()), tag([pr["number"]]), f"{done[0]}{sha} {pr['closedAt'][:10]}", touched(pr["files"])]
        if pr["number"] not in shared:
            parts.append("not in its changelog")
        keys = [pr["number"], *numbers(pr["title"]), *shared.get(pr["number"], [])]
        rows.append((group(pr["title"], paths), tick(keys, have), " · ".join(part for part in parts if part)))
    closed = sum(1 for pr in prs if pr["state"] == "CLOSED") - how["landed"]
    still = sum(1 for pr in prs if pr["state"] == "OPEN")
    return "\n".join([f"# Landed in Search since {since}", "",
                      f"{len(rows)} pull requests: {how['landed']} committed by hand and closed, {how['merged']} merged. "
                      f"{counts(rows)}. Not here: {closed} closed without landing, {still} still open.", "", HOW, *grouped(rows)]) + "\n"


def fit(text, command, limit=MAX_BODY):
    """The list cut to what an issue holds, and saying so: lines dealt with
    go first, then the last ones."""
    if len(text) <= limit:
        return text
    rows, note = text.splitlines(), "\n_{} lines didn't fit: `{}` prints them all._\n"
    size, gone = len(text) + len(note) + len(command) + 5, set()
    order = [i for i in reversed(range(len(rows))) if rows[i].startswith("- [x]")]
    order += [i for i in reversed(range(len(rows))) if rows[i].startswith("- [ ]")]
    for i in order:
        if size <= limit:
            break
        gone.add(i)
        size -= len(rows[i]) + 1
    return "\n".join(row for i, row in enumerate(rows) if i not in gone) + "\n" + note.format(len(gone), command)


def open_issue(version, text):
    title = f"Search {version}: what to take"
    same = json.loads(gh("issue", "list", "-R", REPO, "--state", "all", "--limit", "100",
                         "--search", f'in:title "{title}"', "--json", "title,url"))
    for issue in same:
        if issue["title"] == title:
            sys.exit(f"There is one already: {issue['url']}")
    body = fit(text.split("\n", 2)[2], f"python3 scripts/upstream_changelog.py {version}")
    print(gh("issue", "create", "-R", REPO, "--title", title, "--body-file", "-", stdin=body).strip())


def main():
    parser = argparse.ArgumentParser(description="What a release of Search changed, as a tick list for Lun.")
    parser.add_argument("version", nargs="?", help="1.0.30, or unreleased; the newest release if left out")
    parser.add_argument("--landed", nargs="?", const="", metavar="SINCE", help="pull requests landed since a day or from a number on")
    parser.add_argument("--issue", action="store_true", help="open one issue in Lun with the list, instead of printing it")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        return self_test()
    if args.issue and args.landed is not None:
        parser.error("--issue is for a release's list")

    if args.landed and not re.fullmatch(r"\d+|\d{4}-\d\d-\d\d", args.landed):
        parser.error("--landed takes a day (2026-12-20) or a number (2700)")

    versions = list(sections(changelog()))
    released = [v for v in versions if v[0] != UNRELEASED]
    if not released:
        sys.exit("Search's CHANGELOG.md has no version in it: has its shape changed?")
    if args.landed is not None:
        since = args.landed or datetime.strptime(released[0][1], "%d %B %Y").strftime("%Y-%m-%d")
        return print_landed(versions, **({"first": int(since)} if since.isdigit() else {"day": since}))

    wanted = (args.version or released[0][0]).lower().lstrip("v")
    found = next((v for v in versions if v[0] == wanted), None)
    if not found:
        sys.exit(f"Search's CHANGELOG.md has no {wanted}. It has {', '.join(v[0] for v in versions[:8])} and older.")
    if wanted == UNRELEASED:
        if args.issue:
            sys.exit("An issue is for a release: these lines can still change.")
    elif tuple(map(int, wanted.split("."))) <= BEGAN:
        sys.exit(f"Lun began from Search's main at {'.'.join(map(str, BEGAN))}: all of {wanted} came with it.")
    text = release_list(*found, dealt())
    if args.issue:
        open_issue(wanted, text)
    else:
        print(text, end="")


def print_landed(versions, first=None, day=None):
    prs = pull_requests(since=day and f"{day}T00:00:00Z", first=first)
    if day:
        # Touched since, but landed before: a comment came later.
        prs = [pr for pr in prs if not pr["closedAt"] or pr["closedAt"][:10] >= day]
    # A commit can be a while older than the word that it landed.
    start = min([pr["createdAt"] for pr in prs] or [f"{day}T00:00:00Z"])
    if day:
        start = max(start, (datetime.strptime(day, "%Y-%m-%d") - timedelta(days=14)).strftime("%Y-%m-%dT00:00:00Z"))
    print(landed_list(prs, main_names(start) if prs else {}, dealt(), f"`#{first}`" if first else day, together(versions)), end="")


def self_test():
    log = """# Changelog

## Unreleased

### Added
- One **new** thing. `swift test --filter A` Thanks [@someone](https://github.com/someone) ([#12](https://github.com/driceroland/Search/pull/12))

## 1.0.30 — 21 December 2026

### Fixed
- Two, at length. More of it. ([#34](https://github.com/driceroland/Search/issues/34)) Thanks [@a](https://github.com/a) ([#56](https://github.com/driceroland/Search/pull/56))
- Three (idea 78)
  over two rows.

### Held back
- Four.
"""
    found = list(sections(log))
    assert [(v, d) for v, d, _ in found] == [("unreleased", ""), ("1.0.30", "21 December 2026")], found
    assert [k for k, _ in lines(found[1][2])] == ["Fixed", "Fixed", "Held back"]
    assert [numbers(line) for _, line in lines(found[1][2])] == [[34, 56], ["idea 78"], []]

    # The first sentence, without what was run, who is thanked and the links.
    assert short(lines(found[0][2])[0][1]) == "One **new** thing."
    assert short("⌘F skips text that is clipped away for screen readers. Then more. `./test-find`. Thanks [@a](b) ([#1](c))") \
        == "⌘F skips text that is clipped away for screen readers."
    assert short("A page (as `a. B` does. Say) is read whole, e.g. This one, by 1.0.29 too. Then more.") \
        == "A page (as `a. B` does. Say) is read whole, e.g. This one, by 1.0.29 too."
    long = short("**Settings › A, long, name** has " + "many words, " * 40 + "and an end.")
    assert long.endswith("words …") and len(long) <= LENGTH + 2, long
    assert short("Pages run `document.execCommand(\"copy\")` and `@match` again, as they did before.").count("`") == 4
    assert short("Asked by @someone on a page of theirs, as #12 says it should be.") \
        == f"Asked by @{ZWSP}someone on a page of theirs, as `Search #12` says it should be."

    assert quiet("https://github.com/a/b/issues/12#x, a/b#12, #12, `#12` and @me") == f"`a/b#12`, `a/b#12`, `Search #12`, `#12` and @{ZWSP}me"

    assert group("Removing pages from History updates the list once, in less time") == SPEED
    assert group("Extensions that copy from an offscreen page put the text on the clipboard") == WEB
    assert group("The sidebar's pinned rows keep their folder") == REST
    assert group("A smaller fix", ["Sources/Search/ExtensionShims.swift"]) == WEB

    # Only what is said to be Search's: Lun has numbers of its own.
    assert said("Ported from upstream Search #2174. Fixes #1176.") == ({2174: "ported"}, {})
    assert said("From upstream Search cee8dbc1 (#1752, bug 1).") == ({}, {"cee8dbc1": "ported"})
    assert said("Port of driceroland/Search#1970, #1972") == ({1970: "ported", 1972: "ported"}, {})
    assert said("Could get cookies. Fixes #1307 (upstream Search #2276).") == ({2276: "own"}, {})
    assert said("Bookmarklets stay out: upstream declined them (Search#2015).") == ({}, {})
    assert said("fix: a thing (#99)\n\nAs Search 1.0.20 did, in 1234 rows.") == ({}, {})
    assert said("x\n\n(cherry picked from commit " + "ab12" * 10 + ")")[1] == {"ab12" * 10: "ported"}
    assert named("Tabs: a thing (#2796 review, idea 5)\n\nAs #1 does. Fixes #2784") == [2796, "idea 5", 2784]

    assert words("# a note\n12 ported # Lun #3\n\nidea 4 no\n") == {12: "ported", "idea 4": "no"}
    assert tick([1, 2], {2: "own"}) == "own" and tick([], {2: "own"}) is None

    def pr(number, state, *comments, merged=None):
        return {"number": number, "state": state, "mergedAt": merged, "mergeCommit": {"oid": "f" * 40} if merged else None,
                "comments": {"nodes": [{"author": {"login": who}, "body": body} for who, body in comments]}}
    assert landed(pr(1, "MERGED", merged="2026-12-01"), {}) == ("merged", "f" * 8)
    assert landed(pr(2, "CLOSED", (MAINTAINER, "landed on main as aff7d49d, thanks!")), {}) == ("landed", "aff7d49d")
    assert landed(pr(3, "CLOSED", (MAINTAINER, "thanks, but one thing before it can land")), {}) is None
    assert landed(pr(4, "CLOSED", ("someone", "it landed on main as aff7d49d?")), {}) is None
    assert landed(pr(5, "CLOSED"), {5: "12345678"}) == ("landed", "12345678")
    assert landed(pr(6, "OPEN"), {6: "12345678"}) is None
    assert together(found) == {12: [], 34: [56], 56: [34], "idea 78": []}
    assert touched({"totalCount": 4, "nodes": [{"path": "Sources/Search/Side.swift"}, {"path": "Tests/a.py"}]}) == "`Side.swift` and 3 others"

    text = "\n".join(["# T", "", "x"] + [f"- [ ] {i:03}" for i in range(60)] + [f"- [x] {i:03}" for i in range(60)]) + "\n"
    cut = fit(text, "do it", 500)
    assert len(cut) <= 500 and "- [x]" not in cut and "- [ ] 000" in cut and "lines didn't fit: `do it`" in cut, len(cut)
    if FILE.exists():
        words(FILE.read_text())
    print("ok")


if __name__ == "__main__":
    main()
