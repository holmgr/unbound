"""Reject incomplete or wrongly ranked performance evidence."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from measurements import footprint, timings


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


class FootprintChecks(unittest.TestCase):
    @staticmethod
    def rows(peak=480_000_000, growth=0):
        return [f"LAB:memory:{n}:240000000:{30_000_000+n*growth}:{peak}".encode() for n in range(1, 21)]

    def test_requires_realistic_high_water_mark_and_every_cycle(self):
        for batch in [self.rows()[1:], self.rows() + self.rows()[:1], self.rows(peak=100)]:
            with self.assertRaises(ValueError):
                footprint(batch)

    def test_flags_sustained_growth_and_exact_budget_boundary(self):
        self.assertTrue(footprint(self.rows()).within_budget)
        self.assertFalse(footprint(self.rows(peak=1_000_000_000)).within_budget)
        self.assertFalse(footprint(self.rows(growth=500_000)).within_budget)
        self.assertEqual(footprint(self.rows(growth=1_000_000)).groups, (33, 38, 43, 48))


if __name__ == "__main__":
    unittest.main()
