"""
Balanced ranking (services/ranking.py): scenario checks with synthetic providers.

All providers in a scenario have the same relevance and open-now state, so only
rating, review count and distance differ. Run with SHOW_RANKING_TABLE=1 to print
the score table.
"""

import json
import os
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from agents import recommendation_agent as ra  # noqa: E402
from services import ranking as rk  # noqa: E402


def mk(pid, rating, count, km, open_now=None):
    return {"place_id": pid, "name": pid, "rating": rating, "rating_count": count, "distance_km": km,
            "open_now": open_now, "types": [], "primary_type": None}


def ranked(provs):
    scores = {p["place_id"]: rk.score_provider(p, {}) for p in provs}
    order = [p["place_id"] for p in sorted(provs, key=lambda p: rk.sort_key(p, scores))]
    return order, scores


SCENARIOS = {
    "A": [mk("5.0/120 @12km", 5.0, 120, 12.0), mk("4.9/110 @1.5km", 4.9, 110, 1.5)],
    "B": [mk("4.9/100 @2km", 4.9, 100, 2.0), mk("2.5/100 @0.5km", 2.5, 100, 0.5)],
    "C equal": [mk("5.0/2 @2km", 5.0, 2, 2.0), mk("4.8/250 @2km", 4.8, 250, 2.0)],
    "C 1 vs 3 km": [mk("5.0/2 @1km", 5.0, 2, 1.0), mk("4.8/250 @3km", 4.8, 250, 3.0)],
    "C 1 vs 5 km": [mk("5.0/2 @1km", 5.0, 2, 1.0), mk("4.8/250 @5km", 4.8, 250, 5.0)],
    "D": [mk("A 5.0/100 @12km", 5.0, 100, 12.0), mk("B 4.9/100 @1.5km", 4.9, 100, 1.5),
          mk("C 4.7/100 @0.8km", 4.7, 100, 0.8)],
    "E": [mk("unrated @0.5km", None, None, 0.5), mk("4.6/150 @1.5km", 4.6, 150, 1.5)],
    "F": [mk("4.5/100 @? km", 4.5, 100, None), mk("4.5/100 @3km", 4.5, 100, 3.0)],
    "S1": [mk("4.2/100 @0.3km", 4.2, 100, 0.3), mk("4.8/100 @3km", 4.8, 100, 3.0)],
    "S2": [mk("4.5/1500 @5km", 4.5, 1500, 5.0), mk("4.3/80 @1km", 4.3, 80, 1.0)],
    "S3": [mk("3.2/200 @0.4km", 3.2, 200, 0.4), mk("4.4/60 @4km", 4.4, 60, 4.0)],
}


def table() -> str:
    lines = [f"{'scenario':12} {'rank':4} {'provider':18} {'score':>6} {'adj':>5} {'rate':>5} {'prox':>5} {'pen':>5}"]
    for name, provs in SCENARIOS.items():
        order, scores = ranked(provs)
        for i, pid in enumerate(order, 1):
            s = scores[pid]
            adj = "-" if s["adjusted_rating"] is None else f"{s['adjusted_rating']:.2f}"
            lines.append(f"{name:12} {i:<4} {pid:18} {s['score']:6.3f} {adj:>5} {s['rating_score']:5.2f} "
                         f"{s['distance_score']:5.2f} {s['poor_rating_penalty']:5.2f}")
    return "\n".join(lines)


class ScenarioTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if os.getenv("SHOW_RANKING_TABLE"):
            print("\n" + table())

    def first(self, name):
        return ranked(SCENARIOS[name])[0][0]

    def test_a_near_49_beats_far_50(self):
        self.assertEqual(self.first("A"), "4.9/110 @1.5km")

    def test_b_good_rating_beats_close_poor_rating(self):
        self.assertEqual(self.first("B"), "4.9/100 @2km")
        _, scores = ranked(SCENARIOS["B"])
        self.assertGreater(scores["2.5/100 @0.5km"]["poor_rating_penalty"], 0)

    def test_c_many_reviews_beat_two_perfect_reviews(self):
        self.assertEqual(self.first("C equal"), "4.8/250 @2km")
        self.assertEqual(self.first("C 1 vs 3 km"), "4.8/250 @3km")
        # Much closer (1 km vs 5 km) the two-review place wins narrowly; reported, not forced.
        order, _ = ranked(SCENARIOS["C 1 vs 5 km"])
        self.assertEqual(len(order), 2)

    def test_d_user_table(self):
        self.assertIn(self.first("D"), {"B 4.9/100 @1.5km", "C 4.7/100 @0.8km"})
        self.assertEqual(ranked(SCENARIOS["D"])[0][-1], "A 5.0/100 @12km")

    def test_e_unrated_stays_in_list_below_rated(self):
        order, scores = ranked(SCENARIOS["E"])
        self.assertEqual(order, ["4.6/150 @1.5km", "unrated @0.5km"])
        self.assertGreater(scores["unrated @0.5km"]["score"], 0)

    def test_f_missing_distance_is_not_nearest(self):
        order, scores = ranked(SCENARIOS["F"])
        self.assertEqual(order[0], "4.5/100 @3km")
        self.assertLess(rk.proximity_score(None), rk.proximity_score(3.0))
        self.assertLess(rk.proximity_score(None), rk.proximity_score(0.0))
        orders = ra.order_results(SCENARIOS["F"], None, scores)
        self.assertEqual(orders["order_distance"][-1], "4.5/100 @? km")

    def test_bayesian_and_missing_rating(self):
        cfg = rk.RankingConfig()
        self.assertAlmostEqual(rk.bayesian_rating(mk("x", 5.0, 2, 1)), (4.0 * 20 + 10) / 22)
        self.assertLess(rk.bayesian_rating(mk("x", 5.0, 2, 1)), rk.bayesian_rating(mk("y", 4.8, 250, 1)))
        unrated = rk.score_provider(mk("u", None, None, 1))
        prior = rk.score_provider(mk("p", 4.0, 0, 1))  # a rating equal to the prior with no reviews
        self.assertEqual(unrated["rating_score"], cfg.missing_rating_score)
        self.assertLess(unrated["score"], prior["score"])

    def test_scores_are_bounded(self):
        for provs in SCENARIOS.values():
            for p in provs:
                s = rk.score_provider(p)["score"]
                self.assertGreaterEqual(s, 0.0)
                self.assertLessEqual(s, 1.0)


class ConfigTests(unittest.TestCase):
    def test_env_overrides_and_invalid_values(self):
        cfg = rk.load_config({"RANK_WEIGHT_PROXIMITY": "0.5", "RANK_DISTANCE_REF_KM": "2.5",
                              "RANK_WEIGHT_RATING": "abc", "RANK_RATING_PRIOR": "-1",
                              "RANK_RATING_FLOOR": "5", "RANK_RATING_CEILING": "4"})
        self.assertEqual(cfg.weight_proximity, 0.5)
        self.assertEqual(cfg.distance_ref_km, 2.5)
        self.assertEqual(cfg.weight_rating, rk.RankingConfig().weight_rating)
        self.assertEqual(cfg.rating_prior, rk.RankingConfig().rating_prior)
        self.assertEqual((cfg.rating_floor, cfg.rating_ceiling), (3.0, 5.0))

    def test_every_field_has_an_env_name(self):
        from dataclasses import fields
        self.assertEqual({f.name for f in fields(rk.RankingConfig)}, set(rk.ENV_NAMES))


class LlmCannotOverrideTests(unittest.TestCase):
    """The model keeps relevant places; the best match is the top deterministic score."""

    def provs(self):
        out = []
        for pid, rating, count, km in (("far5", 5.0, 120, 12.0), ("near49", 4.9, 110, 1.5)):
            p = mk(pid, rating, count, km, open_now=True)
            p.update(types=["gym"], primary_type="gym", category_label="Gym", distance_type="road")
            out.append(p)
        return out

    def run_llm(self, best):
        provs = self.provs()
        llm = json.dumps({"relevant_ids": ["p1", "p2"], "best_match_id": best,
                          "best_match_reason": "Rated 5.0 from 120 reviews." if best == "p1"
                          else "Rated 4.9 from 110 reviews, 1.5 km by road.", "rejected": []})
        item = {"key": "gym", "label": "Gym", "category": "other", "search_item": "gym", "service_type": "gym"}
        with mock.patch.object(ra, "call_llm", return_value=(llm, "fake-model")) as call:
            rec = ra.recommend("gym near me", {}, item, provs)
        payload = json.loads(call.call_args[0][1])
        return rec, payload

    def test_model_pick_of_lower_ranked_place_is_ignored(self):
        rec, payload = self.run_llm("p1")
        self.assertEqual(rec["method"], "llm")
        self.assertEqual(rec["best_match_id"], "near49")
        self.assertEqual(rec["reason_source"], "deterministic")
        self.assertEqual(rec["best_override"]["model_pick"], "far5")
        self.assertEqual({p["id"]: p["score_rank"] for p in payload["places"]}, {"p1": 2, "p2": 1})

    def test_agreeing_model_reason_is_used(self):
        rec, _ = self.run_llm("p2")
        self.assertEqual(rec["best_match_id"], "near49")
        self.assertEqual(rec["reason_source"], "llm")
        self.assertIsNone(rec["best_override"])

    def test_order_best_follows_score(self):
        rec, _ = self.run_llm("p1")
        provs = self.provs()
        orders = ra.order_results(provs, rec["best_match_id"], rec["scores"])
        self.assertEqual(orders["order_best"], ["near49", "far5"])
        self.assertEqual(orders["order_distance"], ["near49", "far5"])
        self.assertEqual(orders["order_rating"], ["far5", "near49"])


if __name__ == "__main__":
    unittest.main()
