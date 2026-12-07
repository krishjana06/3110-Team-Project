# Installation and first run

These instructions build and run Haunted Murder from a fresh OPAM switch. Run
project commands from the repository root, the directory containing
`dune-project`, `bin/`, `lib/`, `data/`, and `web/`.

## Supported setup

The commands below target macOS and Ubuntu/Debian Linux. The setup was checked
on macOS 27.2.1 with OCaml 5.3.0, OPAM 2.5.2, and Dune 3.24.2. Linux commands
are provided but have not been independently checked on Linux.

## Get the source

Either clone the project using the repository URL supplied by the course team:

```sh
git clone <repository-url>
cd 3110-Team-Project
```

Or download `source.zip`, then unpack it into a new project directory:

```sh
mkdir 3110-Team-Project
cd 3110-Team-Project
unzip /path/to/source.zip
```

The archive includes the case data, tests, and web assets. No separate data or
asset download is needed.

## Install system prerequisites

On macOS, install OPAM and Apple's command-line build tools if they are not
already present:

```sh
brew install opam
xcode-select --install
```

If the command-line tools are already installed, `xcode-select --install` may
report that fact; continue with OPAM setup.

On Ubuntu or Debian:

```sh
sudo apt-get update
sudo apt-get install -y opam build-essential m4 pkg-config git unzip
```

Initialize OPAM if this is its first use on the machine:

```sh
opam init
```

## Create a fresh OPAM switch and install packages

From any directory, create an isolated switch with the tested OCaml compiler:

```sh
opam switch create haunted-murder 5.3.0
eval "$(opam env --switch=haunted-murder)"
opam install dune.3.24.2 lwt yojson ounit2
```

If the switch already exists, activate it and install any missing packages:

```sh
eval "$(opam env --switch=haunted-murder)"
opam install dune.3.24.2 lwt yojson ounit2
```

Return to the project root before building or running commands:

```sh
cd /path/to/3110-Team-Project
```

## Build and run

Build the game and run the automated OCaml test suites:

```sh
dune build
dune test --force
```

`--force` asks Dune to run the tests even when it has cached an earlier result.
The tests use the case and fixture files included in the project.

Start the browser game:

```sh
dune exec bin/main.exe
```

The server listens on `http://127.0.0.1:8080` and attempts to open that address
in the default browser. If it cannot open a browser, enter the address manually.
Stop the server with **Ctrl+C**. Progress is held in server memory and resets
when the server stops. Each launch randomly selects one authored case: Mustard
in the Study, White in the Kitchen, or Plum in the Library. The selection is
shared by browsers connected to that server and may repeat on a later launch.
Set `CASE_VARIANT=mustard`, `CASE_VARIANT=white`, or `CASE_VARIANT=plum` before
the command to choose a specific case.

If port 8080 is already occupied, choose another port:

```sh
PORT=8081 dune exec bin/main.exe
```

To run without opening a browser automatically, set `NO_BROWSER=1`:

```sh
NO_BROWSER=1 dune exec bin/main.exe
```

## Short example

For a predictable starting location, launch from the project root with:

```sh
CASE_VARIANT=mustard START_ROOM=study dune exec bin/main.exe
```

In the browser, select Colonel Mustard and ask where he was. Return to the
Study and inspect the writing desk. The desk reveals a cufflink; interview
Mustard again and the cufflink follow-up question should now be available.
This demonstrates how an interview and a room search share clues. Pinning
`CASE_VARIANT=mustard` makes this example reproducible.

## Optional HTTP and browser checks

The OUnit tests above need no running server. The additional HTTP and DOM checks
are optional. They require Python 3, Node.js with npm, and `jsdom` for the DOM
check. No credentials or external service are used.

In one terminal, from the project root, start a fresh server with a predictable
location:

```sh
START_ROOM=study PORT=8082 NO_BROWSER=1 dune exec bin/main.exe
```

In a second terminal, also from the project root, run the HTTP playthrough:

```sh
GAME_TEST_URL=http://127.0.0.1:8082 python3 test/playthrough.py
```

The HTTP playthrough changes the running game's state. Stop the server with
**Ctrl+C** and start a fresh one with the command above before running the DOM
check.

Install `jsdom` outside the project and run the browser application checks:

```sh
npm install --prefix /tmp/haunted-murder-ui-check --no-audit --no-fund \
  --ignore-scripts --package-lock=false jsdom
NODE_PATH=/tmp/haunted-murder-ui-check/node_modules \
  GAME_TEST_URL=http://127.0.0.1:8082 node test/workspace_test.cjs
```

The JavaScript can also be checked for syntax errors with:

```sh
node --check web/app.js
```

## Setup verification record

- Fresh-switch check in this environment: passed with macOS 27.2.1, OCaml
  5.3.0, OPAM 2.5.2, and Dune 3.24.2. From an isolated OPAM root, the switch
  creation, package installation, `dune build`, and `dune test --force`
  commands all succeeded. This used the current checkout, not a fresh clone.
- Independent teammate check on a fresh clone and fresh OPAM switch: passed.
  Vikram Davey (vsd24), who did not write these instructions, cloned the
  repository into an empty directory, created the `haunted-murder` switch from
  scratch, installed the listed packages, and ran `dune build`,
  `dune test --force`, and `dune exec bin/main.exe`. Every step succeeded as
  written, with no undocumented prerequisite and no change to any command, and
  the server served the game in a browser.
- Tester: Vikram Davey (vsd24), December 7, 2026
- OS/version: macOS 14.1.1
- OCaml version: 5.3.0
