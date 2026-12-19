# Christmas Guestbook

A simple, native Commander X16 guestbook for the conference. Visitors
browse a paginated list of greetings (newest first), highlight an entry,
read its Christmas postcard, or sign the book. The server supplies every
screen as linked tokenized BASIC, using the shared form and loader ABI.

## Run

Download http://89.40.31.51/downloads/PETSGI-GUESTBOOK.zip and extract the
PRG and matching x16net.bin to a fresh writable device-8 folder.
Use R49 serial/network overlay, -serialcard, 65C02 at 8 MHz and 2 MiB of
banked RAM. Return enters the application. The default CGI is
http://89.40.31.51/cgi-bin/x16/serialcard/guestbook.cgi.

- Up/Down moves the highlighted entry; Return reads its full greeting.
- A signs the guestbook. Nickname and the first line are required; the
  second line is optional. Each field permits up to 24 characters.
- Up/Down and Return navigate the form; DEL erases, HOME clears, ESC
  cancels. At confirmation, Y submits and N returns to the form.
- Left/B/Return from a postcard returns to the list.
- N/P change pages, R reloads, Q quits from the list.

The public demo has clearly labeled sample entries. Use a nickname and
no private information. Anyone with the endpoint may read and submit
greetings; HTTP is unencrypted and there is no authentication, automated
moderation, anti-spam system, edit or public delete. The demo is limited
to 250 entries, 8 per page. An operator can review records or disable
the CGI when the demonstration is finished.

## Deploy on shared hosting

Install the base PETSGI modules and optional DBI and DBD::SQLite.
Initialize a private database outside the web document root, writable
by the CGI account, e.g.:

    mkdir -p /private/path/guestbook
    perl -Ilib -MPETSGI::App::Guestbook -e \
      'PETSGI::App::Guestbook->new(db=>shift)->initialize' \
      /private/path/guestbook/guestbook.sqlite

Set PETSGI_GUESTBOOK_DB to this database filename or use the default
guestbook/guestbook.sqlite beside cgi-bin. Copy the executable CGI and
read-only modules. Do not expose the SQLite file. No Apache change
beyond the existing binary CGI setup is needed.

## Implementation

The MIT-licensed CGI entry point connects App::Guestbook (SQLite, strict
input validation, UTC timestamps, parameterized SQL, transaction and
idempotent nonce) to Target::X16::Guestbook (native text-cell Christmas
postcard frame, cursor highlights and list/detail/form screens).
It reuses the Form DSL and X16FormCGI adapter. GET/HEAD do not change
records; POST signs a greeting. Retrying an identical submitted form
does not create another greeting. A conflicting nonce is rejected.
The form field character set is restricted to uppercase letters,
digits, spaces, period, apostrophe and dash. No new keyword is needed.
The schema and app logic are independent of the X16; the renderer and
loader are specific to serialcard, and other targets are not tested.

Build: make -C client/x16 guestbook. The profile in configure-loader.pl
sets the welcome text, palette and default URL. Package the paired driver.

## Commodore PET 4032

The [PET Guestbook](PET-GUESTBOOK.md) shares the X16 database, validation,
capacity and nonce rules. Use the [PET connection guide](http://89.40.31.51/cgi-bin/pet40/petdisk-max/guestbook.cgi)
and the dedicated Guestbook CFG and launcher to sign through unit 8.
The [browser guestbook](http://89.40.31.51/cgi-bin/web/guestbook.cgi) offers
both PET and X16 native connection links; it does not accept HTML writes.
