(** Full playthrough tests: a scripted solve of the shipped case from an empty
    notebook through to the accusation and the ending.

    The other suites check one module at a time against hand-written fixtures.
    This one drives {!State} exactly as the server does — inspecting, asking,
    moving, haunting — and asks whether the case the team actually ships can be
    played to its end.

    Nothing here is written against a particular story. The solver below works
    from the case file alone, so the same checks run against every authored
    case. That matters because the game picks one of those cases at random at
    startup: a story that cannot be finished would reach a player, not a
    failing test, unless something checks all of them. [test/dune] runs this
    suite once per case.

    The solver is deliberately more thorough than any human player: in each
    pass it fires every event due, inspects every object it can open, puts
    every open question to every suspect, and walks to every room it can reach,
    repeating until a whole pass turns up nothing new. A clue it never reaches
    is therefore a clue no player could reach, and a case it cannot finish is
    unfinishable rather than merely hard. *)

open OUnit2

let case = Case.data

let room_named id =
  match Case.find_room id with
  | Some room -> room
  | None -> assert_failure (Printf.sprintf "the case has no room %S" id)

(** Inspect every object the player can open in the room they are standing in.
    Locked objects are left alone; a later pass picks them up once their
    requirements are held. *)
let inspect_here state =
  let room = room_named (House.location (State.house state)) in
  List.fold_left
    (fun state (object_ : Case.object_) ->
      if Case.unlocked (State.clues state) object_ then
        let state, _ = State.inspect state room object_ in
        (* A new clue can be exactly what an event in this room was waiting
           for, so give the house a chance to answer it. *)
        let state, _, _ = State.haunt state in
        state
      else state)
    state room.Case.objects

(** Put every open question to every suspect, then go round again: an answer
    can unlock a further question of the same suspect. Stops when a round marks
    nothing new as asked, so a question that is offered but refused cannot spin
    this loop forever. *)
let interview_all state =
  List.fold_left
    (fun state (suspect : Dialogue.suspect) ->
      let rec drain state =
        let session = State.session state suspect in
        let before = List.length (Dialogue.asked session) in
        match Dialogue.available_topics session with
        | [] -> state
        | topics ->
            let state =
              List.fold_left
                (fun state (topic : Dialogue.topic) ->
                  let state, _ = State.ask state suspect topic.Dialogue.id in
                  let state, _, _ = State.haunt state in
                  state)
                state topics
            in
            let after =
              List.length (Dialogue.asked (State.session state suspect))
            in
            if after > before then drain state else state
      in
      drain state)
    state Dialogue.suspects

(** Everything the player can do without moving. *)
let act_here state =
  let state, _, _ = State.haunt state in
  let state = inspect_here state in
  let state = interview_all state in
  let state, _, _ = State.haunt state in
  state

(** A shortest walk from where the player stands to [target]: the rooms to step
    through, in order, or [None] if they cannot get there with the clues they
    hold. Breadth-first over {!House.routes}.

    The solver needs this because most rooms are not next door. Simply asking
    to move to each room in turn and ignoring the refusals leaves the player
    wherever the last accepted move happened to put them, so whether a room is
    entered at all depends on the order the case lists its rooms — and a clue
    sitting in a room the walk happens not to revisit looks unreachable when it
    is merely inconvenient. Walking deliberately removes that luck. *)
let path_to state target =
  let clues = State.clues state in
  let start = House.location (State.house state) in
  if start = target then Some []
  else
    let rec bfs seen = function
      | [] -> None
      | (room, path) :: rest ->
          if room = target then Some (List.rev path)
          else
            let next =
              House.routes case ~clues room
              |> List.filter_map (fun (route : House.route) ->
                     if List.mem route.House.room seen then None
                     else Some (route.House.room, route.House.room :: path))
            in
            let seen = List.rev_append (List.map fst next) seen in
            bfs seen (rest @ next)
    in
    bfs [ start ] [ (start, []) ]

(** Walk to [target] if there is a way, acting in every room along the way. *)
let visit state target =
  match path_to state target with
  | None -> state
  | Some path ->
      List.fold_left
        (fun state room ->
          let state, _, _ = State.move state room in
          act_here state)
        state path

(** One sweep of the house: act where we stand, then visit every room of the
    case in turn and act there too. *)
let sweep state =
  let state = act_here state in
  List.fold_left
    (fun state (room : Case.room) -> visit state room.Case.id)
    state case.Case.rooms

(** Sweep until a whole sweep turns up no new clue and no new room. Both counts
    only ever grow and are bounded by the case, so this terminates. *)
let solve_from house =
  let rec round state =
    let clues_before = List.length (State.clues state) in
    let rooms_before = List.length (House.visited (State.house state)) in
    let state = sweep state in
    let clues_after = List.length (State.clues state) in
    let rooms_after = List.length (House.visited (State.house state)) in
    if clues_after > clues_before || rooms_after > rooms_before then round state
    else state
  in
  round (State.start house)

let played = lazy (solve_from (House.start case))

let solution key = Case.string key case.Case.solution

(* ------------------------------------------------------------------ *)
(* The playthrough reaches the end of the story                        *)
(* ------------------------------------------------------------------ *)

let test_a_playthrough_finds_every_clue _ =
  let found = State.clues (Lazy.force played) in
  let missing =
    List.filter
      (fun (clue : Case.clue) -> not (List.mem clue.Case.id found))
      case.Case.clues
  in
  assert_equal ~printer:(String.concat ", ")
    ~msg:"clues no complete playthrough can reach" []
    (List.map (fun (c : Case.clue) -> c.Case.id) missing)

let test_a_playthrough_reaches_every_room _ =
  let visited = House.visited (State.house (Lazy.force played)) in
  let unreachable =
    List.filter
      (fun (room : Case.room) -> not (List.mem room.Case.id visited))
      case.Case.rooms
  in
  assert_equal ~printer:(String.concat ", ")
    ~msg:"rooms no complete playthrough can enter" []
    (List.map (fun (r : Case.room) -> r.Case.id) unreachable)

let test_a_playthrough_is_solvable_from_any_starting_room _ =
  let starts = House.start_rooms case in
  assert_bool "the case offers no starting room" (starts <> []);
  List.iter
    (fun start ->
      let state = solve_from (House.start_at case start) in
      let found = State.clues state in
      let missing =
        List.filter
          (fun (clue : Case.clue) -> not (List.mem clue.Case.id found))
          case.Case.clues
      in
      assert_equal
        ~printer:(String.concat ", ")
        ~msg:(Printf.sprintf "clues unreachable for a player starting in %s" start)
        [] (List.map (fun (c : Case.clue) -> c.Case.id) missing))
    starts

(* ------------------------------------------------------------------ *)
(* The accusation                                                      *)
(* ------------------------------------------------------------------ *)

let test_the_right_accusation_ends_the_game _ =
  let state = Lazy.force played in
  assert_equal ~printer:(fun o -> match o with None -> "none" | Some s -> s)
    ~msg:"the game ended before anyone was accused" None (State.ending state);
  let state, correct =
    State.accuse state ~suspect:(solution "suspect")
      ~weapon:(solution "weapon") ~room:(solution "room")
  in
  assert_bool "the case's own solution was refused" correct;
  match State.ending state with
  | None -> assert_failure "a correct accusation left the game without an ending"
  | Some ending ->
      assert_bool "the ending is empty" (String.trim ending <> "")

let test_a_wrong_accusation_changes_nothing _ =
  let state = Lazy.force played in
  let wrong_weapon =
    match
      List.find_opt
        (fun (w : Case.weapon) -> w.Case.id <> solution "weapon")
        case.Case.weapons
    with
    | Some w -> w.Case.id
    | None -> assert_failure "the case has only one weapon"
  in
  let after, correct =
    State.accuse state ~suspect:(solution "suspect") ~weapon:wrong_weapon
      ~room:(solution "room")
  in
  assert_bool "an accusation with the wrong weapon was accepted" (not correct);
  assert_equal ~msg:"a refused accusation ended the game" None
    (State.ending after);
  assert_equal ~printer:string_of_int
    ~msg:"a refused accusation changed the notebook"
    (List.length (State.clues state))
    (List.length (State.clues after));
  assert_equal ~printer:string_of_int
    ~msg:"a refused accusation wrote to the journal"
    (List.length (State.history state))
    (List.length (State.history after))

(* ------------------------------------------------------------------ *)
(* The journal                                                         *)
(* ------------------------------------------------------------------ *)

let test_the_journal_records_the_investigation _ =
  let history = State.history (Lazy.force played) in
  assert_bool "a whole playthrough wrote nothing to the journal" (history <> []);
  List.iteri
    (fun i (entry : State.entry) ->
      let blank what text =
        Printf.sprintf "journal entry %d has an empty %s" i what |> fun msg ->
        assert_bool msg (String.trim text <> "")
      in
      blank "speaker" entry.State.speaker;
      blank "prompt" entry.State.prompt;
      blank "text" entry.State.text)
    history

(* ------------------------------------------------------------------ *)
(* Saving a finished playthrough and loading it back                   *)
(* ------------------------------------------------------------------ *)

let test_a_finished_playthrough_survives_a_save_and_load _ =
  let state = Lazy.force played in
  match State.of_json (State.to_json state) with
  | Error message -> assert_failure ("a playthrough refused its own save: " ^ message)
  | Ok restored ->
      assert_equal ~printer:(String.concat ", ") ~msg:"clues changed over a save"
        (State.clues state) (State.clues restored);
      assert_equal ~printer:Fun.id ~msg:"the player moved over a save"
        (House.location (State.house state))
        (House.location (State.house restored));
      assert_equal ~printer:(String.concat ", ")
        ~msg:"visited rooms changed over a save"
        (House.visited (State.house state))
        (House.visited (State.house restored));
      assert_equal ~printer:(String.concat ", ")
        ~msg:"fired events changed over a save"
        (House.fired (State.house state))
        (House.fired (State.house restored));
      assert_equal ~printer:string_of_int ~msg:"the journal changed over a save"
        (List.length (State.history state))
        (List.length (State.history restored))

let test_a_saved_playthrough_can_still_be_finished _ =
  let state = Lazy.force played in
  match State.of_json (State.to_json state) with
  | Error message -> assert_failure ("a playthrough refused its own save: " ^ message)
  | Ok restored ->
      let _, correct =
        State.accuse restored ~suspect:(solution "suspect")
          ~weapon:(solution "weapon") ~room:(solution "room")
      in
      assert_bool "a resumed game refused the case's own solution" correct

(* ------------------------------------------------------------------ *)
(* Invalid input                                                       *)
(* ------------------------------------------------------------------ *)

(* The server turns whatever arrives over HTTP into these calls, so these are
   the identifiers a hand-written request can carry. None of them may lose the
   player's progress. *)

let unchanged ~msg before after =
  assert_equal ~printer:(String.concat ", ") ~msg:(msg ^ ": clues")
    (State.clues before) (State.clues after);
  assert_equal ~printer:Fun.id ~msg:(msg ^ ": location")
    (House.location (State.house before))
    (House.location (State.house after));
  assert_equal ~printer:string_of_int ~msg:(msg ^ ": journal")
    (List.length (State.history before))
    (List.length (State.history after))

let test_a_move_to_a_room_that_does_not_exist_is_refused _ =
  let state = Lazy.force played in
  let after, result, clues = State.move state "no_such_room" in
  assert_bool "a move to an unknown room was allowed"
    (match result with House.Unknown_room -> true | _ -> false);
  assert_equal ~printer:(String.concat ", ")
    ~msg:"a refused move handed out clues" [] clues;
  unchanged ~msg:"a move to an unknown room" state after

let test_a_question_that_does_not_exist_is_refused _ =
  let state = Lazy.force played in
  let suspect = List.hd Dialogue.suspects in
  let after, result = State.ask state suspect "no_such_topic" in
  assert_bool "an unknown question was answered"
    (match result with Dialogue.Unknown_topic -> true | _ -> false);
  unchanged ~msg:"an unknown question" state after

let test_a_question_already_answered_is_refused _ =
  let state = Lazy.force played in
  (* The playthrough asked everything it could, so any suspect with a question
     on record has one that must now be refused as already asked. *)
  let answered =
    List.filter_map
      (fun (suspect : Dialogue.suspect) ->
        match Dialogue.asked (State.session state suspect) with
        | [] -> None
        | topic :: _ -> Some (suspect, topic))
      Dialogue.suspects
  in
  match answered with
  | [] -> assert_failure "the playthrough answered no questions at all"
  | (suspect, topic) :: _ ->
      let after, result = State.ask state suspect topic in
      assert_bool "a question was answered twice"
        (match result with Dialogue.Already_asked _ -> true | _ -> false);
      unchanged ~msg:"a repeated question" state after

let test_an_object_stays_locked_until_its_clues_are_held _ =
  (* From an empty notebook, every object that requires anything must refuse. *)
  let state = State.start (House.start case) in
  let gated =
    List.concat_map
      (fun (room : Case.room) ->
        List.filter_map
          (fun (object_ : Case.object_) ->
            if object_.Case.requires = [] then None else Some (room, object_))
          room.Case.objects)
      case.Case.rooms
  in
  assert_bool "the case gates no object at all" (gated <> []);
  List.iter
    (fun ((room : Case.room), (object_ : Case.object_)) ->
      let after, result = State.inspect state room object_ in
      assert_bool
        (Printf.sprintf "%s in %s opened with an empty notebook" object_.Case.id
           room.Case.id)
        (match result with State.Locked -> true | _ -> false);
      unchanged
        ~msg:(Printf.sprintf "inspecting the locked %s" object_.Case.id)
        state after)
    gated

(* ------------------------------------------------------------------ *)

let suite =
  "playthrough"
  >::: [
         "a playthrough finds every clue in the case"
         >:: test_a_playthrough_finds_every_clue;
         "a playthrough reaches every room of the house"
         >:: test_a_playthrough_reaches_every_room;
         "the case can be solved from any starting room"
         >:: test_a_playthrough_is_solvable_from_any_starting_room;
         "the case's own solution is accepted and ends the game"
         >:: test_the_right_accusation_ends_the_game;
         "a wrong accusation loses no progress"
         >:: test_a_wrong_accusation_changes_nothing;
         "the journal records the investigation"
         >:: test_the_journal_records_the_investigation;
         "a finished playthrough survives a save and load"
         >:: test_a_finished_playthrough_survives_a_save_and_load;
         "a saved playthrough can still be finished"
         >:: test_a_saved_playthrough_can_still_be_finished;
         "a move to a room that does not exist is refused"
         >:: test_a_move_to_a_room_that_does_not_exist_is_refused;
         "a question that does not exist is refused"
         >:: test_a_question_that_does_not_exist_is_refused;
         "a question already answered is refused"
         >:: test_a_question_already_answered_is_refused;
         "an object stays locked until its clues are held"
         >:: test_an_object_stays_locked_until_its_clues_are_held;
       ]

let () = run_test_tt_main suite
