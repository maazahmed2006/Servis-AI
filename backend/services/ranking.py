"""
Balanced ranking score for relevant places (Google Places path).

Relevance is a hard gate applied before this score (type safety net, evidence
filter, LLM relevance filter), and places are then grouped by relevance_tier()
(type is the item > compatible type with the item in the name > other kept places);
the score below orders places within a tier. Among relevant places:

    score = w_rating    * rating_score       (Bayesian-adjusted rating, 0..1)
          + w_proximity * proximity_score    (smooth decay on road distance, 0..1)
          + w_relevance * relevance_score    (Google type / name / description evidence, 0..1)
          + w_open      * open_score         (open now 1, closed 0, unknown 0.5)
          - poor_rating_penalty              (only when the adjusted rating is clearly poor)

rating_score:   adjusted = (prior * prior_weight + rating * reviews) / (prior_weight + reviews),
                mapped linearly from [floor, ceiling] to [0, 1]. Review credibility is
                handled only here (few reviews -> pulled toward the prior), so review
                count is not counted a second time.
                Missing rating -> missing_rating_score (below the prior's value).
proximity:      1 / (1 + (km / distance_ref_km) ** distance_exponent);
                missing distance -> missing_distance_score (never treated as 0 km).
poor penalty:   poor_rating_penalty * min(1, (poor_threshold - adjusted) / poor_span)
                when adjusted < poor_threshold.

All constants are in RankingConfig; each can be overridden with the environment
variable named in ENV_NAMES. No secrets are involved.
"""

import logging
import math
import os
from dataclasses import dataclass, fields, replace

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class RankingConfig:
    weight_rating: float = 0.55
    weight_proximity: float = 0.35
    weight_relevance: float = 0.05
    weight_open_now: float = 0.05
    distance_ref_km: float = 4.0
    distance_exponent: float = 2.0
    missing_distance_score: float = 0.25
    rating_prior: float = 4.0
    rating_prior_weight: float = 20.0
    rating_floor: float = 3.0
    rating_ceiling: float = 5.0
    missing_rating_score: float = 0.35
    poor_rating_threshold: float = 3.5
    poor_rating_penalty: float = 0.25
    poor_rating_span: float = 1.0


ENV_NAMES = {
    "weight_rating": "RANK_WEIGHT_RATING",
    "weight_proximity": "RANK_WEIGHT_PROXIMITY",
    "weight_relevance": "RANK_WEIGHT_RELEVANCE",
    "weight_open_now": "RANK_WEIGHT_OPEN_NOW",
    "distance_ref_km": "RANK_DISTANCE_REF_KM",
    "distance_exponent": "RANK_DISTANCE_EXPONENT",
    "missing_distance_score": "RANK_MISSING_DISTANCE_SCORE",
    "rating_prior": "RANK_RATING_PRIOR",
    "rating_prior_weight": "RANK_RATING_PRIOR_WEIGHT",
    "rating_floor": "RANK_RATING_FLOOR",
    "rating_ceiling": "RANK_RATING_CEILING",
    "missing_rating_score": "RANK_MISSING_RATING_SCORE",
    "poor_rating_threshold": "RANK_POOR_RATING_THRESHOLD",
    "poor_rating_penalty": "RANK_POOR_RATING_PENALTY",
    "poor_rating_span": "RANK_POOR_RATING_SPAN",
}


def load_config(environ=None) -> RankingConfig:
    """Defaults, overridden by valid RANK_* environment values (invalid ones are ignored)."""
    environ = os.environ if environ is None else environ
    overrides = {}
    for f in fields(RankingConfig):
        raw = environ.get(ENV_NAMES[f.name])
        if raw is None or not str(raw).strip():
            continue
        try:
            value = float(raw)
        except ValueError:
            logger.warning("Ignoring %s: not a number.", ENV_NAMES[f.name])
            continue
        if not math.isfinite(value) or value < 0:
            logger.warning("Ignoring %s: must be a finite number >= 0.", ENV_NAMES[f.name])
            continue
        overrides[f.name] = value
    cfg = replace(RankingConfig(), **overrides)
    d = RankingConfig()
    if cfg.distance_ref_km <= 0:
        logger.warning("Ignoring RANK_DISTANCE_REF_KM: must be > 0.")
        cfg = replace(cfg, distance_ref_km=d.distance_ref_km)
    if cfg.rating_ceiling <= cfg.rating_floor:
        logger.warning("Ignoring RANK_RATING_FLOOR/RANK_RATING_CEILING: ceiling must be above floor.")
        cfg = replace(cfg, rating_floor=d.rating_floor, rating_ceiling=d.rating_ceiling)
    if cfg.poor_rating_span <= 0:
        logger.warning("Ignoring RANK_POOR_RATING_SPAN: must be > 0.")
        cfg = replace(cfg, poor_rating_span=d.poor_rating_span)
    return cfg


CONFIG = load_config()


def _clamp(x: float) -> float:
    return min(1.0, max(0.0, x))


def _number(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        return None
    return float(value)


def bayesian_rating(p: dict, cfg: RankingConfig | None = None):
    """Rating pulled toward the prior when there are few reviews; None without a rating."""
    cfg = cfg or CONFIG
    r = _number(p.get("rating"))
    if r is None:
        return None
    n = _number(p.get("rating_count"))
    n = max(0.0, n) if n is not None else 0.0
    return (cfg.rating_prior * cfg.rating_prior_weight + r * n) / (cfg.rating_prior_weight + n)


def proximity_score(km, cfg: RankingConfig | None = None) -> float:
    cfg = cfg or CONFIG
    km = _number(km)
    if km is None or km < 0:
        return cfg.missing_distance_score
    return 1.0 / (1.0 + (km / cfg.distance_ref_km) ** cfg.distance_exponent)


def relevance_score(p: dict, ev: dict | None) -> float:
    """Deterministic evidence strength (same levels as before): type is the item > name/description > LLM only."""
    ev = ev or {}
    if ev.get("strong"):
        st = ev.get("strong_type")
        return 1.0 if (not st or st == p.get("primary_type")) else 0.9
    return 0.85 if (ev.get("name") or ev.get("summary")) else 0.7


def relevance_tier(ev: dict | None) -> int:
    """
    Relevance gate applied before the balanced score (lower is better):
    0 the place's Google type is the requested item itself,
    1 a compatible type and the item in its name or description,
    2 any other kept place (name only, or kept only by the relevance check).
    The balanced score orders places within a tier only, so a better-rated or nearer
    place never outranks a clearly more relevant one. No evidence given -> tier 0
    (all places are treated alike).
    """
    if not ev:
        return 0
    if ev.get("strong"):
        return 0
    if ev.get("compatible") and (ev.get("name") or ev.get("summary")):
        return 1
    return 2


def score_provider(p: dict, ev: dict | None = None, cfg: RankingConfig | None = None) -> dict:
    """One balanced score (0..1) plus its parts. Uses only facts already on the provider."""
    cfg = cfg or CONFIG
    adjusted = bayesian_rating(p, cfg)
    if adjusted is None:
        rating_c = cfg.missing_rating_score
        penalty = 0.0
    else:
        rating_c = _clamp((adjusted - cfg.rating_floor) / (cfg.rating_ceiling - cfg.rating_floor))
        penalty = 0.0
        if adjusted < cfg.poor_rating_threshold:
            penalty = cfg.poor_rating_penalty * min(1.0, (cfg.poor_rating_threshold - adjusted) / cfg.poor_rating_span)
    distance_c = proximity_score(p.get("distance_km"), cfg)
    open_c = {True: 1.0, False: 0.0}.get(p.get("open_now"), 0.5)
    relevance_c = relevance_score(p, ev)

    total_w = cfg.weight_rating + cfg.weight_proximity + cfg.weight_relevance + cfg.weight_open_now
    total_w = total_w if total_w > 0 else 1.0
    raw = (cfg.weight_rating * rating_c + cfg.weight_proximity * distance_c
           + cfg.weight_relevance * relevance_c + cfg.weight_open_now * open_c) / total_w
    score = max(0.0, raw - penalty)
    return {
        "score": round(score, 4),
        "rating_score": round(rating_c, 3),
        "distance_score": round(distance_c, 3),
        "relevance_score": round(relevance_c, 2),
        "relevance_tier": relevance_tier(ev),
        "open_score": round(open_c, 2),
        "adjusted_rating": round(adjusted, 2) if adjusted is not None else None,
        "poor_rating_penalty": round(penalty, 3),
    }


def sort_key(p: dict, scores: dict, cfg: RankingConfig | None = None):
    """Relevance tier first, then highest score; ties: nearer, then better adjusted rating, then name, then id."""
    entry = scores.get(p.get("place_id")) or {}
    tier = entry.get("relevance_tier") or 0
    s = entry.get("score") or 0.0
    km = _number(p.get("distance_km"))
    adjusted = bayesian_rating(p, cfg)
    return (tier, -s, km is None, km if km is not None else 0.0, -(adjusted or 0.0),
            str(p.get("name") or ""), str(p.get("place_id") or ""))
