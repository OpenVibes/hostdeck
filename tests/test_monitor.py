"""Tests for the 24-hour temperature history in helpers/linux/hostdeck-monitor.py.

    python3 -m unittest discover -s tests -v

HOME points into a temporary directory, so a real monitor's history is never touched.
"""
import importlib.util, json, os, subprocess, sys, tempfile, time, types, unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "helpers", "linux", "hostdeck-monitor.py")


def load():
    spec = importlib.util.spec_from_file_location("hostdeck_monitor", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def dump(buckets):
    with tempfile.TemporaryDirectory() as home:
        folder = os.path.join(home, ".local", "share", "hostdeck-monitor")
        os.makedirs(folder)
        with open(os.path.join(folder, "state.json"), "w") as f:
            json.dump({"version": 1, "updated_at": time.time(), "buckets": buckets}, f)
        out = subprocess.run([sys.executable, SCRIPT, "--dump"], env={**os.environ, "HOME": home},
                             capture_output=True, text=True, timeout=30, check=True)
        return json.loads(out.stdout)["history"]


class Temperatures(unittest.TestCase):
    def setUp(self):
        self.m = load()
        self.start = int(time.time() // 60) * 60 - 1439 * 60

    def bucket(self, i, temps):
        b = {"ts": self.start + i * 60, "rx_b": 0, "tx_b": 0, "ts_rx_b": 0, "ts_tx_b": 0, "rx_peak": 0, "tx_peak": 0}
        for t in temps:
            self.m.add_temp(b, "cpu", t)
            self.m.add_temp(b, "gpu", None)
        return b

    def test_one_spike_a_minute_moves_the_peak_not_the_average(self):
        hist = dump([self.bucket(i, [45.0] * 29 + [100.0]) for i in range(1440)])
        self.assertLessEqual(len(hist), 121)
        for p in hist:
            self.assertEqual(p["cpu_t"], 100.0)
            self.assertAlmostEqual(p["cpu_avg"], 46.8, places=1)
            self.assertIsNone(p["gpu_t"])
            self.assertIsNone(p["gpu_avg"])

    def test_average_counts_readings_not_minutes(self):
        chunk = [self.bucket(0, [40.0] * 30), self.bucket(1, [100.0] * 10)]
        self.assertEqual(self.m.avg_temp(chunk, "cpu"), 55.0)

    def test_history_saved_before_averages_still_loads(self):
        old = [{**self.bucket(i, []), "cpu_t": 97.0, "gpu_t": 60.0} for i in range(1440)]
        for p in dump(old):
            self.assertEqual((p["cpu_t"], p["cpu_avg"]), (97.0, None))

    def test_a_minute_saved_mid_upgrade_keeps_its_peak(self):
        b = {"cpu_t": 97.0}
        self.m.add_temp(b, "cpu", 50.0)
        self.assertEqual((b["cpu_t"], b["cpu_sum"], b["cpu_n"]), (97.0, 50.0, 1))


class Culprit(unittest.TestCase):
    def test_ps_never_blames_itself(self):
        m = load()
        out = types.SimpleNamespace(returncode=0, stdout=" 700 ps -\n 626 blender -\n")
        with mock.patch.object(m.subprocess, "run", return_value=out):
            self.assertEqual(m.top_cpu_service(), "blender (626%)")


if __name__ == "__main__":
    unittest.main()
