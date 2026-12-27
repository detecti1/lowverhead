"""Offline tests for the paired sampler and its CSV export."""
import csv
import io
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest

import run
from export import export


def fixture(steps=180):
    # A busy Stats and an idle Lowverhead. Reads are 1/512 second apart.
    rows = []
    for i in range(steps + 1):
        for app in range(2):
            t = 0 if app else i
            rows.append(dict(step=i, pid=11+app, elapsed=i+app/512, birth=21+app,
                             cpu_s=t/8, children_s=t/16, irq=t, idle=2*t, child_irq=3*t, child_idle=4*t,
                             rss=512 << 20, footprint=(300-i) << 20, instructions=500000000*t,
                             cycles=250000000*t, nJ=2000000*t))
    busy = dict(seconds=steps, cpu_pct=12.5, cpu_with_children_pct=18.75, median_pct=12.5,
                p95_pct=12.5, instructions_per_s=500000000, cycles_per_s=250000000,
                effective_GHz=2, ipc=2, process_mJ=2*steps, irq=4*steps, idle=6*steps,
                rss_MiB=512, footprint_MiB=300-steps/2)
    idle = dict.fromkeys(busy, 0)
    idle.update(seconds=steps, effective_GHz=None, ipc=None, rss_MiB=512, footprint_MiB=300-steps/2)
    return rows, dict(settings={name: dict(version="1", stored={}) for name in run.APPS},
                      differences=[], results=dict(Stats=busy, Lowverhead=idle),
                      processes=dict(Stats=dict(pid=11, birth=21), Lowverhead=dict(pid=12, birth=22)))


class Samples(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)

    def write(self, rows, summary):
        with (self.folder / "samples.csv").open("w") as stream:
            writer = csv.DictWriter(stream, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
        (self.folder / "report.json").write_text(json.dumps(summary))

    def reject(self, rows, summary):
        self.write(rows, summary)
        stream = io.StringIO()
        with self.assertRaises((ValueError, KeyError)):
            export(self.folder, stream)
        self.assertEqual(stream.getvalue(), "")

    def test_valid_pair(self):
        rows, summary = fixture()
        start = dict(Stats=(11, 0, None), Lowverhead=(12, 0, None), helper=(13, 1, None))
        for cpu, expected in ((1.25, {"ps_cpu_s_only": 0.25}), (0, {"unavailable": "ps CPU time decreased"})):
            processes, results = run.summarize(rows, start, dict(start, helper=(13, cpu, None)), 180)
            self.assertEqual(processes, summary["processes"])
            self.assertEqual(results.pop("helper"), expected)
            self.assertEqual(results, summary["results"])
        self.write(rows, summary)
        stream = io.StringIO()
        export(self.folder, stream)
        lines = stream.getvalue().splitlines()
        self.assertEqual(len(lines), 13)
        self.assertEqual(lines[1], "Stats,0,30,30.0,3.75,1.875,15000000000,7500000000,60000000,30,90,60,120,284.5")

    def test_intermediate_reset(self):
        rows, _ = fixture()
        for key in ("cpu_s", "children_s", "irq", "idle", "child_irq", "child_idle",
                    "instructions", "cycles", "nJ"):
            with self.subTest(key=key):
                series = rows[::2]
                series[10] = dict(series[10], **{key: 0})
                with self.assertRaises(ValueError):
                    run.report(series, 180)
        rows[20]["nJ"] = 0
        self.reject(rows, fixture()[1])

    def test_invalid_sample(self):
        for key, value in (("birth", 23), ("pid", 13), ("step", 8), ("elapsed", 8),
                           ("elapsed", 10.6), ("rss", -1)):
            with self.subTest(key=key):
                rows, summary = fixture()
                rows[20][key] = value
                self.reject(rows, summary)
        rows, summary = fixture()
        del rows[20]
        self.reject(rows, summary)

    def test_pair_mismatch(self):
        rows, summary = fixture()
        longer, other = fixture(210)
        other["results"]["Stats"] = summary["results"]["Stats"]
        self.reject(rows + longer[len(rows)+1::2], other)
        for key in ("pid", "birth", "elapsed"):
            with self.subTest(key=key):
                rows, summary = fixture()
                for row in rows[1::2]:
                    row[key] += 1
                self.reject(rows, summary)
        rows, summary = fixture()
        rows[20], rows[21] = rows[21], rows[20]
        self.reject(rows, summary)
        rows, _ = fixture()
        rows[20]["elapsed"], rows[21]["elapsed"] = 9.51, 10.49
        with self.assertRaises(ValueError):
            run.paired_samples(rows, [11, 12])

    def test_inconsistent_report(self):
        rows, summary = fixture()
        summary["settings"]["Stats"]["stored"]["CPU_state"] = True
        self.reject(rows, summary)
        del summary["settings"]
        self.reject(rows, summary)
        rows, summary = fixture()
        summary["results"]["Lowverhead"]["cpu_pct"] = 1
        self.reject(rows, summary)
        del summary["results"]["Lowverhead"]
        self.reject(rows, summary)

    def test_application_changes(self):
        home = os.environ["HOME"]
        self.addCleanup(os.environ.__setitem__, "HOME", home)
        os.environ["HOME"] = str(self.folder)
        peers = {}
        for pid, name in enumerate(run.APPS, 11):
            exe = self.folder / name / "Contents/MacOS" / name
            exe.parent.mkdir(parents=True)
            exe.touch()
            (exe.parents[1] / "Info.plist").write_bytes(plistlib.dumps(
                dict(CFBundleIdentifier=name, CFBundleShortVersionString="1")))
            peers[name] = (pid, 0, exe)
        config = {k: run.settings(p) for k, (_, _, p) in peers.items()}
        files = {k: p.stat() for k, (_, _, p) in peers.items()}
        run.validate_apps(peers, peers, config, files)
        prefs = self.folder / "Library/Preferences/Stats.plist"
        prefs.parent.mkdir(parents=True)
        prefs.write_bytes(plistlib.dumps({"CPU_state": False}))
        with self.assertRaisesRegex(SystemExit, "settings changed"):
            run.validate_apps(peers, peers, config, files)
        prefs.unlink()
        replacement = self.folder / "replacement"
        replacement.touch()
        replacement.replace(peers["Stats"][2])
        with self.assertRaisesRegex(SystemExit, "replaced"):
            run.validate_apps(peers, peers, config, files)

    def test_counter_failure(self):
        binary = self.folder / "counters"
        subprocess.run(["xcrun", "clang", "-Wall", "-Werror", run.HERE / "counters.c", "-o", binary], check=True)
        missing = 2147483647
        with self.assertRaises(subprocess.CalledProcessError):
            run.sample(binary, self.folder / "samples.csv", 0, [os.getpid(), missing])
        # An inaccessible optional peer contributes no row, even at zero load.
        with subprocess.Popen(["sleep", "5"]) as peer:
            try:
                run.sample(binary, self.folder / "samples.csv", 0, [os.getpid(), peer.pid, missing])
                rows = run.read_samples(self.folder / "samples.csv")
                self.assertEqual([r["pid"] for r in rows], [os.getpid(), peer.pid])
            finally:
                peer.terminate()


if __name__ == "__main__":
    unittest.main()
