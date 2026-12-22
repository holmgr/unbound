"""Reject incomplete or wrongly ranked performance evidence."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from measurements import timings


def samples():
    return [f"LAB:timing:{source}-{scheme}:{n}:{n * 1000}".encode()
            for source in ("local", "cache") for scheme in ("light", "dark") for n in range(20, 0, -1)]


class LatencyChecks(unittest.TestCase):
    def test_requires_exactly_twenty_samples_for_each_case(self):
        for batch in [samples()[1:], samples() + samples()[0:1], [b"LAB:timing:local-light:20:0"] + samples()[1:]]:
            with self.assertRaises(ValueError):
                timings(batch)

    def test_uses_nineteenth_ordered_sample(self):
        result = timings(samples())
        self.assertEqual(len(result), 4)
        self.assertEqual(result["cache-dark"].p95, 19000)
        self.assertEqual(result["cache-dark"].peak, 20000)
        self.assertEqual(result["cache-dark"].first, 1000)
        self.assertTrue(result["cache-dark"].within_budget)

    def test_applies_independent_thresholds(self):
        batch = [b":".join(row.split(b":")[:4] + [b"1500000"]) for row in samples()]
        result = timings(batch)
        self.assertFalse(result["cache-light"].within_budget)
        self.assertTrue(result["local-light"].within_budget)


if __name__ == "__main__":
    unittest.main()
