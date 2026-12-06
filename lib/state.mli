(** The whole investigation in one value: the clues found, the interviews in
    progress, where the player is in the house, the investigation journal, and
    the ending once the case is solved. Also saving that value to a file and
    loading it back.

    A value of type {!t} is immutable. Every action returns a new state, and an
    action that is refused (a locked question, a blocked move, an object that
    is still shut) returns the state it was given, so a failed action never
    loses progress. The server keeps the current state in a single reference;
    everything about how the game changes lives here, where it can be tested
    without a server.

    Clues belong to the whole investigation. {!add_clue} is the one way a clue
    enters the notebook, and it passes the clue on to every interview, so a
    clue found by searching a room opens follow-up questions for every suspect.

    The state follows the shipped case, {!Case.data}, because {!Dialogue}
    builds its suspects from it. *)

type entry = {
  speaker : string;  (** Who or what spoke: a suspect, a room, a passage, or "The house". *)
  prompt : string;  (** What prompted it: a question, an object, or an event's name. *)
  text : string;  (** What the player learned. *)
}
(** One entry in the investigation journal. *)

type t
(** The state of one investigation. *)

val start : House.t -> t
(** [start house] is a new investigation with the player placed by [house], no
    clues, no interviews begun, an empty journal, and no ending. It fires no
    events; call {!haunt} for events in the starting room. *)

(** {1 Reading the state} *)

val clues : t -> string list
(** [clues state] is every clue found, each once, in the order found. *)

val house : t -> House.t
(** [house state] is the player's place in the house. *)

val history : t -> entry list
(** [history state] is the investigation journal, oldest entry first. *)

val ending : t -> string option
(** [ending state] is the solution's explanation once a correct accusation has
    been made, and [None] before that. *)

val session : t -> Dialogue.suspect -> Dialogue.session
(** [session state suspect] is the interview with [suspect] so far: the stored
    one if the player has questioned them, and otherwise a fresh interview that
    already holds every clue in {!clues}. *)

(** {1 Actions} *)

val add_clue : t -> string -> t * bool
(** [add_clue state clue] adds [clue] to the notebook and to every interview,
    and is [true] if [clue] was new. If [clue] is already held it returns
    [state] itself and [false]. *)

val record : t -> speaker:string -> prompt:string -> text:string -> t
(** [record state ~speaker ~prompt ~text] adds one entry to the end of the
    journal. *)

val ask : t -> Dialogue.suspect -> string -> t * Dialogue.result
(** [ask state suspect topic] puts question [topic] to [suspect]. On
    [Replied], the question is marked asked, any clue it yields is added with
    {!add_clue}, and the question and reply are journaled under the suspect's
    name. On any other result the state is unchanged. *)

type inspection =
  | Found  (** The object's clue was new; it is now held and journaled. *)
  | Seen_before  (** The player already holds the object's clue. Nothing changes. *)
  | Locked  (** The object needs clues the player does not hold yet. Nothing changes. *)

val inspect : t -> Case.room -> Case.object_ -> t * inspection
(** [inspect state room object_] searches [object_] in [room]. It does not
    check that the player is standing in [room]; the caller decides that. On
    [Found] the journal gains an entry under [room]'s name. *)

val haunt : t -> t * Case.event list * string list
(** [haunt state] fires every haunted event now due in the player's room (see
    {!House.haunt}), journals each under ["The house"], and adds the clues
    they yield. It returns the new state, the events that fired, and the clues
    that were new. Call it after anything that gives the player a clue. *)

val move : t -> string -> t * House.move_result * string list
(** [move state room] walks the player to [room] (see {!House.move}). The first
    trip through a passage is journaled under the passage's name before
    anything that happens on arrival; the events that fire on arrival are then
    journaled and their clues added. It returns the new state, the result of
    the move, and the clues that were new. A refused move returns [state]
    itself and no clues. *)

val accuse : t -> suspect:string -> weapon:string -> room:string -> t * bool
(** [accuse state ~suspect ~weapon ~room] is [true] if the accusation matches
    the solution, in which case the ending is set to the solution's
    explanation. A wrong accusation returns [state] itself and [false], so the
    player can keep investigating. *)

(** {1 Saving and loading} *)

val save_version : int
(** [save_version] is the version number written into every save file. A file
    with any other version is refused by {!of_json}. *)

val to_json : t -> Yojson.Basic.t
(** [to_json state] is [state] as a JSON object: the save-file version, the
    case title, the clues, the house (location, visited rooms, fired events,
    used passages), the questions asked of each suspect, the journal, and the
    ending. *)

val of_json : Yojson.Basic.t -> (t, string) result
(** [of_json json] is the state that [json] describes, or [Error message] if it
    cannot be trusted. [of_json (to_json s)] is [Ok s'] where [s'] behaves
    exactly like [s].

    A save is refused, with a message beginning ["Save file"], if it is
    {e corrupted}: a field is missing or has the wrong type, or an identifier is
    repeated. It is also refused if it is {e out of date} with the case: its
    version is not {!save_version}; its case title is not {!Case.data}'s; it
    names a clue, room, event, passage, suspect, or question the case does not
    have; the player is in a room they never visited; or a question asked, an
    event fired, or a passage used needs a clue the notebook does not hold, or
    yields one it does not hold. *)

val save : string -> t -> unit
(** [save path state] writes {!to_json} [state] to [path]. It writes a
    temporary file next to [path] and then renames it over [path], so an
    interrupted save leaves the previous save intact.
    @raise Sys_error if the file cannot be written. *)

val load : string -> (t, string) result
(** [load path] reads the save at [path] with {!of_json}. It is [Error] if the
    file cannot be read, is not valid JSON, or is refused by {!of_json}. *)
