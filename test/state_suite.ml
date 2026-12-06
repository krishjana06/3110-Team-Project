(** Automated checks for the game state and for saving and loading it.

    How these tests were designed. As in the other suites, expected answers
    come from the case file and the rules, worked out by hand, never from
    recording program output. {!State} follows the shipped case (the suspects
    are built from it), so these tests use [data/case.json]. The facts they
    rely on, all read straight off that file:

    - The study holds the desk (yields [cufflink]), the letter
      ([blackmail_letter]), and the panel ([passage_tracks], needs
      [passage_latch]). The hall's portrait yields [passage_latch].
    - Colonel Mustard's [whereabouts] yields [mustard_account]; [cufflink]
      needs [cufflink]; [fund] needs [blackmail_letter] and [ledger].
    - The study and hall share the north corridor; the conservatory is only on
      the south corridor, so from the study it is reached by the ghost walk,
      which needs [passage_latch].
    - Events: [hall_knocking] in the hall needs and gives nothing;
      [library_scrape] in the library gives [wall_scrape];
      [conservatory_draft] gives [cold_draft].
    - The solution is Mustard, the candlestick, the study.

    Saved games are checked by taking one hand-written valid save and changing
    exactly one thing, then asserting the full refusal message, so each test
    shows that the loader caught that fault and not some other one. *)

open OUnit2

let strings items = "[" ^ String.concat "; " items ^ "]"
let suspect id = List.find (fun (s : Dialogue.suspect) -> s.id = id) Dialogue.suspects
let mustard = suspect "mustard"
let room id = Option.get (Case.find_room id)
let object_in room_id object_id = Option.get (Case.find_object (room room_id) object_id)
let fresh () = State.start (House.start_at Case.data "study")
let location state = House.location (State.house state)

let inspect state room_id object_id =
  fst (State.inspect state (room room_id) (object_in room_id object_id))

let ask state suspect_id topic = fst (State.ask state (suspect suspect_id) topic)
let move state destination = let s, _, _ = State.move state destination in s

let is_replied = function Dialogue.Replied _ -> true | _ -> false

(* Starting out. *)

let test_a_new_game_is_empty _ =
  let state = fresh () in
  assert_equal ~printer:strings [] (State.clues state);
  assert_equal 0 (List.length (State.history state));
  assert_equal None (State.ending state);
  assert_equal ~printer:Fun.id "study" (location state)

(* Clues are shared by the whole investigation. *)

let test_a_clue_is_added_once _ =
  let state, fresh_clue = State.add_clue (fresh ()) "cufflink" in
  assert_bool "the first time, the clue is new" fresh_clue;
  let again, fresh_again = State.add_clue state "cufflink" in
  assert_bool "the second time, it is not" (not fresh_again);
  assert_bool "and the state is returned untouched" (again == state);
  assert_equal ~printer:strings [ "cufflink" ] (State.clues again)

let test_clues_are_kept_in_the_order_found _ =
  let state = inspect (fresh ()) "study" "letter" in
  let state = inspect state "study" "desk" in
  assert_equal ~printer:strings [ "blackmail_letter"; "cufflink" ] (State.clues state)

(* The point of a shared notebook: Mustard is questioned first, then the desk is
   searched, and the cufflink question opens in the interview already under way. *)
let test_a_search_opens_a_question_in_an_interview_already_begun _ =
  let state = ask (fresh ()) "mustard" "whereabouts" in
  let _, before = State.ask state mustard "cufflink" in
  assert_bool "the cufflink question is locked before the search" (not (is_replied before));
  let state = inspect state "study" "desk" in
  let _, after = State.ask state mustard "cufflink" in
  assert_bool "and open after it" (is_replied after)

(* Searching. *)

let test_a_new_find_is_journaled_under_the_room _ =
  let desk = object_in "study" "desk" in
  let state, result = State.inspect (fresh ()) (room "study") desk in
  assert_equal State.Found result;
  assert_equal ~printer:strings [ "cufflink" ] (State.clues state);
  assert_equal [ { State.speaker = "Study"; prompt = desk.name; text = desk.description } ]
    (State.history state)

let test_searching_again_changes_nothing _ =
  let state = inspect (fresh ()) "study" "desk" in
  let again, result = State.inspect state (room "study") (object_in "study" "desk") in
  assert_equal State.Seen_before result;
  assert_bool "the state is returned untouched" (again == state)

let test_a_locked_object_changes_nothing _ =
  let state = fresh () in
  let after, result = State.inspect state (room "study") (object_in "study" "panel") in
  assert_equal State.Locked result;
  assert_bool "the state is returned untouched" (after == state)

(* Interviews. *)

let test_an_answer_is_journaled_and_gives_its_clue _ =
  let state, result = State.ask (fresh ()) mustard "whereabouts" in
  assert_bool "the question is answered" (is_replied result);
  assert_equal ~printer:strings [ "mustard_account" ] (State.clues state);
  match State.history state with
  | [ entry ] -> assert_equal ~printer:Fun.id "Colonel Mustard" entry.speaker
  | entries -> assert_failure (Printf.sprintf "expected one journal entry, got %d" (List.length entries))

let test_a_refused_question_changes_nothing _ =
  let state = fresh () in
  List.iter
    (fun topic ->
      let after, result = State.ask state mustard topic in
      assert_bool ("refused: " ^ topic) (not (is_replied result));
      assert_bool ("untouched: " ^ topic) (after == state))
    [ "fund"; "no_such_question" ];
  let asked = ask state "mustard" "whereabouts" in
  let again, result = State.ask asked mustard "whereabouts" in
  assert_bool "a repeated question is refused" (not (is_replied result));
  assert_bool "and changes nothing" (again == asked)

(* Moving and haunting. *)

let test_arriving_journals_the_event_that_fires _ =
  let state, _, found = State.move (fresh ()) "hall" in
  assert_equal ~printer:Fun.id "hall" (location state);
  assert_equal ~printer:strings [] found;
  assert_equal ~printer:strings [ "The house" ]
    (List.map (fun (e : State.entry) -> e.speaker) (State.history state))

let test_an_event_clue_goes_into_the_notebook _ =
  let _, _, found = State.move (fresh ()) "library" in
  assert_equal ~printer:strings [ "wall_scrape" ] found

let test_a_refused_move_changes_nothing _ =
  let state = fresh () in
  let after, result, _ = State.move state "study" in
  assert_equal House.Already_here result;
  assert_bool "untouched" (after == state)

(* The ghost walk: first find the latch, then go back to the study and walk
   through. The passage is journaled before the draft that greets the player. *)
let test_the_first_trip_through_a_passage_is_journaled_first _ =
  let state = inspect (move (fresh ()) "hall") "hall" "portrait" in
  let state = move state "study" in
  let before = List.length (State.history state) in
  let state, result, found = State.move state "conservatory" in
  (match result with
  | House.Moved { passage = Some p; first_time_through = true; _ } ->
      assert_equal ~printer:Fun.id "ghost_walk" p.id
  | _ -> assert_failure "expected a first trip through the ghost walk");
  assert_equal ~printer:strings [ "cold_draft" ] found;
  let added = List.filteri (fun i _ -> i >= before) (State.history state) in
  let ghost_walk = List.find (fun (p : Case.passage) -> p.id = "ghost_walk") Case.data.passages in
  assert_equal ~printer:strings [ ghost_walk.name; "The house" ]
    (List.map (fun (e : State.entry) -> e.speaker) added)

(* Accusing. *)

let test_a_wrong_accusation_changes_nothing _ =
  let state = fresh () in
  let after, correct = State.accuse state ~suspect:"mustard" ~weapon:"rope" ~room:"study" in
  assert_bool "wrong" (not correct);
  assert_bool "untouched" (after == state)

let test_the_right_accusation_ends_the_game _ =
  let state, correct =
    State.accuse (fresh ()) ~suspect:"mustard" ~weapon:"candlestick" ~room:"study"
  in
  assert_bool "right" correct;
  assert_equal (Some (Case.string "explanation" Case.data.solution)) (State.ending state)

(* Saving and loading. *)

(** [played ()] is a game with something in every part of the save: clues
    from searching, interviews, and an event; two suspects questioned; a
    passage walked; and a journal. *)
let played () =
  let state = inspect (fresh ()) "study" "desk" in
  let state = ask state "mustard" "whereabouts" in
  let state = ask state "mustard" "cufflink" in
  let state = ask state "scarlet" "whereabouts" in
  let state = move state "hall" in
  let state = inspect state "hall" "portrait" in
  let state = move state "study" in
  move state "conservatory"

let reload state =
  match State.of_json (State.to_json state) with
  | Ok s -> s
  | Error message -> assert_failure ("a fresh save was refused: " ^ message)

let test_a_save_reads_back_the_same _ =
  let state = played () in
  let back = reload state in
  assert_equal ~printer:Yojson.Basic.pretty_to_string (State.to_json state) (State.to_json back);
  assert_equal ~printer:strings (State.clues state) (State.clues back);
  assert_equal (State.history state) (State.history back);
  assert_equal ~printer:Fun.id "conservatory" (location back);
  assert_equal ~printer:strings [ "ghost_walk" ] (House.passages_used (State.house back))

(* Reading back the same JSON is not enough; the resumed game has to play the
   same. A question asked before the save stays asked, and one that was open
   stays open. *)
let test_a_resumed_game_plays_on_where_it_stopped _ =
  let back = reload (played ()) in
  let _, again = State.ask back mustard "whereabouts" in
  assert_bool "an answered question is still answered" (not (is_replied again));
  let topics state =
    List.map (fun (t : Dialogue.topic) -> t.id) (Dialogue.available_topics (State.session state mustard))
  in
  assert_equal ~printer:strings (topics (played ())) (topics back);
  let _, result, _ = State.move back "conservatory" in
  assert_equal House.Already_here result

let test_a_save_file_round_trips _ =
  let path = Filename.temp_file "haunted_murder" ".json" in
  let state = played () in
  State.save path state;
  assert_bool "no temporary file is left behind" (not (Sys.file_exists (path ^ ".tmp")));
  (match State.load path with
  | Ok back ->
      assert_equal ~printer:Yojson.Basic.pretty_to_string (State.to_json state) (State.to_json back)
  | Error message -> assert_failure message);
  Sys.remove path

let starts_with prefix s = String.length s >= String.length prefix && String.sub s 0 (String.length prefix) = prefix

let test_a_missing_file_is_refused _ =
  match State.load "no_such_save.json" with
  | Error message -> assert_bool message (starts_with "Save file could not be read" message)
  | Ok _ -> assert_failure "a missing file loaded"

let test_a_truncated_file_is_refused _ =
  let path = Filename.temp_file "haunted_murder" ".json" in
  let channel = open_out path in
  output_string channel "{\"version\": 1, \"case\": ";
  close_out channel;
  (match State.load path with
  | Error message -> assert_bool message (starts_with "Save file is not valid JSON" message)
  | Ok _ -> assert_failure "a truncated file loaded");
  Sys.remove path

(** [valid] is a hand-written save that loads: the player has searched the
    desk, asked Mustard where he was, and walked to the hall, where the
    knocking fired. *)
let valid () : Yojson.Basic.t =
  `Assoc
    [
      ("version", `Int 1);
      ("case", `String Case.data.title);
      ("clues", `List [ `String "cufflink"; `String "mustard_account" ]);
      ( "house",
        `Assoc
          [
            ("location", `String "hall");
            ("visited", `List [ `String "study"; `String "hall" ]);
            ("fired", `List [ `String "hall_knocking" ]);
            ("passages_used", `List []);
          ] );
      ("asked", `Assoc [ ("mustard", `List [ `String "whereabouts" ]) ]);
      ("history", `List []);
      ("ending", `Null);
    ]

(** [change path value json] is [json] with the field at [path] set to
    [value], or removed if [value] is [None]. *)
let rec change path value (json : Yojson.Basic.t) : Yojson.Basic.t =
  match (path, json) with
  | [ key ], `Assoc fields -> (
      let rest = List.remove_assoc key fields in
      match value with None -> `Assoc rest | Some v -> `Assoc (rest @ [ (key, v) ]))
  | key :: deeper, `Assoc fields ->
      `Assoc (List.map (fun (k, v) -> if k = key then (k, change deeper value v) else (k, v)) fields)
  | _ -> json

let list items = `List (List.map (fun s -> `String s) items)

let test_the_valid_save_loads _ =
  match State.of_json (valid ()) with
  | Ok state ->
      assert_equal ~printer:Fun.id "hall" (location state);
      assert_equal ~printer:strings [ "cufflink"; "mustard_account" ] (State.clues state)
  | Error message -> assert_failure message

let refused =
  [
    ("a different version", [ "version" ], Some (`Int 2),
     "Save file is version 2, but this game reads version 1");
    ("a version that is not a number", [ "version" ], Some (`String "1"),
     "Save file has a field version that is not a number");
    ("another case", [ "case" ], Some (`String "Another evening"),
     "Save file is for a different case (Another evening)");
    ("a missing field", [ "clues" ], None, "Save file is missing the field clues");
    ("a field of the wrong type", [ "clues" ], Some (`String "cufflink"),
     "Save file has a field clues that is not a list");
    ("an unknown clue", [ "clues" ], Some (list [ "cufflink"; "mustard_account"; "ghost_note" ]),
     "Save file names unknown clue ghost_note");
    ("a repeated clue", [ "clues" ], Some (list [ "cufflink"; "mustard_account"; "cufflink" ]),
     "Save file repeats clue cufflink");
    ("an unknown room", [ "house"; "visited" ], Some (list [ "study"; "hall"; "attic" ]),
     "Save file has an impossible house (House.restore: unknown room attic)");
    ("a location never visited", [ "house"; "visited" ], Some (list [ "study" ]),
     "Save file has an impossible house (House.restore: location hall was never visited)");
    ("an unknown event", [ "house"; "fired" ], Some (list [ "hall_knocking"; "banshee" ]),
     "Save file has an impossible house (House.restore: unknown event banshee)");
    ("an unknown suspect", [ "asked"; "butler" ], Some (list [ "whereabouts" ]),
     "Save file names unknown suspect butler");
    ("an unknown question", [ "asked"; "mustard" ], Some (list [ "whereabouts"; "gossip" ]),
     "Save file has impossible questions (Dialogue.resume: mustard has no question gossip)");
    ("a question asked twice", [ "asked"; "mustard" ], Some (list [ "whereabouts"; "whereabouts" ]),
     "Save file has impossible questions (Dialogue.resume: question whereabouts repeated for mustard)");
    ("a question asked without the clues it needs", [ "asked"; "mustard" ],
     Some (list [ "whereabouts"; "fund" ]),
     "Save file does not match the case: question mustard.fund needs clue blackmail_letter");
    ("a question asked without the clue it gives", [ "asked"; "scarlet" ], Some (list [ "whereabouts" ]),
     "Save file does not match the case: question scarlet.whereabouts gives clue scarlet_account");
    ("an event fired without the clue it gives", [ "house"; "fired" ],
     Some (list [ "hall_knocking"; "library_scrape" ]),
     "Save file does not match the case: event library_scrape gives clue wall_scrape");
    ("a passage used without its clue", [ "house"; "passages_used" ], Some (list [ "ghost_walk" ]),
     "Save file does not match the case: passage ghost_walk needs clue passage_latch");
    ("a journal entry missing its text", [ "history" ],
     Some (`List [ `Assoc [ ("speaker", `String "Study"); ("prompt", `String "Desk") ] ]),
     "Save file is missing the field text");
    ("an ending that is not text", [ "ending" ], Some (`Bool true),
     "Save file has a field ending that is not text");
  ]

let assert_refused (path, value, expected) _ =
  match State.of_json (change path value (valid ())) with
  | Error message -> assert_equal ~printer:Fun.id expected message
  | Ok _ -> assert_failure ("loaded a save that should be refused: " ^ expected)

(* The pieces saving relies on in the other modules. *)

let test_dialogue_reports_questions_in_the_order_asked _ =
  let session = Dialogue.start ~clues:[ "cufflink" ] mustard in
  let session, _ = Dialogue.ask session "whereabouts" in
  let session, _ = Dialogue.ask session "cufflink" in
  let session, _ = Dialogue.ask session "fund" in
  assert_equal ~printer:strings [ "whereabouts"; "cufflink" ] (Dialogue.asked session)

let test_a_resumed_interview_grants_nothing_again _ =
  let session = Dialogue.resume mustard ~asked:[ "whereabouts" ] ~clues:[] in
  assert_equal ~printer:strings [] (Dialogue.clues session);
  let _, result = Dialogue.ask session "whereabouts" in
  assert_bool "already asked" (not (is_replied result))

let test_a_restored_house_keeps_its_order _ =
  let house =
    House.restore Case.data ~location:"study" ~visited:[ "hall"; "study" ] ~fired:[ "hall_knocking" ]
      ~passages_used:[]
  in
  assert_equal ~printer:strings [ "hall"; "study" ] (House.visited house);
  assert_equal ~printer:strings [ "hall_knocking" ] (House.fired house);
  assert_equal ~printer:Fun.id "study" (House.location house)

let tests =
  "game state"
  >::: [
         "a new game is empty" >:: test_a_new_game_is_empty;
         "a clue is added once" >:: test_a_clue_is_added_once;
         "clues are kept in the order found" >:: test_clues_are_kept_in_the_order_found;
         "a search opens a question in an interview already begun"
         >:: test_a_search_opens_a_question_in_an_interview_already_begun;
         "a new find is journaled under the room" >:: test_a_new_find_is_journaled_under_the_room;
         "searching again changes nothing" >:: test_searching_again_changes_nothing;
         "a locked object changes nothing" >:: test_a_locked_object_changes_nothing;
         "an answer is journaled and gives its clue" >:: test_an_answer_is_journaled_and_gives_its_clue;
         "a refused question changes nothing" >:: test_a_refused_question_changes_nothing;
         "arriving journals the event that fires" >:: test_arriving_journals_the_event_that_fires;
         "an event clue goes into the notebook" >:: test_an_event_clue_goes_into_the_notebook;
         "a refused move changes nothing" >:: test_a_refused_move_changes_nothing;
         "the first trip through a passage is journaled first"
         >:: test_the_first_trip_through_a_passage_is_journaled_first;
         "a wrong accusation changes nothing" >:: test_a_wrong_accusation_changes_nothing;
         "the right accusation ends the game" >:: test_the_right_accusation_ends_the_game;
         "a save reads back the same" >:: test_a_save_reads_back_the_same;
         "a resumed game plays on where it stopped" >:: test_a_resumed_game_plays_on_where_it_stopped;
         "a save file round trips" >:: test_a_save_file_round_trips;
         "a missing file is refused" >:: test_a_missing_file_is_refused;
         "a truncated file is refused" >:: test_a_truncated_file_is_refused;
         "the hand-written valid save loads" >:: test_the_valid_save_loads;
         "dialogue reports questions in the order asked"
         >:: test_dialogue_reports_questions_in_the_order_asked;
         "a resumed interview grants nothing again" >:: test_a_resumed_interview_grants_nothing_again;
         "a restored house keeps its order" >:: test_a_restored_house_keeps_its_order;
       ]
       @ List.map
           (fun (description, path, value, expected) ->
             "a save is refused for " ^ description >:: assert_refused (path, value, expected))
           refused

let () = run_test_tt_main tests
