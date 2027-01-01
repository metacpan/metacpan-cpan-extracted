# Santa's Good List

A PETSGI Christmas demonstration for X16, C128, C64 and PET. Santa can add, read and update
fictional children. A record has a name and up to two optional toys.
Two separate confirmations mark a record ready. Saving a changed letter
resets both confirmations. There is no delete operation in the application.

## Run

Get http://89.40.31.51/downloads/PETSGI-SANTA.zip, extract into a fresh
writable device-8 folder, and keep PETSGI-SANTA.PRG beside x16net.bin.
In X16 For All Time, choose the R49 serial-network overlay, -serialcard,
65C02 at 8 MHz, 2048 KiB banked RAM. Run and accept the default URL:
http://petsgi.org/x16/santa.

* Arrow keys highlight a child. Return retrieves the letter.
* A adds a child. E edits from the letter. Up/Down change fields,
  Return advances (last field opens the save confirmation), DEL erases
  the last character, HOME clears the field, ESC cancels.
* Y confirms save or the individual check. N returns without saving.
* C opens the next check. Check 1 and Check 2 are separate server mutations.
* Left/B returns to the current child's position in the ledger.
* N/P change pages, R refreshes, W opens the workshop statistics.
* On a failed network transfer R retries the same request; B returns to
  the current screen. Successful retries cannot create a duplicate record
  or grant an extra check. The database revision detects stale edits.
* Q quits from the ledger.

The seeded names are fictional demonstration records (including Will).
This public plain HTTP demonstration is intentionally shared. Never supply
real children, addresses, personal details or private information.
No user authentication or sessions are provided. The limit is 250 children.

## Native C128 BASIC 7 (Meatloaf)

Use the 40/80-display selector before loading, in native C128 mode:

    LOAD"HTTP://PETSGI.ORG/ML/C128/SANTA",8
    RUN

Or enter LOAD"ML:C128SANTA",8 followed by RUN. Replace 8
with the device number of your Meatloaf. Both displays use native color
and character-art Christmas trees. 40 columns show a compact ledger,
selected letter and totals. 80 columns show a 12-row ledger, side-by-side
letter preview and workshop counts. The selected row includes [--],
[X-] or [XX] for the two independent checks. Return opens a letter;
A adds, E edits, C checks, W displays the colored workshop progress bar,
F searches the current two-page snapshot, N/P turns pages, R refreshes,
and Q quits. On the native IEC form, Return accepts a field, DEL erases,
HOME clears, LEFT cancels, and Y/N confirms/cancels the transaction.

The data, nonce/revision checks and write receipt are shared with the
other platforms. Use fictional records only. No REU is required. For the
optional cache use the separate /ml/c128/santa/CACHE.PRG URL. The cache
keeps its performance-oriented assembly renderer, adds a decorative
tree on full list redraws, and uses the same existing form transactions.
For the fullest festive presentation use the ordinary Santa root.
No firmware or protocol changes.

## Deploy on shared hosting

Requires the base PETSGI dependencies, DBI and DBD::SQLite. No PHP,
long-running service, database server or AI runtime. Create a private
directory outside the web document root, writable by the CGI account,
and initialize a new SQLite database from the command line as that account:

    mkdir -p /private/path/santa
    perl -Ilib -MPETSGI::App::Santa -e \
      'my $a=PETSGI::App::Santa->new(db=>shift); $a->initialize; $a->seed' \
      /private/path/santa/good-list.sqlite

Set PETSGI_SANTA_DB to the database filename for santa.cgi or use the
default santa/good-list.sqlite beside cgi-bin. Keep the Perl modules and
CGI read-only for the web process. Do not publish the SQLite database.
Existing Apache settings for exact binary Content-Length and no gzip apply.
The base package does not require SQLite for other applications.

## Application and framework

App::Santa owns data, validation, SQL transactions, revisions and receipts.
Its get/mutate methods return semantic screen descriptions. The underlying
data and operations are independent of the X16. PETSGI::App::PETSanta
provides PET presentation and the opt-in sequential file write protocol
(see [PET applications](PET-APPS.md)). The native X16 Meatloaf form CGI
shares the same SQLite model and uses HTTP/IEC instead of the serialcard
ABI (see [Meatloaf integration](MEATLOAF-INTEGRATION.md)).
Target::X16::Santa draws the festive 80x60 screens; Target::X16::Form
provides the shared field editor. The remaining serialcard details below
apply to that access method, not to PETdisk MAX or Meatloaf.

PETSGI::Form exports form, field, submit and cancel. See the Keywords POD.
PETSGI::Widget exports progress, a count/total and percent descriptor.
Adapter::X16FormCGI is an opt-in CGI::Tiny / Dispatch::Fu adapter.
Existing X16CGI GET/HEAD applications are unchanged.

The Santa loader is built from the same source as existing loader 4, with
forms_enabled switched on. It advertises X-PETSGI-Forms: 1 in addition to
X-PETSGI-Loader: 4. A form-capable generated program uses the existing
page mailbox at $1E00, the NUL-terminated URL-encoded POST body at $1EE0
(max 254 bytes), and SYS 8192. A nonempty body selects POST. A blank
body selects GET. The result flag is at $1DFF. The loader clears both
mailboxes after resident calls. The caller retains the strings needed
for retry. Forms use uppercase printable letters, digits, spaces,
periods, apostrophes and dashes; space is encoded as +.

Form submissions use POST with the existing page query selector. All
successful application responses are linked tokenized BASIC PRGs, capped
at 4096 bytes. Failed validation can return a generated message or editable
form. HTTP transport failures do not replace the current BASIC program.
No state changes are made by GET or HEAD.

Build: make -C client/x16 santa
