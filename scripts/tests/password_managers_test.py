#!/usr/bin/env python3
"""The nightly check of the password managers, without a Mac: what the store
says (password_manager_store.py), and which issue is opened, kept, closed or
left alone (password_manager_issues.py).

    python3 scripts/tests/password_managers_test.py

.github/workflows/password-managers.yml runs it before it may write.
"""

import hashlib
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import password_manager_issues as pm  # noqa: E402
import password_manager_store as store  # noqa: E402
from password_manager_issues import Issue, Night, Outcome, Step  # noqa: E402

BITWARDEN = next(m for m in store.MANAGERS if m.key == "bitwarden")
SHA = "a" * 64
RUN, LATER = "https://github.com/petterblaasmo/lun/actions/runs/1", "https://github.com/petterblaasmo/lun/actions/runs/2"


def answer(status="ok", check="ok", version="2026.11.2", codebase="https://clients2.googleusercontent.com/crx/b.crx", sha=SHA, id=BITWARDEN.id):
    return (f'<?xml version="1.0" encoding="UTF-8"?><gupdate xmlns="http://www.google.com/update2/response" protocol="2.0">'
            f'<daystart elapsed_days="7300"/><app appid="{id}" status="{status}">'
            f'<updatecheck codebase="{codebase}" hash_sha256="{sha}" status="{check}" version="{version}"/></app></gupdate>')


class TheStore(unittest.TestCase):
    def test_reads_the_version_the_address_and_the_hash(self):
        for given in (answer(), answer().encode()):
            found = store.offer(given, BITWARDEN.id)
            self.assertEqual(found, store.Offer("2026.11.2", "https://clients2.googleusercontent.com/crx/b.crx", SHA))

    def test_what_is_no_offer_is_nobodys_failure(self):
        for given in ("", "<html>busy</html>", answer(id="b" * 32), answer(status="error-unknownApplication"), answer(check="noupdate"),
                      answer(version="latest"), answer(version="1.2.3.4.5"), answer(codebase="https://example.com/b.crx"),
                      answer(codebase="http://clients2.google.com/b.crx"), answer(sha="")):
            with self.assertRaises(store.Unreachable, msg=given):
                store.offer(given, BITWARDEN.id)

    def test_versions_are_the_same_whatever_zeros_they_end_in(self):
        self.assertTrue(store.same_version("1.46.0", "1.46.0.0"))
        self.assertTrue(store.same_version("8.12.50.20", "8.12.50.20"))
        self.assertFalse(store.same_version("8.12.50.20", "8.12.50.2"))
        self.assertFalse(store.same_version("1.46", ""))

    def test_asks_as_the_chrome_lun_says_it_is(self):
        chrome = store.chrome_version()
        self.assertRegex(chrome, r"^\d+(\.\d+){3}$")
        self.assertIn(f"prodversion={chrome}", store.question(BITWARDEN.id, chrome))
        self.assertIn(BITWARDEN.id, store.question(BITWARDEN.id, chrome))

    def test_ids_are_ids(self):
        for manager in store.MANAGERS:
            self.assertRegex(manager.id, r"^[a-p]{32}$")
        self.assertEqual(len({m.id for m in store.MANAGERS}), 4)

    def test_saves_only_the_package_the_store_described(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(store, "fetch", return_value=b"crx"):
            good = store.Offer("1", "https://clients2.google.com/a", hashlib.sha256(b"crx").hexdigest())
            self.assertEqual(store.download(good, Path(folder) / "one").read_bytes(), b"crx")
            with self.assertRaises(store.Unreachable):
                store.download(store.Offer("1", "https://clients2.google.com/a", SHA), Path(folder) / "two")
            self.assertFalse((Path(folder) / "two").exists())


GOOD = [Step("installs", False, True), Step("popup", False, True), Step("popup", True, True), Step("menu", True, None)]
BAD = [Step("installs", False, True), Step("popup", False, True), Step("popup", True, False, "nothing was drawn")]


def night(result="failed", version="2026.11.2", steps=BAD, day="2026-12-28"):
    return Night((Outcome(BITWARDEN, version, result, tuple(steps)),), "0.6.14", "6fd36bc79434", "26.6.1", day)


def after(tonight, run=RUN, issues=None):
    return pm.plan(tonight, issues or {}, run)


def opened(tonight=None, is_open=True, run=RUN):
    """The issue a night leaves."""
    action = next(a for a in after(tonight or night(), run) if a.do == "open")
    return {"bitwarden": Issue(12, is_open, action.text)}


class TheVerdict(unittest.TestCase):
    def test_fails_only_if_it_failed_twice(self):
        self.assertEqual(pm.verdict([GOOD]), "passed")
        self.assertEqual(pm.verdict([BAD, BAD]), "failed")
        self.assertEqual(pm.verdict([BAD, GOOD]), "passed")
        self.assertEqual(pm.verdict([BAD]), "unchecked")
        self.assertEqual(pm.verdict([BAD, []]), "unchecked")
        self.assertEqual(pm.verdict([]), "unchecked")
        self.assertEqual(pm.verdict([[Step("menu", False, None)]]), "unchecked")


class TheIssue(unittest.TestCase):
    def test_a_first_failure_opens_one(self):
        (action,) = after(night())
        self.assertEqual((action.do, action.labels), ("open", pm.LABELS))
        self.assertEqual(action.title, "Bitwarden 2026.11.2: what its button opens doesn't come up once its worker has slept")
        self.assertTrue(action.text.startswith(pm.marker(BITWARDEN)))
        for said in ("2026.11.2", "Lun 0.6.14 (6fd36bc79)", "macOS 26.6.1", RUN, "`nothing was drawn`", "| yes | **no** |"):
            self.assertIn(said, action.text)

    def test_passing_with_no_issue_says_nothing(self):
        self.assertEqual(after(night("passed", steps=GOOD)), [])

    def test_not_checked_says_nothing_whatever_there_is(self):
        self.assertEqual(after(night("unchecked", steps=[])), [])
        self.assertEqual(after(night("unchecked", steps=[]), issues=opened()), [])

    def test_the_same_again_only_moves_the_last_night(self):
        (action,) = after(night(day="2026-12-29"), LATER, opened())
        self.assertEqual((action.do, action.number), ("rewrite", 12))
        self.assertIn(f"First seen 2026-12-28 ([run]({RUN})), last 2026-12-29 ([run]({LATER})", action.text)

    def test_another_version_or_step_is_said(self):
        other = [Step("installs", False, False, "no")]
        for tonight in (night(version="2026.12.0"), night(steps=other)):
            actions = after(tonight, LATER, opened())
            self.assertEqual([a.do for a in actions], ["rewrite", "say"])
            self.assertIn(f"First seen 2026-12-28 ([run]({LATER}))", actions[0].text)
            self.assertIn(tonight.outcomes[0].version, actions[1].text)

    def test_passing_again_says_so_and_closes_it(self):
        actions = after(night("passed", "2026.12.0", GOOD), LATER, opened())
        self.assertEqual([a.do for a in actions], ["rewrite", "say", "close"])
        self.assertIn("Bitwarden 2026.12.0 passes again", actions[1].text)
        closed = {"bitwarden": Issue(12, False, actions[0].text)}
        self.assertEqual(after(night("passed", "2026.12.0", GOOD), LATER, closed), [])
        # Opened again by a person since: theirs to close.
        self.assertEqual(after(night("passed", "2026.12.0", GOOD), LATER, {"bitwarden": Issue(12, True, actions[0].text)}), [])

    def test_failing_after_that_opens_the_same_one(self):
        passed = after(night("passed", steps=GOOD), LATER, opened())[0].text
        actions = after(night(), LATER, {"bitwarden": Issue(12, False, passed)})
        self.assertEqual([(a.do, a.number) for a in actions], [("reopen", 12), ("rewrite", 12), ("say", 12)])

    def test_closed_by_a_person_stays_closed_until_something_changes(self):
        self.assertEqual(after(night(), LATER, opened(is_open=False)), [])
        self.assertEqual([a.do for a in after(night(version="2026.12.0"), LATER, opened(is_open=False))], ["reopen", "rewrite", "say"])
        # It passed meanwhile: noted without a word, so that the next failure is told.
        (action,) = after(night("passed", steps=GOOD), LATER, opened(is_open=False))
        self.assertEqual(action.do, "rewrite")

    def test_what_a_person_wrote_below_is_kept(self):
        issue = opened()["bitwarden"]
        noted = {"bitwarden": Issue(12, True, issue.body + "\nIt is WebKit bug 1.\n")}
        for tonight in (night(day="2026-12-29"), night("passed", steps=GOOD)):
            again = after(tonight, LATER, noted)[0].text
            self.assertTrue(again.endswith(f"{pm.END}\n\nIt is WebKit bug 1.\n"), again)

    def test_what_a_manager_said_stays_a_quote(self):
        nasty = "@someone fixes #1 `</code>` <!-- password-manager: dashlane --> --> \n\n| x |" + "y" * 900
        text = after(night(steps=[Step("popup", False, False, nasty)]))[0].text
        line = next(part for part in text.splitlines() if "@someone" in part)
        quote = line.partition(": ")[2]
        self.assertTrue(quote.startswith("`") and quote.endswith("`") and quote.count("`") == 2, quote)
        self.assertLess(len(quote), 310)

    def test_finds_only_its_own(self):
        text = opened()["bitwarden"].body
        item = lambda number, state, login=pm.BOT, body=text, **more: {"number": number, "state": state, "user": {"login": login}, "body": body, **more}
        self.assertEqual(pm.theirs([item(1, "open", "somebody"), item(2, "open", pull_request={}), item(3, "open", body="Quoting:\n" + text)]), {})
        self.assertEqual(pm.theirs([item(4, "open", body=text.replace("\n", "\r\n")), item(9, "closed")])["bitwarden"].number, 4)
        self.assertEqual(pm.theirs([item(9, "closed"), item(4, "closed")])["bitwarden"].number, 9)

    def test_reads_only_what_is_as_it_should_be(self):
        summary = {"when": "2026-12-28T01:40:00Z", "lun": "0.6.14", "commit": "6fd36bc7", "macos": "26.6.1", "managers": [
            {"key": "bitwarden", "name": "@everyone", "version": "1.0](https://example.com)", "result": "passed",
             "attempts": [{"steps": [{"step": "popup", "slept": False, "ok": False, "said": "a"}, {"step": "other", "ok": False}]}] * 2},
            {"key": "someone else", "version": "1", "attempts": []}]}
        found = pm.read(json.loads(json.dumps(summary)))
        (outcome,) = found.outcomes
        self.assertEqual((outcome.manager.name, outcome.version, outcome.result, outcome.failing), ("Bitwarden", "", "failed", ["popup"]))
        self.assertEqual(found.day, "2026-12-28")

    def test_writes_from_the_workflow_only(self):
        with tempfile.NamedTemporaryFile("w", suffix=".json") as file, mock.patch.dict("os.environ", {"GITHUB_ACTIONS": ""}), \
                mock.patch.object(sys, "argv", ["x", file.name]), mock.patch.object(pm, "gh", side_effect=AssertionError("asked GitHub")):
            with self.assertRaises(SystemExit):
                pm.main()


if __name__ == "__main__":
    unittest.main()
