# Tests

## Automated suite

```sh
dune test
```

This runs everything below. No network, no server, and no packages outside the
OPAM switch are needed.

### `test/case_suite.ml` — OUnit2, 35 checks

The main suite. It covers four areas:

**Loading and validating a case file.** A correct hand-written case loads with
the expected contents and preserves the order of its rooms. Ten further checks
each load a case file carrying exactly one planted fault — a repeated clue id,
an object yielding a clue that does not exist, a solution naming a weapon that
is not in the case, and so on — and assert the full text of the error. Checking
the whole message is what establishes that validation found *that* fault rather
than objecting to something else. A truncated file, a file missing a whole
field, and a file that is not there are each refused as well.

The fixtures are in `test/fixtures/`. `minimal.json` is a correct two-room
case small enough to reason about completely; every other fixture is that same
case with one change.

**Clue gating.** An object that requires nothing is open to a player holding
nothing; an object that requires a clue stays shut until the player holds it;
and the check is insensitive to the order and repetition of the player's
clues. Also pinned: the hidden passage in the study stays shut until the
portrait in the hall has been examined, which is the hinge of the mystery.

**Interviews.** A question opens only when every clue it requires is held; a
locked, repeated, or unknown question leaves the session untouched and grants
nothing; answering records both the question and the clue it yields; and clues
are stored once each in the order they were found. The deepest chain in the
case is traced in full: confronting Mustard about the passage needs the tracks
behind the portrait, the boots from the conservatory, *and* his own earlier
account, so no amount of searching alone will open it.

**Properties of the shipped case.** These hold for any case the game ships, so
they do not break when the story is rewritten. Every catalogued clue is yielded
by some object or question; every clue used as a requirement can actually be
obtained; and — the stronger version — a player starting with an empty notebook
can reach every clue in some order, which rules out a clue reachable only
through itself. Validation checks that referenced clues *exist*; it does not
check that they can be *found*, so these are genuinely separate.

All three shipped case variants must also load successfully and give every
searchable object a visible action and a discovery description.

Expected answers were derived from the case file and the rules by hand, not
taken from program output.

### `test/house_suite.ml`: OUnit2, 32 checks

Exploring the house. `fixtures/house.json` is a correct four-room house drawn so
each rule shows up in exactly one place (see the comment at the top of the
suite): two hallways sharing the parlour, an attic reachable only by a
key-locked ladder, a key-locked dumbwaiter, an always-open service door
duplicating a hallway, and four events, one of which needs another's clue.

**Starting out.** `House.start` puts the player in the first room and
`House.start_at` in a chosen one; neither fires events, and an unknown room is
refused. A random start only picks rooms on a hallway (`House.start_rooms`), so
the attic, which is reachable only by the locked ladder, is never one. With a
seeded generator, 200 draws land in the foyer, parlour, and cellar and nowhere
else, and the same seed gives the same starts. A case with no hallways may
start anywhere.

**Movement.** Hallways join every room on them; passages open only with
their clues and work both ways; a room joined by both a hallway and a passage
is reported as a hallway walk; and every refused move (already here, unknown
room, not connected, passage locked) returns the house unchanged.

**Haunted events.** Events fire on arrival, in file order, and an event's clue
counts immediately, so a chained event fires on the same visit. An event fires
once, waits in its room until its clue is held, and never fires in another
room. A passage is reported as new only the first time through.

**Validation.** Ten fixtures, each `house.json` with one fault: repeated
hallway, passage, or event ids; a hallway, passage, or event naming an absent
room; a passage or event naming an unknown clue; a passage with three ends. As
in the case suite, the full error text is checked.

**The shipped house.** All nine rooms are start rooms, and every room is
reachable from every one of them by hallways alone (the passage is a shortcut, not the only way to the conservatory), the
ghost walk opens with the portrait latch, and every event is in a reachable
room.

### `test/state_suite.ml`: OUnit2, 43 checks

The game state and saving. `State` follows the shipped case, so these use
`data/case.json`; the facts they rely on are listed at the top of the suite.

**Actions.** A new game is empty. A clue is added once and kept in the order
found, and a clue found by searching opens a follow-up question in an
interview that had already begun. A new find is journaled under its room;
searching again, a locked object, a refused question, a refused move, and a
wrong accusation each return the state untouched. An answer is journaled and
gives its clue, an event's clue goes into the notebook, the first trip through
the ghost walk is journaled before the draft that greets the player, and the
right accusation sets the ending.

**Saving and loading.** A played game (searches, two suspects questioned, an
event, the ghost walk) is saved and read back to the same JSON, and the
resumed game plays on where it stopped: answered questions stay answered and
open ones stay open. A save written to disk loads back and leaves no temporary
file. A missing file and a truncated file are refused.

**Bad saves.** One hand-written valid save, changed in exactly one place per
check, with the full refusal message asserted. Corrupted: a missing field, a
field of the wrong type, a repeated clue, a question asked twice, a journal
entry missing its text, an ending that is not text. Out of date with the case:
another version or another case, an unknown clue, room, event, suspect, or
question, a location never visited, a question asked without the clues it
needs or without the clue it gives, an event fired without its clue, and the
ghost walk used without the latch.

### `test/playthrough_suite.ml`: OUnit2, 12 checks, run once per case

Full playthroughs. The suites above check one module at a time against
hand-written fixtures; this one drives `State` exactly as the server does —
inspecting, asking, moving, haunting — and asks whether the case the team
actually ships can be played to its end.

Nothing in it is written against a particular story. The solver works from the
case file alone, so `test/dune` runs the same twelve checks three times, once
for each authored case. That matters because the game picks one of those cases
at random at startup: a story that could not be finished would reach a player
rather than a failing test unless all three are played.

The solver is deliberately more thorough than any player. In each pass it
fires every event due, inspects every object it can open, puts every open
question to every suspect, and walks — breadth-first, not at random — to every
room it can reach, repeating until a whole pass turns up nothing new. A clue it
never reaches is therefore a clue *no* player can reach, and a case it cannot
finish is unfinishable rather than merely hard.

**Reaching the end.** A complete playthrough finds every clue in the case and
enters every room of the house. The same holds starting from each of
`House.start_rooms`, which is what the game draws from, so no unlucky opening
room can strand a player.

**The accusation.** The case's own solution is accepted and sets an ending; an
accusation with the wrong weapon is refused and leaves the notebook, the
journal, and the ending untouched.

**The journal.** A whole playthrough writes to it, and no entry has an empty
speaker, prompt, or text.

**Saving a finished game.** A completed playthrough is written to JSON and read
back with its clues, location, visited rooms, fired events, and journal intact,
and the resumed game still accepts the solution.

**Invalid input.** The server turns whatever arrives over HTTP into these same
calls, so these are the identifiers a hand-written request can carry: an
unknown room, an unknown question, a question already answered, and every gated
object inspected with an empty notebook. Each is refused, and each leaves the
clues, the location, and the journal exactly as they were.

### `test/case_test.ml`

An earlier, narrower set of checks over the written case, kept because it
pins story-specific behavior the property tests deliberately avoid.

## Checking that the tests can fail

A suite that passes against broken code is worth nothing, so both kinds of
check were confirmed against deliberately broken copies of the project:

| Mutation | Result |
| --- | --- |
| Added a clue to `data/case.json` that nothing yields | `every clue in the case can be found` and `the case can be solved starting from nothing` both failed; the other 32 passed |
| `House.haunt` no longer checks whether an event already fired | `an event fires only once`, `an event waits for its clue`, and `starting-room events wait for haunt` failed; the other 24 house checks passed |
| `House.passage_open` returns `true` always | `hallways join their rooms`, `a hallway is preferred to a passage`, `refused moves change nothing`, and `the ghost walk opens with the portrait latch` failed; the other 23 passed |
| Changed `Case.unlocked` to return `true` always | `an object stays locked until every requirement is held` and `the hidden passage stays shut until the portrait is examined` both failed; the other 32 passed |
| `House.start_rooms` returns every room, ignoring hallways | `start rooms are on a hallway` and `a random start draws every start room` failed; the other 30 house checks passed |
| `State.add_clue` no longer passes the clue on to interviews | `a search opens a question in an interview already begun` failed; the other 42 state checks passed |
| `State.of_json` skips the checks that a save matches the case | the four refusals for questions, events, and passages without their clues failed; the other 39 passed |
| `State.move` no longer journals the first trip through a passage | `the first trip through a passage is journaled first` failed; the other 42 passed |
| `State.inspect` stops checking an object's requirements | `an object stays locked until its clues are held` failed in all three playthroughs; the other 11 checks passed in each |
| `State.accuse` accepts every accusation | `a wrong accusation loses no progress` failed in all three playthroughs; the other 11 checks passed in each |
| Added a clue to `data/case.json` that nothing yields | in the Mustard playthrough `a playthrough finds every clue in the case` and `the case can be solved from any starting room` failed, and the two matching checks in the case suite failed; the White and Plum playthroughs, the house suite, and the state suite all passed |

In every case exactly the tests that should have failed did, and nothing else
did.

Note that `dune test` caches results, so a mutation may appear to change
nothing. Use `dune test --force`.

## Manual and non-OCaml checks

These are **not** part of `dune test`. They need a running server and, for the
DOM checks, Node and a package installed outside the repository.

Start a server first:

```sh
SAVE_FILE= CASE_VARIANT=mustard START_ROOM=study PORT=8082 NO_BROWSER=1 \
  dune exec bin/main.exe
```

Both checks use the Mustard case and follow a fixed route from the study, so
pin the case with `CASE_VARIANT=mustard` and the start room with
`START_ROOM=study`; without them the game picks both at random. Both also need
a fresh game, so `SAVE_FILE=` (empty) turns saving off; otherwise the server
would resume whatever `save.json` holds.

Then, in another shell:

```sh
GAME_TEST_URL=http://127.0.0.1:8082 python3 test/playthrough.py
```

An HTTP playthrough: movement, refused walks and route hints, the ghost walk
opening and being walked both ways, each haunted event firing once, all 38
evidence entries, all six weapons, locked and
repeated actions, dialogue unlocks, journal entries, the ending, and the SVG
and PNG asset routes. It consumes the running game's state, so restart the
server before playing or before running the DOM checks.

```sh
npm install --prefix /tmp/haunted-murder-ui-check --no-audit --no-fund \
  --ignore-scripts --package-lock=false jsdom
NODE_PATH=/tmp/haunted-murder-ui-check/node_modules \
  GAME_TEST_URL=http://127.0.0.1:8082 node test/workspace_test.cjs
```

Browser application checks against a fresh server: workspace and inspector
tabs, keyboard navigation, suspect badges, clue-gated questions, evidence and
journal retention, filters, and accusation inputs. Accusation checks cover the
live theory summary, incomplete choices, failed requests and retries, pending
submission controls, returning to the house, and the solved state. jsdom is a development
convenience only; the game itself needs no npm packages.

Neither of these verifies visual layout or focus behavior in a real browser.
Those still need a person to look.
