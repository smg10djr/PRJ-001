import unittest
from unittest.mock import patch
import dashboard as d

LOG = ("2026-12-18T18:28:24Z PASS pg_engine 24.1s  46 runs, 675 assertions, "
       "0 failures, 0 errors, 0 skips\nCHECK PASS (1 steps).\n")
RUN = dict(head_sha="a"*40, id=123, run_number=99, conclusion="success")
JOBS = [dict(name=f"bin/check.rb ({name})", id=i, conclusion="success")
        for i, name in enumerate(("SQLite", "PostgreSQL 16"))]


class Dashboard(unittest.TestCase):
    def test_summary(self):
        self.assertIn("총 92건", d.summary(RUN, JOBS, {0: LOG, 1: LOG}))

    def test_ansi(self):
        with patch.object(d.subprocess, "check_output", return_value=LOG.replace(
                "PASS pg", "\x1b[32mPASS\x1b[0m pg").encode()) as call, \
                patch.dict(d.os.environ, GITHUB_REPOSITORY="test/repo"):
            self.assertEqual(d.counts(d.api("jobs/1/logs", raw=True))[0], 46)
            self.assertIn("--allow-escape-sequences", call.call_args.args[0])

    def test_partial(self):
        self.assertIsNone(d.counts(LOG.replace("1 steps", "2 steps")))
        self.assertIsNone(d.counts(LOG.replace("runs", "unknown")))
        self.assertIsNone(d.counts(LOG + LOG))
        self.assertIn("미확인", d.summary(RUN, JOBS, {0: LOG}))

    def test_failure(self):
        output = d.summary(dict(RUN, conclusion="failure"), [dict(JOBS[0], conclusion="failure")], {})
        self.assertIn("SQLite 실패", output)
        self.assertNotIn("총 ", output)

    def test_preserve(self):
        old = "before" + d.START + "old" + d.END + "after"
        new = d.START + "new" + d.END
        self.assertEqual(d.replace(old, new), "before" + new + "after")
        self.assertEqual(d.replace(d.replace(old, new), new), d.replace(old, new))
        for bad in ("", old+old, d.END+d.START):
            with self.assertRaises(ValueError):
                d.replace(bad, new)

    def test_metadata(self):
        p = dict(number=5, title="WMS\n[bad](https://example.com) @user <!-- -->")
        bot = dict(author=dict(login="github-actions[bot]"), commit=dict(message=d.BOT))
        text = d.block("CI", [p], [], [bot])
        self.assertIn("열린 PR 1건", text)
        for item in ("@user", "[bad]", d.BOT, "example.com) @"):
            self.assertNotIn(item, text)

    def test_collect(self):
        data = [{"workflow_runs": [RUN]}, {"jobs": JOBS}, LOG, LOG, [],
                [dict(number=3, title="done", merged_at="2026-12-19"),
                 dict(number=4, title="closed", merged_at=None)],
                [dict(sha="b"*40, commit=dict(message="fix"))]]
        with patch.object(d, "api", side_effect=data):
            text = d.collect()
        for value in ("총 92건", "열린 PR 0건", "[#3]", "bbbbbbb"):
            self.assertIn(value, text)
        self.assertNotIn("[#4]", text)


if __name__ == "__main__":
    unittest.main()
