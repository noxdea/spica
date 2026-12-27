# Changelog

## 0.2.2 — 2026-12-28

- Add `terms: true` to match the words of a query separately and in any order, so `user model` finds `app/models/user.rb`.
- Accept options in `Spica::ZaniahMatcher.new`.

## 0.2.1 — 2026-12-24

- Filter large indexes faster: each keystroke resumes the previous matches where
  they ended, and only candidates that can reach the requested limit are scored.
- Score ambiguous alignments faster by skipping positions that cannot complete
  the query.
- Add `Spica::ZaniahMatcher#refine` for incremental queries in Zaniah palettes.

## 0.2.0 — 2026-09-24

- Add an optional Zaniah matcher adapter with stable duplicate indices and UTF-8 highlight ranges.

## 0.1.1 — 2026-09-21

- Add a deterministic fuzzy-matching demo image and regeneration task.

## 0.1.0 — 2026-09-11

- Initial release.
