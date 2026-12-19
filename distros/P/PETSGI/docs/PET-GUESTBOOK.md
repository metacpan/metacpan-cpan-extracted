# Christmas Guestbook on PET 4032

The native PET app shares the existing SQLite guestbook model and database with
the X16 version. View the same public greetings in both applications and in
the read-only HTML view.

- CGI: http://89.40.31.51/cgi-bin/pet40/petdisk-max/guestbook.cgi
- Connection guide: http://89.40.31.51/pet40/petdisk-max/
- HTML guestbook: http://89.40.31.51/cgi-bin/web/guestbook.cgi

Download and extract the complete Windows PET Guestbook ZIP, which includes the VICE PETdisk MAX beta 2 runtime and all its DLLs, ROMs, data and licenses. Run the included launcher. The standalone CFG and launcher from the guide also work with an existing beta 2 runtime.
These map Guestbook to device 8 and preserve Santa on 9, conference on 10 and
pilot on 11. Both 8 and 9 are explicitly write-enabled in the launcher. The
existing file service is swapped out of unit 8, not removed from the server.
The original configurations are unchanged.

    LOAD"GUESTBOOK",8
    RUN

The cursor menu lists eight greetings per page. View a full greeting with
Return; A opens the sign form, N/P page, R reload, Q quit. The native form uses
a bounded GET character editor (not BASIC INPUT delimiters), three fields,
RETURN, DEL and left-arrow cancel. The user confirms with Y. The form serializes
only the validated nickname and two greeting lines (24 characters each), the
page and a server-generated nonce.

The PET sends a sequential file create with OPEN/PRINT#/CLOSE to PETGUEST.SEQ.
The Perl CGI accepts only a bounded PUT CREATE. It normalizes PETSCII uppercase
and validates through the same Guestbook::mutate operation as the X16. The
nonce/digest guard makes exact retries idempotent. The receipt PRG checks
a short nonce prefix against the database; ambiguous prefixes fail closed.
GET, append, malformed and conflicting writes cannot create extra greetings.

The module's automated tests use disposable SQLite fixtures. The optional
`tools/test-pet-guestbook-rom.py` test drives a firmware-backed VICE via
Xvfb and checks HTTP requests, persisted data and the actual receipt screen:

    xvfb-run -a python3 tools/test-pet-guestbook-rom.py --vice-root /path/to/vice --evidence /tmp/guestbook-proof

The test successfully entered PET VISITOR, MERRY CHRISTMAS, HELLO FROM PET,
performed one PUT, and fetched the receipt. Do not use the live database for
mutation testing. Physical writes are still unverified.
