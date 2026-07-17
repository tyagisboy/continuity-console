# Retrieval Scoring (MVP)

## Formula

For each candidate `c`:

`score(c) = 0.35*semantic(c) + 0.25*lexical(c) + 0.20*graph(c) + 0.10*recency(c) + 0.10*decisionBoost(c) - penalties(c)`

## Features

- `semantic(c)`
  - Cosine similarity between prompt embedding and candidate embedding.
  - Local model first, optional API fallback, guaranteed hash fallback.

- `lexical(c)`
  - FTS5/BM25 score normalized to 0..1.
  - Lower BM25 rank is better; transformed using `1 / (1 + rank)`.

- `graph(c)`
  - Normalized sum of incoming edge weights for candidate node.
  - Captures structural significance from decision/entity/file links.

- `recency(c)`
  - Exponential decay by age.
  - Half-life defaults to 7 days.

- `decisionBoost(c)`
  - `+1.0` when candidate is linked to a locked decision source event.

## Penalties

- `superseded` penalty
  - Applied when candidate is associated with superseded decision state.
  - Config default: `0.20`.

- `stale` penalty
  - Begins after configurable stale threshold (default 14 days).
  - Grows gradually and is capped.
  - Config default weight: `0.10`.

## Tunable Weights

Configured in `.agent-continuity/config.json`:

- `w_semantic`
- `w_lexical`
- `w_graph`
- `w_recency`
- `w_decision_boost`
- `penalty_superseded`
- `penalty_stale_days`
- `penalty_stale_weight`

## Selection Policy

1. Compute scores for candidate pool.
2. Sort descending by score.
3. Enforce diversity across:
   - `decision`
   - `constraint`
   - `task`
   - `file`
   - `recent_turn`
4. Pack into context under hard token budget (default `900`).

