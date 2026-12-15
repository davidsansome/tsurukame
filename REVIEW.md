# Code review guidelines

Tsurukame is an iOS app (Swift, deployment target iOS 15) for WaniKani. Many
PRs come from outside contributors via forks. Reviews should be short and only
point out things worth the author's time to fix.

## What to comment on

Only comment when you can describe a concrete way the change hurts users or
the codebase:

- **Crashes and concurrency.** Force unwraps, out-of-range indexes,
  `attribute(at:)` or `substring` on possibly-empty strings, `as!` casts,
  data races on shared state, off-main UIKit or `@State` access, or heavy
  work (image/SVG decoding, database queries) done on the main thread or
  unconditionally when a feature is disabled. Remember that table items are
  often created with empty text.
- **Data loss or sync bugs.** Anything that could lose or corrupt the user's
  notes, synonyms, review progress or pending uploads in
  `LocalCachingClient`, or send wrong data to the WaniKani API.
- **Wrong behaviour users would notice.** For example a wrong answer being
  accepted, a review being marked incorrectly, UI state lost on cell reuse or
  scrolling, or hardcoded colours/backgrounds that break light or dark mode.
- **Security and privacy.** Leaking the user's API token or session cookie,
  logging personal data, or sending data to new third-party hosts.
- **Out-of-scope changes.** A visual or behavioural change that affects
  parts of the app beyond what the PR describes, such as editing shared
  colours in `Style.swift`. Mention it once, briefly, and ask whether it's
  intended.
- **Dead code and leftover clutter.** Functions, properties, parameters,
  branches or assets the PR adds or leaves unused, code the PR makes
  unreachable, redundant `#available(...)` checks at or below the project's
  deployment target, or verbose `NSLog`/`print` calls left on normal code
  paths. Ask for them to be removed rather than merged "for later". Group
  all dead code/clutter in a PR into one comment.
- **Duplication and leaky coupling.** Copy-pasted logic or UI that should be
  shared, or concrete coupling smells such as type-checking a specific
  delegate class (e.g. `delegate is LessonsViewController`) instead of adding
  a delegate method.

## What not to comment on

- Style, formatting, naming or comment wording. SwiftFormat handles style.
- Broad refactoring or "this belongs somewhere else" architecture ideas
  (beyond the concrete duplication or leaky coupling above).
- Edge cases that need unusual input users are unlikely to produce.
- Speculation. For crashes, concurrency, data-loss and behavioural bugs,
  if you can't name the concrete input, state or code path that triggers the
  problem, leave it out.
- Missing tests. The iOS code has few tests and contributors aren't expected
  to add them.

## Format

- Post at most 8 comments per PR (fewer on small PRs), most severe first.
  Posting nothing is fine if nothing qualifies.
- Do not repeat issues already raised in previous review comments on the PR
  unless a follow-up commit failed to fix them or introduced a new problem.
- Each comment says what goes wrong (and how to trigger it for bugs) in two
  or three sentences, with a suggested fix where it's obvious.
- Keep a neutral voice and stick to the problems found. Don't thank the
  author, praise the change, or write as if you were a maintainer.
