# PET applications through PETdisk MAX

The PET 4032 examples target 40-column BASIC 4.0. The original VICE
PETdisk MAX beta 1 configuration is read-only. For sequential writes,
use [beta 2](https://github.com/oodler577/vice-petdisk-max/releases/tag/petdisk-max-0.1.0-beta.2)
and the writable Santa setup below. Both configurations have been exercised
in Linux VICE. Interactive Windows and physical write tests remain separate.

## Read-only setup

Download and extract [the Windows beta ZIP](https://github.com/oodler577/vice-petdisk-max/releases/tag/petdisk-max-0.1.0-beta.1).
Edit the plain ASCII uppercase PETDISK.CFG in the extracted directory:

    10,89.40.31.51/cgi-bin/pet40/petdisk-max/conference.cgi
    11,89.40.31.51/cgi-bin/pet40/petdisk-max/pilot.cgi
    9,89.40.31.51/cgi-bin/pet40/petdisk-max/santa.cgi

Restart with PETSGI-FIRMWARE.bat (not PET4032.bat). Do not include the
http:// prefix in configuration values. Unit numbers are intentionally
fixed in the generated programs for these three public examples.

1. At BASIC READY, LOAD"$",10 followed by LIST. LOAD"HELLO",10 and RUN.
2. LOAD"START",11 and RUN. Highlight and choose Hello; the program loads
   a distinct tokenized BASIC program and immediately executes it using
   BASIC's native in-program LOAD semantics. B or left returns.
3. Back at START, choose Enter Your Name. Enter 1–10 A–Z letters.
   The BASIC program loads E_<NAME> from the same device; the Perl CGI
   validates the selector and generates the personalized greeting. Q
   returns from the input prompt. No data is persisted.
4. Quit to BASIC. LOAD"SANTA",9 and RUN. Use up/down, Return, N/P,
   W (workshop), B/left (back), and Q (quit on the ledger). The PET
   displays the same fictional SQLite records and two-check state as
   the X16 Santa app. It reads twelve children per page; a selected
   letter shows both toys. Back restores the child's focused row.

No PC browser or special PET bootstrap PRG is required. Only the
first direct BASIC LOAD needs a subsequent RUN.

## Application anatomy

- cgi-bin/pet40/petdisk-max/pilot.cgi: CGI initialization and target
  selection; PETSGI::App::PETPilot registers START, HELLO, INPUT and
  resolves only valid E_<NAME>.PRG requests.
- cgi-bin/pet40/petdisk-max/santa.cgi: CGI initialization and target
  selection; PETSGI::App::PETSanta constructs PET-specific pages from
  PETSGI::App::Santa (the same data model as the X16 application)
  using a read-only SQLite connection.
- PETSGI::Page's existing heading, text, rule, cursor_menu, item, back,
  theme and status descriptions are reused. PET40 supplies reverse
  video for headings and selection. No new DSL keyword is needed.
- PETSGI::Application accepts an optional model object (model accessor)
  to hold application-specific business data access; the application
  still uses view/resource registration and Dispatch::Fu for operations.
- The PET renderer's action callback generates a native LOAD of a
  short extensionless filename on the configured unit. BASIC executes
  the loaded program when LOAD occurs inside a running program.
- PETdisk MAX requests a length (file=NAME.PRG&l=1) followed by one
  or more byte-range GETs (file=NAME.PRG&s=0&e=512). The cache materializes
  each program to keep bytes consistent between these requests.
- Selectors are filename-safe, short and allowlisted; generated page
  text is quoted by the BASIC compiler. Never write from any GET.

## Shared-hosting deployment

Use the framework's normal CGI::Tiny, Dispatch::Fu and
Util::H2O::More prerequisites. The Santa view additionally requires
DBI and DBD::SQLite via the hosting Perl module installer. Initialize
a fictional demo database using the existing Santa setup, not from
the read-only PET CGI. Keep the DB outside document root. Set
PETSGI_SANTA_DB if not using the example default path. Set PETSGI_CACHE
to a separate writable cache directory for each app; do not give the
web process permission to edit scripts. Run the CGIs as normal Apache
CGI scripts, no PHP.

## Writable Santa beta (separate from the read-only edition)

The dedicated santa-write.cgi uses the same fictional SQLite database as
Santa on the X16. The original santa.cgi remains read-only. Use the
write-enabled VICE PETdisk MAX beta 2 and PETSGI-SANTA-WRITE.bat with
PETDISK-WRITE.CFG, or configure
unit 9 with the new endpoint and enable -petdiskmaxwrite9 explicitly:

    9,89.40.31.51/cgi-bin/pet40/petdisk-max/santa-write.cgi

At BASIC READY:

    LOAD"SANTA",9
    RUN

A adds a child; select an entry, then E edits the letter and C confirms
each of two checks. RETURN retains a field, a single dash clears it, and
Y/N confirms/cancels. Editing resets both checks. No delete operation exists.
The screen shows the server-confirmed receipt. Server validation rejects
invalid characters, oversized inputs, stale revisions and conflicting
duplicate nonces. The request is bounded to one sequential write block
using OPEN 2,9,2,"PETFORM,S,W", PRINT#2 and CLOSE 2. The original firmware
constructs the base64 PUT query, and the PET loads a receipt PRG by a short
unique nonce prefix. No GET can change the database.

The Linux VICE PET 4032 ROM, isolated actual CGI and disposable SQLite
database were exercised end to end: create, check twice, edit with cleared
second toy, and reset checks. The app test also verifies duplicate
submission and read-only compatibility. Windows CI checks the firmware
HTTP fixture; the Windows interactive and real hardware tests remain
separate. SAVE and general command-channel writes are not required or
implemented in the VICE beta.

## Christmas refinements

The PET ledger, letter and workshop have two green-monochrome text trees.
The ledger still allows 12 children per page. From START on device 11
choose 3 (Jingle Bells). Or from SANTA on device 9 select W (Workshop)
then J (Play Jingle Bells). It is also a standalone PRG:

    LOAD"JINGLE",11
    RUN

The chorus of James Lord Pierpont's public-domain Jingle Bells (1857) is
generated in Perl as linked BASIC 4.0 lines and played on the PET's
native 6522 VIA CB2 output (one square-wave voice). In VICE enable sound.
R replays after completion; B/left returns and Q stops & quits, both
silencing the sound. Prefer those keys to RUN/STOP; if interrupted in
BASIC, use POKE 59464,0:POKE 59467,PEEK(59467) AND 227 to silence.
Physical machines without a built-in speaker need suitable sound output;
do not connect a speaker directly to a VIA output.

PET BASIC LOAD within a running program keeps variables. A newly loaded
stateless PET page may be larger than its predecessor; allocating
variables at the old workspace can overwrite its BASIC text. PET40's
prepare_chained method reserves line 1, sets VARTAB ($2A/$2B) to the
actual end of the linked PRG, and executes CLR before its own variables
are allocated. This is specific to PET BASIC 4.0, not a generic BASIC
keyword. The cursor renderer, pilot input and player use it. No new
emulator build is required. Audio was recorded in Linux VICE and its
note fundamentals matched the intended C4, D4, E4, F4 and G4. Native
PET audio is deliberately monophonic, not X16 PSG audio.

## Full demo configuration and upstream file service

The [PET / PETdisk MAX guide](http://89.40.31.51/pet40/petdisk-max/) has
downloadable complete CFG examples for read-only and writable Santa,
with Wi-Fi placeholders for physical hardware (ignored by the modified VICE).
Unit 8 now hosts an independent file service. See
[PETDISK-FILE-SERVICE.md](PETDISK-FILE-SERVICE.md) for commands and comparison
with the original PHP. The existing unit 9–11 mappings are unchanged.

## Native Guestbook

Choose the [Guestbook setup](http://89.40.31.51/cgi-bin/pet40/petdisk-max/guestbook.cgi)
to sign and read the same public greetings as the X16 client. The dedicated
CFG maps Guestbook to unit 8 instead of the generic file service, with
writable Santa retained on unit 9. See [PET-GUESTBOOK.md](PET-GUESTBOOK.md).
The original configurations remain available.
