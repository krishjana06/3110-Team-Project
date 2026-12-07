# Authors and assistance

Project team: Krish Jana (kj364), Connor Mark (cgm223), Suchit Basineni
(ssb278), Sachin Chhaya (sc3482), Vikram Davey (vsd24).

## AI assistance — November 19, 2026

OpenAI Codex (GPT-6) helped draft the Ashcroft case storyline, suspect dialogue,
room objects, and evidence catalogue; implement the case loader, browser searches,
evidence collection, journal, clue-gated questions, and accusation flow; and
write automated case and HTTP playthrough checks and documentation.

The storyline was based on the team's supplied MS1 proposal and MS2 report.
Team review of these additions remains pending. This acknowledgement does not
claim that a teammate has reviewed or approved AI-assisted changes.

## Visual redesign — November 19, 2026

OpenAI Codex (GPT-6) helped implement a simple architectural floor plan,
suspect portraits, a charcoal UI with one copper accent, responsive layouts,
and a compact evidence notebook. The built-in OpenAI imagegen tool created
`web/assets/suspect-portraits.png`. Its full prompt and atlas mapping are recorded
in `web/assets/ARTWORK.md`. The SVG floor plan is authored as project-native code.

Codex also added an alternate local server port and fixed SIGPIPE handling so
an interrupted artwork download cannot terminate the game server.

## Investigation workspace — November 19, 2026

OpenAI Codex (GPT-6) helped rename the browser game to Haunted Murder and
restructure it around viewport-sized workspace tabs, a persistent suspect shelf,
a contextual room/interview inspector, status badges, and case-note styling.
It also helped write DOM integration checks for navigation, evidence retention,
interview progression, keyboard controls, and accusation inputs.

## Interfaces and automated tests — November 2026

Vikram Davey (vsd24) owns the interface and testing area. Claude (Opus 4.5)
helped draft `lib/case.mli`, the OCamldoc in `lib/dialogue.mli`, the OUnit2
suite in `test/case_suite.ml`, and the fixture cases in `test/fixtures/`.
Expected results were derived from `data/case.json` and the game's rules rather
than from program output, and the suite was confirmed to fail against
deliberately broken copies of the case data and of `Case.unlocked`.

## House exploration — November 22, 2026

Suchit Basineni (ssb278) owns house exploration; Sachin Chhaya (sc3482) is the
backup owner. Claude (Opus 5.5) helped write the exploration additions:
hallways, the ghost-walk passage, and haunted events in `data/case.json`; their
parsing and validation in `lib/case.ml`; the `House` module (`lib/house.mli`,
`lib/house.ml`); the `/api/move` route and location-checked searching in
`bin/main.ml`; the plan, exit list, and haunting display in `web/`; the OUnit
suite `test/house_suite.ml` and its fixtures; and updates to the HTTP and DOM
integration checks. Expected test results were derived by hand from
`test/fixtures/house.json` and the movement rules, not from program output, and
the suite was confirmed to fail against two deliberately broken copies of
`House`. Review by the backup owner is pending.

## Random starting room — December 4, 2026

Suchit Basineni (ssb278). Claude (Opus 5.5) helped add `House.start_at`,
`House.start_rooms`, and `House.random_start`; the random start, the
`START_ROOM` override, and the opening message and starting-room events in
`bin/main.ml` and `web/app.js`; the new checks in `test/house_suite.ml`; and
the pinned start in the HTTP and DOM integration checks. The new tests were
confirmed to fail against a deliberately broken `House.start_rooms`. Review by
the backup owner is pending.

## Game state and saving — December 6, 2026

Sachin Chhaya (sc3482) owns game state, saving, and the notebook; Vikram Davey
(vsd24) is the backup owner. Claude (Opus 5.5) helped write the `State` module
(`lib/state.mli`, `lib/state.ml`), which moves the clues, interviews, house,
journal, and ending out of `bin/main.ml` and adds saving and loading; the
`House.restore`, `Dialogue.asked`, and `Dialogue.resume` functions saving
needs; the autosave, resume, `/api/new-game` route, and New game button; and
the OUnit suite `test/state_suite.ml`. Expected test results were derived by
hand from `data/case.json` and a hand-written save file, not from program
output, and the suite was confirmed to fail against three deliberately broken
copies of `State`. Review by the backup owner is pending.

## Full playthrough tests — December 7, 2026

Vikram Davey (vsd24) owns the interface and testing area; Connor Mark (cgm223)
is the backup owner. Claude (Opus 5) helped write `test/playthrough_suite.ml`,
which solves a case from an empty notebook through to the accusation by driving
`State` the way the server does, together with the `test/dune` rules that run
it against each of the three authored cases, and the corresponding sections of
`test/README.md`. The suite is written against the case file rather than
against a particular story, so its expected answers come from the case data and
the game's rules rather than from program output. It was confirmed to fail
against deliberately broken copies of `State.inspect` and `State.accuse` and
against a case file carrying an unobtainable clue. Review by the backup owner
is pending.
