type entry = { speaker : string; prompt : string; text : string }

type t = {
  clues : string list;
  sessions : (string * Dialogue.session) list;
  house : House.t;
  history : entry list;
  ending : string option;
}

type inspection = Found | Seen_before | Locked

let start house = { clues = []; sessions = []; house; history = []; ending = None }
let clues state = state.clues
let house state = state.house
let history state = state.history
let ending state = state.ending

let session state (suspect : Dialogue.suspect) =
  match List.assoc_opt suspect.id state.sessions with
  | Some session -> session
  | None -> Dialogue.start ~clues:state.clues suspect

let add_clue state clue =
  if List.mem clue state.clues then (state, false)
  else
    let clues = state.clues @ [ clue ] in
    let sessions =
      List.map (fun (id, session) -> (id, Dialogue.add_clues session [ clue ])) state.sessions
    in
    ({ state with clues; sessions }, true)

(** [add_clues state clues] adds each of [clues] in order and is the new state
    with the clues that were new. *)
let add_clues state clues =
  List.fold_left
    (fun (state, found) clue ->
      let state, fresh = add_clue state clue in
      (state, if fresh then found @ [ clue ] else found))
    (state, []) clues

let record state ~speaker ~prompt ~text =
  { state with history = state.history @ [ { speaker; prompt; text } ] }

let room_name id = match Case.find_room id with Some room -> room.name | None -> id

let ask state (suspect : Dialogue.suspect) topic_id =
  let next, result = Dialogue.ask (session state suspect) topic_id in
  match result with
  | Dialogue.Replied { text; _ } ->
      let sessions = (suspect.id, next) :: List.remove_assoc suspect.id state.sessions in
      let state, _ = add_clues { state with sessions } (Dialogue.clues next) in
      let topic = List.find (fun (t : Dialogue.topic) -> t.id = topic_id) suspect.topics in
      (record state ~speaker:suspect.name ~prompt:topic.prompt ~text, result)
  | Dialogue.Locked _ | Dialogue.Already_asked _ | Dialogue.Unknown_topic -> (state, result)

let inspect state (room : Case.room) (object_ : Case.object_) =
  if not (Case.unlocked state.clues object_) then (state, Locked)
  else
    match add_clue state object_.clue with
    | _, false -> (state, Seen_before)
    | state, true ->
        (record state ~speaker:room.name ~prompt:object_.name ~text:object_.description, Found)

(** [arrive_events state events] journals each event and adds its clue. *)
let arrive_events state events =
  List.fold_left
    (fun (state, found) (event : Case.event) ->
      let state = record state ~speaker:"The house" ~prompt:event.name ~text:event.text in
      match event.clue with
      | None -> (state, found)
      | Some clue ->
          let state, fresh = add_clue state clue in
          (state, if fresh then found @ [ clue ] else found))
    (state, []) events

let haunt state =
  let house, events = House.haunt Case.data ~clues:state.clues state.house in
  let state, found = arrive_events { state with house } events in
  (state, events, found)

let move state destination =
  let house, result = House.move Case.data ~clues:state.clues state.house destination in
  match result with
  | House.Moved { passage; first_time_through; events } ->
      let state = { state with house } in
      let state =
        match passage with
        | Some p when first_time_through ->
            record state ~speaker:p.name ~prompt:("To the " ^ room_name destination)
              ~text:p.description
        | _ -> state
      in
      let state, found = arrive_events state events in
      (state, result, found)
  | House.Already_here | House.Not_connected | House.Passage_locked _ | House.Unknown_room ->
      (state, result, [])

let accuse state ~suspect ~weapon ~room =
  if Case.correct_accusation ~suspect ~weapon ~room then
    ({ state with ending = Some (Case.string "explanation" Case.data.solution) }, true)
  else (state, false)

(* Saving. *)

let save_version = 1
let strings items = `List (List.map (fun s -> `String s) items)

let to_json state =
  let asked =
    Dialogue.suspects
    |> List.filter_map (fun (s : Dialogue.suspect) ->
           match List.assoc_opt s.id state.sessions with
           | Some session when Dialogue.asked session <> [] ->
               Some (s.id, strings (Dialogue.asked session))
           | _ -> None)
  in
  `Assoc
    [
      ("version", `Int save_version);
      ("case", `String Case.data.title);
      ("clues", strings state.clues);
      ( "house",
        `Assoc
          [
            ("location", `String (House.location state.house));
            ("visited", strings (House.visited state.house));
            ("fired", strings (House.fired state.house));
            ("passages_used", strings (House.passages_used state.house));
          ] );
      ("asked", `Assoc asked);
      ( "history",
        `List
          (List.map
             (fun e ->
               `Assoc
                 [ ("speaker", `String e.speaker); ("prompt", `String e.prompt); ("text", `String e.text) ])
             state.history) );
      ("ending", match state.ending with None -> `Null | Some text -> `String text);
    ]

exception Bad_save of string

let refuse fmt = Printf.ksprintf (fun message -> raise (Bad_save ("Save file " ^ message))) fmt

(** [field key json] is [json]'s [key], refusing the save if it is absent. *)
let field key json =
  match json with
  | `Assoc fields -> (
      match List.assoc_opt key fields with
      | Some value -> value
      | None -> refuse "is missing the field %s" key)
  | _ -> refuse "has something other than an object where %s belongs" key

let as_string key = function `String s -> s | _ -> refuse "has a field %s that is not text" key
let as_strings key = function
  | `List items -> List.map (as_string key) items
  | _ -> refuse "has a field %s that is not a list" key

let no_repeats label ids =
  List.iteri
    (fun i id -> if List.mem id (List.filteri (fun j _ -> j < i) ids) then refuse "repeats %s %s" label id)
    ids

(** [needs label id clues ~requires ~yields] refuses the save unless every clue
    in [requires], and [yields] if any, is in [clues]. *)
let needs label id clues ~requires ~yields =
  List.iter
    (fun c -> if not (List.mem c clues) then refuse "does not match the case: %s %s needs clue %s" label id c)
    requires;
  Option.iter
    (fun c -> if not (List.mem c clues) then refuse "does not match the case: %s %s gives clue %s" label id c)
    yields

let read_house clues json =
  let house = field "house" json in
  let location = as_string "location" (field "location" house) in
  let visited = as_strings "visited" (field "visited" house) in
  let fired = as_strings "fired" (field "fired" house) in
  let passages_used = as_strings "passages_used" (field "passages_used" house) in
  let restored =
    try House.restore Case.data ~location ~visited ~fired ~passages_used
    with Invalid_argument message -> refuse "has an impossible house (%s)" message
  in
  List.iter
    (fun id ->
      let e = List.find (fun (e : Case.event) -> e.id = id) Case.data.events in
      needs "event" id clues ~requires:e.requires ~yields:e.clue)
    fired;
  List.iter
    (fun id ->
      let p = List.find (fun (p : Case.passage) -> p.id = id) Case.data.passages in
      needs "passage" id clues ~requires:p.requires ~yields:None)
    passages_used;
  restored

let read_sessions clues json =
  match field "asked" json with
  | `Assoc by_suspect ->
      no_repeats "suspect" (List.map fst by_suspect);
      List.map
        (fun (id, asked) ->
          let suspect =
            match List.find_opt (fun (s : Dialogue.suspect) -> s.id = id) Dialogue.suspects with
            | Some s -> s
            | None -> refuse "names unknown suspect %s" id
          in
          let asked = as_strings "asked" asked in
          let session =
            try Dialogue.resume suspect ~asked ~clues
            with Invalid_argument message -> refuse "has impossible questions (%s)" message
          in
          List.iter
            (fun topic_id ->
              let t = List.find (fun (t : Dialogue.topic) -> t.id = topic_id) suspect.topics in
              needs "question" (id ^ "." ^ topic_id) clues ~requires:t.requires ~yields:t.clue)
            asked;
          (id, session))
        by_suspect
  | _ -> refuse "has a field asked that is not an object"

let read_history json =
  match field "history" json with
  | `List entries ->
      List.map
        (fun e ->
          {
            speaker = as_string "speaker" (field "speaker" e);
            prompt = as_string "prompt" (field "prompt" e);
            text = as_string "text" (field "text" e);
          })
        entries
  | _ -> refuse "has a field history that is not a list"

let of_json json =
  try
    (match field "version" json with
    | `Int v when v = save_version -> ()
    | `Int v -> refuse "is version %d, but this game reads version %d" v save_version
    | _ -> refuse "has a field version that is not a number");
    let title = as_string "case" (field "case" json) in
    if title <> Case.data.title then refuse "is for a different case (%s)" title;
    let clues = as_strings "clues" (field "clues" json) in
    no_repeats "clue" clues;
    List.iter (fun c -> if Case.find_clue c = None then refuse "names unknown clue %s" c) clues;
    let house = read_house clues json in
    let sessions = read_sessions clues json in
    let history = read_history json in
    let ending =
      match field "ending" json with
      | `Null -> None
      | `String text -> Some text
      | _ -> refuse "has a field ending that is not text"
    in
    Ok { clues; sessions; house; history; ending }
  with Bad_save message -> Error message

let save path state =
  let temp = path ^ ".tmp" in
  Yojson.Basic.to_file temp (to_json state);
  Sys.rename temp path

let load path =
  match Yojson.Basic.from_file path with
  | json -> of_json json
  | exception Sys_error message -> Error ("Save file could not be read: " ^ message)
  | exception Yojson.Json_error message -> Error ("Save file is not valid JSON: " ^ message)
