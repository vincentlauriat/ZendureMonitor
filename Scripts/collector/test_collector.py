"""Tests of the collector's pure logic: python3 -m unittest Scripts/collector/test_collector.py"""

import importlib.util
import os
import sqlite3
import sys
import tempfile
import unittest
from datetime import datetime

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("collector", os.path.join(HERE, "zendure-collector.py"))
collector = importlib.util.module_from_spec(spec)
sys.modules["collector"] = collector
spec.loader.exec_module(collector)


def device(solar=0, home=0, grid_in=0, pack_in=0, pack_out=0, soc=None, packs=1):
    payload = {"properties": {"solarInputPower": solar, "outputHomePower": home,
                              "gridInputPower": grid_in, "packInputPower": pack_in,
                              "outputPackPower": pack_out},
               "packData": [{"sn": str(i)} for i in range(packs)]}
    if soc is not None:
        payload["properties"]["electricLevel"] = soc
    return collector.parse_device(payload)


class CombineTests(unittest.TestCase):
    def test_powers_are_summed_and_soc_weighted_by_packs(self):
        sample = collector.combine([device(solar=300, soc=40, packs=1),
                                    device(solar=500, soc=70, packs=2)], None)
        self.assertEqual(sample["solar"], 800)
        self.assertAlmostEqual(sample["soc"], (40 + 140) / 3)

    def test_battery_is_signed_discharge_positive(self):
        sample = collector.combine([device(pack_in=600), device(pack_out=200)], None)
        self.assertEqual(sample["battery"], 400)

    def test_home_adds_ct_draw_minus_ac_charging(self):
        sample = collector.combine([device(home=250, grid_in=780)], 800)
        self.assertEqual(sample["grid"], 20)
        self.assertEqual(sample["home"], 270)

    def test_grid_is_none_without_meter(self):
        sample = collector.combine([device(home=250)], None)
        self.assertIsNone(sample["grid"])
        self.assertEqual(sample["home"], 250)

    def test_ct_total_falls_back_to_phases(self):
        self.assertEqual(collector.parse_ct({"a_aprt_power": 10, "b_aprt_power": 5}), 15)
        self.assertEqual(collector.parse_ct({"total_power": 2089}), 2089)


class StorageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.NamedTemporaryFile(suffix=".sqlite", delete=False)
        collector.DB_PATH = self.tmp.name
        self.conn = collector.db()

    def tearDown(self):
        self.conn.close()
        os.unlink(self.tmp.name)

    def test_curves_match_daycurves_shape_with_means_and_gaps(self):
        moment = datetime(2026, 11, 30, 10, 2)
        a = collector.combine([device(solar=400, pack_in=600, soc=50)], 120)
        b = collector.combine([device(solar=600, pack_out=200, soc=52)], 120)
        collector.record(self.conn, a, moment, None)
        collector.record(self.conn, b, moment.replace(minute=3), 10)
        result = collector.curves(self.conn, "2026-11-30")
        self.assertEqual(set(result), {"day", *collector.SERIES, *collector.TOTALS})
        self.assertEqual(len(result["solar"]["sum"]), 288)
        self.assertEqual(result["solar"]["count"][120], 2)
        self.assertEqual(result["solar"]["sum"][120], 1000)
        self.assertEqual(result["battery"]["sum"][120], 400)  # 600 puis −200
        self.assertEqual(result["solar"]["count"][119], 0)    # trou
        # Le pas de 10 s crédite le second échantillon.
        self.assertAlmostEqual(result["solarWh"], 600 * 10 / 3600)
        self.assertAlmostEqual(result["chargedWh"], 200 * 10 / 3600)
        self.assertAlmostEqual(result["dischargedWh"], 0)

    def test_grid_series_absent_without_meter(self):
        collector.record(self.conn, collector.combine([device(solar=10)], None),
                         datetime(2026, 11, 30, 0, 0), None)
        result = collector.curves(self.conn, "2026-11-30")
        self.assertEqual(sum(result["grid"]["count"]), 0)

    def test_unknown_day_returns_none(self):
        self.assertIsNone(collector.curves(self.conn, "2026-01-01"))

    def test_period_totals_carry_energies_and_coverage(self):
        with_ct = collector.combine([device(solar=600, home=300, pack_out=100)], 50)
        collector.record(self.conn, with_ct, datetime(2026, 11, 29, 10, 0), None)
        collector.record(self.conn, with_ct, datetime(2026, 11, 29, 10, 1), 60)
        collector.record(self.conn, with_ct, datetime(2026, 11, 29, 10, 7), 60)
        no_ct = collector.combine([device(solar=10, home=20)], None)
        collector.record(self.conn, no_ct, datetime(2026, 11, 30, 20, 0), None)
        collector.record(self.conn, no_ct, datetime(2026, 11, 30, 20, 1), 60)
        collector.record(self.conn, no_ct, datetime(2026, 12, 2, 8, 0), None)

        rows = collector.period_totals(self.conn, "2026-11-29", "2026-11-30")
        self.assertEqual([r["day"] for r in rows], ["2026-11-29", "2026-11-30"])
        first, second = rows
        self.assertEqual(set(first), {"day", *collector.TOTALS, "homeSlots", "gridSamples",
                                      "matchedHomeWh", "matchedGridWh", "matchedSlots"})
        self.assertAlmostEqual(first["solarWh"], 600 * 2 * 60 / 3600)
        self.assertAlmostEqual(first["chargedWh"], 100 * 2 * 60 / 3600)
        self.assertEqual(first["homeSlots"], 2)     # tranches 120 et 121
        self.assertEqual(first["gridSamples"], 3)
        self.assertEqual(second["gridSamples"], 0)  # pas de Smart CT : réseau inconnu
        self.assertEqual(second["homeSlots"], 1)
        self.assertEqual(first["matchedSlots"], 2)
        self.assertAlmostEqual(first["matchedHomeWh"], 350 * 2 * 5 / 60)
        self.assertAlmostEqual(first["matchedGridWh"], 50 * 2 * 5 / 60)
        self.assertEqual((second["matchedHomeWh"], second["matchedSlots"]), (0.0, 0))

    def test_slot_with_unstable_meter_is_not_matched(self):
        for second in range(0, 40, 2):
            ct = 300 if second % 4 == 0 else None
            collector.record(self.conn, collector.combine([device(home=100)], ct),
                             datetime(2026, 11, 29, 10, 0, second), None)
        row = collector.period_totals(self.conn, "2026-11-29", "2026-11-29")[0]
        self.assertEqual(row["homeSlots"], 1)
        self.assertEqual(row["matchedSlots"], 0)

    def test_slot_coverage_limit_is_ninety_percent(self):
        for day, answered in ((28, 18), (29, 17)):
            for second in range(20):
                collector.record(self.conn, collector.combine([device(home=100)], 300 if second < answered else None),
                                 datetime(2026, 11, day, 10, 0, second), None)
        rows = collector.period_totals(self.conn, "2026-11-28", "2026-11-29")
        self.assertEqual([r["matchedSlots"] for r in rows], [1, 0])

    def test_period_totals_empty_range(self):
        self.assertEqual(collector.period_totals(self.conn, "2025-01-01", "2025-01-31"), [])


if __name__ == "__main__":
    unittest.main()
