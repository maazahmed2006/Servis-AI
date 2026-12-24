"""POST /api/compare (services/compare.py): rules fallback, LLM validation, unavailable fields. No network."""

import json
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from fastapi.testclient import TestClient  # noqa: E402

import main  # noqa: E402
from fakes import TOKENS, FakeAuthClient, bearer, provider_ref  # noqa: E402
from schemas.customer_schemas import CompareRequest  # noqa: E402
from services import compare as cmp  # noqa: E402
from utils import auth  # noqa: E402


def prov(pid, name, **extra):
    p = provider_ref(pid, name)
    p.update(extra)
    return p


ALPHA = prov("p1", "Alpha Electric", rating=4.8, rating_count=300, distance_km=6.2, open_now=True,
             price_range="Rs 1,000-2,000", services=["Wiring", "UPS repair"],
             community_rating={"average": 4.5, "count": 3}, personal={"is_saved": True, "my_rating": None,
                                                                       "reasons": []})
BETA = prov("p2", "Beta Electric", rating=4.1, rating_count=6, distance_km=1.3, open_now=False,
            website=None, phone=None, phone_dial=None, community_rating={"average": None, "count": 0})


def request(*providers, query_text="electrician in F-8"):
    return CompareRequest(query_text=query_text, providers=list(providers))


def llm_reply(summary, p1, p2):
    return json.dumps({"summary": summary, "providers": [{"id": "c1", **p1}, {"id": "c2", **p2}]}), "test-model"


class RulesTests(unittest.TestCase):
    def test_rules_pros_cons(self):
        body = request(ALPHA, BETA)
        out = cmp.compare(body.providers, body.query_text, use_llm=False)
        self.assertEqual(out["generated_by"], "rules")
        a, b = out["providers"]
        self.assertEqual((a["place_id"], b["place_id"]), ("p1", "p2"))
        self.assertIn("Highest rating here (4.8 from 300 reviews)", a["pros"])
        self.assertIn("Farthest (6.2 km away)", a["cons"])
        self.assertIn("Closest (1.3 km away)", b["pros"])
        self.assertIn("Only 6 reviews", b["cons"])
        self.assertIn("Closed now", b["cons"])
        self.assertTrue(all(len(x["pros"]) <= 4 and len(x["cons"]) <= 4 for x in out["providers"]))
        self.assertIn("Alpha Electric has the highest rating", out["summary"])
        self.assertIn("Beta Electric is the closest", out["summary"])
        self.assertNotRegex(out["summary"].lower(), r"winner|best overall")

    def test_unavailable_lists_missing_values(self):
        body = request(ALPHA, BETA)
        a, b = cmp.compare(body.providers, None, use_llm=False)["providers"]
        self.assertEqual(a["unavailable"], ["website"])
        self.assertEqual(b["unavailable"], ["price_range", "services", "community_rating", "phone", "website"])

    def test_nothing_known(self):
        bare = [{"place_id": "x1", "name": "X"}, {"place_id": "x2", "name": "Y"}]
        out = cmp.compare(CompareRequest(providers=bare).providers, None, use_llm=False)
        self.assertEqual(out["providers"][0]["pros"], [])
        self.assertEqual(out["providers"][0]["unavailable"], list(cmp.FIELDS))
        self.assertTrue(out["summary"])


class LlmTests(unittest.TestCase):
    def run_llm(self, reply):
        body = request(ALPHA, BETA)
        with mock.patch.object(cmp.ra, "call_llm", return_value=reply) as call:
            out = cmp.compare(body.providers, body.query_text)
        return out, call

    def test_valid_llm_output(self):
        out, call = self.run_llm(llm_reply(
            "Alpha Electric is rated 4.8 but is 6.2 km away; Beta Electric is closer at 1.3 km with fewer reviews.",
            {"pros": ["Rated 4.8 from 300 reviews", "Open now"], "cons": ["6.2 km away"]},
            {"pros": ["Only 1.3 km away"], "cons": ["Only 6 reviews", "Closed now"]}))
        self.assertEqual(out["generated_by"], "llm")
        self.assertEqual(out["providers"][1]["cons"], ["Only 6 reviews", "Closed now"])
        self.assertEqual(out["providers"][1]["unavailable"][0], "price_range")  # still computed by code
        sent = json.loads(call.call_args[0][1])
        self.assertNotIn("place_id", sent["providers"][0])

    def test_invented_number_falls_back(self):
        out, _ = self.run_llm(llm_reply(
            "Both are good options with different strengths.",
            {"pros": ["Rated 4.9 by 500 people"], "cons": []}, {"pros": [], "cons": []}))
        self.assertEqual(out["generated_by"], "rules")

    def test_forced_winner_falls_back(self):
        out, _ = self.run_llm(llm_reply("Alpha Electric is the clear winner.",
                                        {"pros": [], "cons": []}, {"pros": [], "cons": []}))
        self.assertEqual(out["generated_by"], "rules")

    def test_unknown_or_missing_ids_fall_back(self):
        reply = json.dumps({"summary": "Trade-offs.", "providers": [{"id": "c9", "pros": [], "cons": []}]}), "m"
        self.assertEqual(self.run_llm(reply)[0]["generated_by"], "rules")
        reply = json.dumps({"summary": "Trade-offs.", "providers": [{"id": "c1", "pros": [], "cons": []}]}), "m"
        self.assertEqual(self.run_llm(reply)[0]["generated_by"], "rules")

    def test_llm_error_or_garbage_falls_back(self):
        body = request(ALPHA, BETA)
        with mock.patch.object(cmp.ra, "call_llm", side_effect=RuntimeError("no keys")):
            self.assertEqual(cmp.compare(body.providers, None)["generated_by"], "rules")
        self.assertEqual(self.run_llm(("not json", "m"))[0]["generated_by"], "rules")

    def test_numbers_from_another_provider_rejected(self):
        out, _ = self.run_llm(llm_reply("Trade-offs between the two.",
                                        {"pros": [], "cons": []}, {"pros": ["Rated 4.8 from 300 reviews"], "cons": []}))
        self.assertEqual(out["generated_by"], "rules")

    def test_source_names_rejected(self):
        out, _ = self.run_llm(llm_reply("Trade-offs between the two.",
                                        {"pros": ["Top rated on Google"], "cons": []}, {"pros": [], "cons": []}))
        self.assertEqual(out["generated_by"], "rules")


class CompareRouteTests(unittest.TestCase):
    def setUp(self):
        auth.clear_cache()
        p = mock.patch.object(auth, "_get_client", return_value=FakeAuthClient(TOKENS))
        p.start()
        self.addCleanup(p.stop)
        self.addCleanup(auth.clear_cache)
        self.client = TestClient(main.app)

    def post(self, body, headers=bearer("token-a")):
        with mock.patch.object(cmp.ra, "call_llm", side_effect=RuntimeError("offline")):
            return self.client.post("/api/compare", json=body, headers=headers)

    def test_ok(self):
        r = self.post({"query_text": "electrician", "providers": [ALPHA, BETA]})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(set(r.json()), {"summary", "providers", "generated_by"})
        self.assertEqual(set(r.json()["providers"][0]), {"place_id", "pros", "cons", "unavailable"})

    def test_auth_and_validation(self):
        self.assertEqual(self.post({"providers": [ALPHA, BETA]}, headers={}).status_code, 401)
        for providers in ([ALPHA], [ALPHA, BETA, prov("p3", "C"), prov("p4", "D"), prov("p5", "E")],
                          [ALPHA, ALPHA], [ALPHA, {"name": "no id"}]):
            r = self.post({"providers": providers})
            self.assertEqual((r.status_code, r.json()), (422, {"detail": "invalid_input"}))


if __name__ == "__main__":
    unittest.main()
