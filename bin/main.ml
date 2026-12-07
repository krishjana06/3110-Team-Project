open Lwt.Infix

(** [initial_house ()] is where a new game begins: the room named by the
    [START_ROOM] environment variable when it is set, so that tests and
    demonstrations can pin it, and otherwise a room drawn at random from
    {!House.start_rooms}. *)
let initial_house () =
  match Sys.getenv_opt "START_ROOM" with
  | Some room when room <> "" -> (
      try House.start_at Case.data room
      with Invalid_argument _ -> failwith ("START_ROOM names no room of the case: " ^ room))
  | _ -> House.random_start ~rng:(Random.State.make_self_init ()) Case.data


let hex_value = function
  | '0' .. '9' as c -> Char.code c - Char.code '0'
  | 'a' .. 'f' as c -> Char.code c - Char.code 'a' + 10
  | 'A' .. 'F' as c -> Char.code c - Char.code 'A' + 10
  | _ -> 0

let url_decode value =
  let buffer = Buffer.create (String.length value) in
  let rec loop i =
    if i < String.length value then
      match value.[i] with
      | '+' -> Buffer.add_char buffer ' '; loop (i + 1)
      | '%' when i + 2 < String.length value ->
          let c = (hex_value value.[i + 1] * 16) + hex_value value.[i + 2] in
          Buffer.add_char buffer (Char.chr c);
          loop (i + 3)
      | c -> Buffer.add_char buffer c; loop (i + 1)
  in
  loop 0;
  Buffer.contents buffer

let query_params target =
  match String.split_on_char '?' target with
  | _ :: query :: _ ->
      String.split_on_char '&' query
      |> List.filter_map (fun pair ->
             match String.split_on_char '=' pair with
             | key :: value :: _ -> Some (url_decode key, url_decode value)
             | _ -> None)
  | _ -> []

let param name params = List.assoc_opt name params

let rooms = Case.data.rooms
let find_room = Case.find_room
let find_character id = List.find_opt (fun character -> character.Dialogue.id = id) Dialogue.suspects

let json_string value = `String value
let json_int value = `Int value
let json_assoc fields = `Assoc fields

let room_name id = match Case.find_room id with Some room -> room.name | None -> id

(** [hallway_between a b] is the name of a hallway joining rooms [a] and [b]. *)
let hallway_between a b =
  List.find_map
    (fun (h : Case.hallway) ->
      if List.mem a h.rooms && List.mem b h.rooms then Some h.name else None)
    Case.data.hallways


let read_file path =
  let channel = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let rec find_project_root directory =
  if Sys.file_exists (Filename.concat directory "web/index.html") then directory
  else
    let parent = Filename.dirname directory in
    if parent = directory then failwith "Cannot find web/index.html from the current directory"
    else find_project_root parent

let project_root = find_project_root (Sys.getcwd ())
let asset name = read_file (Filename.concat (Filename.concat project_root "web") name)

(** [save_path] is where the game is saved after every action: the file named
    by the [SAVE_FILE] environment variable, or [save.json] in the project
    root when it is unset. Setting [SAVE_FILE] to the empty string turns saving
    off, which the integration checks rely on to get a fresh game. *)
let save_path =
  match Sys.getenv_opt "SAVE_FILE" with
  | Some "" -> None
  | Some path -> Some path
  | None -> Some (Filename.concat project_root "save.json")

(** [game] is the investigation in progress. Handlers read it and replace it
    with the state that {!State} returns; nothing else changes the game. *)
let game : State.t ref = ref (State.start (House.start Case.data))

let clues () = State.clues !game
let house () = State.house !game

(** [opening] is what the player is told when the game opens: where they
    begin, and the haunted events that greeted them there. It is [None] once
    the player has done anything, so refreshing the page before then shows the
    same welcome, and afterwards shows none. *)
let opening : (string * Case.event list) option ref = ref None

(** [act ()] records that the player has done something, ending the opening. *)
let act () = opening := None

(** [new_game ()] replaces the game with a fresh one. The starting room's
    events fire and are journaled at once, as if the player had just walked
    in. *)
let new_game () =
  let fresh, events, _ = State.haunt (State.start (initial_house ())) in
  game := fresh;
  opening :=
    Some
      ( Printf.sprintf "You begin your search in the %s." (room_name (House.location (State.house fresh))),
        events )

(** [save_game ()] writes the game to {!save_path}. A failed save is reported
    on standard error and does not stop the game. *)
let save_game () =
  match save_path with
  | None -> ()
  | Some path -> (
      try State.save path !game
      with Sys_error message -> Printf.eprintf "Could not save the game: %s\n%!" message)

(* On startup, resume the saved game if there is one. A save that cannot be
   trusted is moved aside, not deleted, so it can still be inspected. *)
let () =
  match save_path with
  | Some path when Sys.file_exists path -> (
      match State.load path with
      | Ok saved ->
          game := saved;
          opening :=
            Some
              ( Printf.sprintf "You pick up your search in the %s."
                  (room_name (House.location (State.house saved))),
                [] );
          Printf.printf "Resumed the saved game from %s\n%!" path
      | Error message ->
          let aside = path ^ ".bad" in
          (try Sys.rename path aside with Sys_error _ -> ());
          Printf.eprintf "%s\nStarting a new game. The old save was moved to %s\n%!" message aside;
          new_game ())
  | _ -> new_game ()

(** [haunt ()] fires whatever is now due in the player's room and is the
    events with the clues that were new. *)
let haunt () =
  let next, events, found = State.haunt !game in
  game := next;
  (events, found)

let current_routes () = House.routes Case.data ~clues:(clues ()) (House.location (house ()))

let route_json (route : House.route) =
  json_assoc
    [
      ("id", json_string route.room);
      ("name", json_string (room_name route.room));
      ("passage", match route.passage with None -> `Null | Some p -> json_string p.name);
      ("hallway",
       match hallway_between (House.location (house ())) route.room with
       | Some name when route.passage = None -> json_string name
       | _ -> `Null);
    ]

let passage_json (passage : Case.passage) =
  json_assoc
    [
      ("id", json_string passage.id);
      ("name", json_string passage.name);
      ("between", `List [ json_string (fst passage.between); json_string (snd passage.between) ]);
      ("open", `Bool (House.passage_open ~clues:(clues ()) passage));
      ("used", `Bool (List.mem passage.id (House.passages_used (house ()))));
    ]

let room_json (room : Case.room) =
  let here = House.location (house ()) in
  json_assoc
    [
      ("id", json_string room.id);
      ("current", `Bool (room.id = here));
      ("visited", `Bool (List.mem room.id (House.visited (house ()))));
      ("reachable", `Bool (List.exists (fun (r : House.route) -> r.room = room.id) (current_routes ())));
      ("name", json_string room.name);
      ("description", json_string room.description);
      ("row", json_int room.row);
      ("col", json_int room.col);
      ("objects", `List (List.map (fun (object_ : Case.object_) ->
        json_assoc [ "id", json_string object_.id; "name", json_string object_.name;
          "locked", `Bool (not (Case.unlocked (clues ()) object_));
          "inspected", `Bool (List.mem object_.clue (clues ())) ]) room.objects));
    ]

let topic_json (topic : Dialogue.topic) =
  json_assoc [ ("id", json_string topic.Dialogue.id); ("prompt", json_string topic.prompt) ]

let character_json (character : Dialogue.suspect) =
  let questions =
    State.session !game character
    |> Dialogue.available_topics
    |> List.map topic_json
  in
  json_assoc
    [
      ("id", json_string character.Dialogue.id);
      ("name", json_string character.name);
      ("greeting", json_string character.greeting);
      ("questions", `List questions);
    ]

let current_room () =
  match find_room (House.location (house ())) with
  | Some room -> room
  | None -> List.hd rooms

let clue_json (clue : Case.clue) =
  json_assoc [ "id", json_string clue.id; "title", json_string clue.title;
    "kind", json_string clue.kind; "source", json_string clue.source;
    "description", json_string clue.description ]

let event_json (event : Case.event) =
  json_assoc [ "id", json_string event.id; "name", json_string event.name; "text", json_string event.text ]

let state_json ?(notice = "") ?(new_evidence = []) ?(haunting = []) character_id =
  let room = current_room () in
  let selected_character = Option.bind character_id find_character in
  json_assoc
    [
      ("story", json_assoc [ "title", json_string Case.data.title;
        "intro", json_string Case.data.intro; "objective", json_string Case.data.objective ]);
      ("weapons", `List (List.map (fun (weapon : Case.weapon) ->
        json_assoc [ "id", json_string weapon.id; "name", json_string weapon.name ]) Case.data.weapons));
      ("rooms", `List (List.map room_json rooms));
      ("characters",
       `List
         (List.map
            (fun character ->
              json_assoc
                [
                  ("id", json_string character.Dialogue.id);
                  ("name", json_string character.name);
                ])
            Dialogue.suspects));
      ("selectedRoom", room_json room);
      ("location", json_string room.id);
      ("routes", `List (List.map route_json (current_routes ())));
      ("passages", `List (List.map passage_json Case.data.passages));
      ("haunting", `List (List.map event_json haunting));
      ("selectedCharacter",
       (match selected_character with
       | None -> `Null
       | Some character -> character_json character));
      ("clues", `List (List.map json_string (clues ())));
      ("evidence", `List (List.filter_map Case.find_clue (clues ()) |> List.map clue_json));
      ("newEvidence", `List (List.map json_string new_evidence));
      ("history",
       `List
         (List.map
            (fun (e : State.entry) ->
              json_assoc
                [ ("speaker", json_string e.speaker); ("prompt", json_string e.prompt);
                  ("text", json_string e.text) ])
            (State.history !game)));
      ("ending", match State.ending !game with None -> `Null | Some text -> json_string text);
      ("notice", json_string notice);
      ("opening", match !opening with Some (text, _) -> json_string text | None -> `Null);
    ]

let json_response ?(notice = "") ?(new_evidence = []) ?(haunting = []) params =
  Yojson.Basic.to_string
    (state_json ~notice ~new_evidence ~haunting (param "suspect" params))

let ask_response params =
  act ();
  let new_evidence = ref [] in
  let notice =
    match (param "suspect" params, param "topic" params) with
    | Some suspect_id, Some topic_id ->
        (match find_character suspect_id with
        | None -> "Unknown character."
        | Some suspect ->
            let next, result = State.ask !game suspect topic_id in
            game := next;
            (match result with
            | Dialogue.Replied { text; newly_found } ->
                new_evidence := Option.to_list newly_found;
                suspect.name ^ ": " ^ text
            | Dialogue.Locked _ -> "You do not have enough information for that question yet."
            | Dialogue.Already_asked message -> message
            | Dialogue.Unknown_topic -> "That question is unavailable."))
    | _ -> "Select a character and a question first."
  in
  let haunting, found = haunt () in
  json_response ~notice ~new_evidence:(!new_evidence @ found) ~haunting params

let inspect_response params =
  act ();
  let new_evidence = ref [] in
  let here = current_room () in
  let notice =
    match param "room" params, param "object" params with
    | Some requested, Some _ when requested <> here.id ->
        Printf.sprintf "You are in the %s. Walk to the %s before searching it." here.name
          (room_name requested)
    | _, Some object_id ->
        (match Case.find_object here object_id with
        | None -> "That object is not in this room."
        | Some object_ -> (
            let next, result = State.inspect !game here object_ in
            game := next;
            match result with
            | State.Locked -> "The panel is locked. Investigate the knocking in the hall to find a way in."
            | State.Found ->
                new_evidence := [ object_.clue ];
                object_.description
            | State.Seen_before -> object_.description))
    | _ -> "Select an object to inspect."
  in
  let haunting, found = haunt () in
  json_response ~notice ~new_evidence:(!new_evidence @ found) ~haunting params

(** [via_rooms destination] names the rooms the player can walk to now from
    which [destination] is one more step, as an English list such as
    ["the Library, the Billiard Room, or the Dining Room"]. *)
let via_rooms destination =
  let names =
    current_routes ()
    |> List.filter (fun (r : House.route) ->
           List.exists (fun (onward : House.route) -> onward.room = destination)
             (House.routes Case.data ~clues:(clues ()) r.room))
    |> List.map (fun (r : House.route) -> "the " ^ room_name r.room)
  in
  match List.rev names with
  | [] -> None
  | [ only ] -> Some only
  | last :: rest -> Some (String.concat ", " (List.rev rest) ^ ", or " ^ last)


let move_response params =
  act ();
  let haunting = ref [] and new_evidence = ref [] in
  let notice =
    match param "room" params with
    | None -> "Choose a room to walk to."
    | Some requested -> (
        let from = House.location (house ()) in
        (* Route hints describe the house as it was before the move. *)
        let blocked reason =
          match via_rooms requested with
          | Some via -> Printf.sprintf "%s Try going through %s." reason via
          | None -> reason
        in
        let next, result, found = State.move !game requested in
        game := next;
        match result with
        | House.Moved { passage; first_time_through; events } ->
            haunting := events;
            new_evidence := found;
            (match passage with
            | Some p when first_time_through -> p.description
            | Some p ->
                Printf.sprintf "You slip through %s to the %s."
                  (String.uncapitalize_ascii p.name) (room_name requested)
            | None -> (
                match hallway_between from requested with
                | Some hall ->
                    Printf.sprintf "You walk the %s to the %s."
                      (String.lowercase_ascii hall) (room_name requested)
                | None -> "You walk to the " ^ room_name requested ^ "."))
        | House.Already_here -> "You are already in the " ^ room_name requested ^ "."
        | House.Not_connected ->
            blocked
              (Printf.sprintf "No hallway joins the %s to the %s." (room_name from)
                 (room_name requested))
        | House.Passage_locked _ ->
            (* Hint that something is there without naming the passage. *)
            blocked
              (Printf.sprintf
                 "No hallway joins the %s to the %s, though a cold draft seems to come from inside the walls."
                 (room_name from) (room_name requested))
        | House.Unknown_room -> "There is no such room.")
  in
  json_response ~notice ~new_evidence:!new_evidence ~haunting:!haunting params

let accuse_response params =
  act ();
  let notice =
    match param "accused" params, param "weapon" params, param "location" params with
    | Some suspect, Some weapon, Some room
      when Option.is_some (find_character suspect) && Option.is_some (find_room room)
        && List.exists (fun (w : Case.weapon) -> w.id = weapon) Case.data.weapons ->
        let next, correct = State.accuse !game ~suspect ~weapon ~room in
        game := next;
        if correct then "Case solved. Your accusation accounts for the suspect, weapon, and room."
        else "That combination does not fit the case. Review the physical evidence and witness accounts, then try again."
    | _ -> "Choose a suspect, a weapon, and a room before making an accusation."
  in
  json_response ~notice params

(** [state_response params] is the current state. Until the player first acts
    it also carries the events of the starting room, so the page shows them on
    arrival. *)
let state_response params =
  let haunting = match !opening with Some (_, events) -> events | None -> [] in
  json_response ~haunting params

(** [new_game_response params] throws the current game away and starts again. *)
let new_game_response params =
  new_game ();
  state_response params

(** [saved f params] is [f params], with the game saved afterwards. Every
    action goes through it, so a save on disk is never more than one action
    behind. *)
let saved f params =
  let body = f params in
  save_game ();
  body

let route target =
  let path = List.hd (String.split_on_char '?' target) in
  let params = query_params target in
  match path with
  | "/" | "/index.html" -> (200, "text/html; charset=utf-8", asset "index.html")
  | "/style.css" -> (200, "text/css; charset=utf-8", asset "style.css")
  | "/app.js" -> (200, "text/javascript; charset=utf-8", asset "app.js")
  | "/assets/estate-plan.svg" -> (200, "image/svg+xml; charset=utf-8", asset "assets/estate-plan.svg")
  | "/assets/suspect-portraits.png" -> (200, "image/png", asset "assets/suspect-portraits.png")
  | "/api/state" -> (200, "application/json; charset=utf-8", state_response params)
  | "/api/ask" -> (200, "application/json; charset=utf-8", saved ask_response params)
  | "/api/inspect" -> (200, "application/json; charset=utf-8", saved inspect_response params)
  | "/api/move" -> (200, "application/json; charset=utf-8", saved move_response params)
  | "/api/new-game" -> (200, "application/json; charset=utf-8", saved new_game_response params)
  | "/api/accuse" -> (200, "application/json; charset=utf-8", saved accuse_response params)
  | _ ->
      (404, "text/plain; charset=utf-8", "Not found")


let status_text = function 200 -> "200 OK" | 404 -> "404 Not Found" | _ -> "500 Internal Server Error"

let browser_launcher () =
  if Sys.os_type = "Win32" then ("cmd", [| "cmd"; "/c"; "start"; "" |])
  else if Sys.file_exists "/usr/bin/open" then ("/usr/bin/open", [| "/usr/bin/open" |])
  else ("xdg-open", [| "xdg-open" |])

let open_browser url =
  let command, args = browser_launcher () in
  let args = Array.append args [| url |] in
  Lwt.async (fun () ->
      Lwt.catch
        (fun () ->
          Lwt_process.exec (command, args) >|= function
          | Unix.WEXITED 0 -> ()
          | _ ->
              Printf.eprintf "Could not open a browser automatically. Open %s manually.\n%!" url)
        (fun _ ->
          Printf.eprintf "Could not open a browser automatically. Open %s manually.\n%!" url;
          Lwt.return_unit))

let handle_connection fd address =
  let input = Lwt_io.of_fd ~mode:Lwt_io.Input fd in
  let output = Lwt_io.of_fd ~mode:Lwt_io.Output fd in
  let rec read_headers () =
    Lwt_io.read_line_opt input >>= function
    | None | Some "" | Some "\r" -> Lwt.return_unit
    | Some _ -> read_headers ()
  in
  let request =
    Lwt_io.read_line_opt input >>= function
    | None -> Lwt.return (404, "text/plain; charset=utf-8", "Not found")
    | Some line ->
        read_headers () >|= fun () ->
        match String.split_on_char ' ' line with
        | "GET" :: target :: _ -> route target
        | _ -> (404, "text/plain; charset=utf-8", "Only GET is supported")
  in
  Lwt.catch
    (fun () ->
      request >>= fun (status, content_type, body) ->
      let headers =
        Printf.sprintf
          "HTTP/1.1 %s\r\nContent-Type: %s\r\nCache-Control: no-store\r\nContent-Length: %d\r\nConnection: close\r\n\r\n"
          (status_text status) content_type (String.length body)
      in
      Lwt_io.write output (headers ^ body) >>= fun () ->
      Lwt_io.flush output >>= fun () ->
      Lwt_io.close input >>= fun () ->
      Lwt_io.close output >|= fun () ->
      ignore address)
    (fun _ ->
      Lwt.catch (fun () -> Lwt_io.close input) (fun _ -> Lwt.return_unit)
      >>= fun () ->
      Lwt.catch (fun () -> Lwt_io.close output) (fun _ -> Lwt.return_unit))

let serve port =
  (* A browser may cancel an image request when it navigates away. Let the
     connection handler catch EPIPE instead of terminating the whole game. *)
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let open Lwt_unix in
  let socket = socket PF_INET SOCK_STREAM 0 in
  setsockopt socket SO_REUSEADDR true;
  let rec accept_loop () =
    accept socket >>= fun (client, address) ->
    Lwt.async (fun () -> handle_connection client address);
    accept_loop ()
  in
  Lwt_main.run
    (bind socket (ADDR_INET (Unix.inet_addr_loopback, port)) >>= fun () ->
     listen socket 16;
     Printf.printf "Mystery game ready at http://127.0.0.1:%d\n%!" port;
     if Sys.getenv_opt "NO_BROWSER" <> Some "1" then
       open_browser (Printf.sprintf "http://127.0.0.1:%d" port);
     accept_loop ())

let () =
  let port =
    match Sys.getenv_opt "PORT" with
    | None -> 8080
    | Some value ->
        (match int_of_string_opt value with
        | Some port when port > 0 && port < 65536 -> port
        | _ -> failwith "PORT must be an integer between 1 and 65535")
  in
  serve port
