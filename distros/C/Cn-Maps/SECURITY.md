# Security policy

## Reporting a vulnerability

Please report security issues privately, by email to dec986@gmail.com,
rather than by opening an issue on the GitHub tracker, which is public.

It helps if you can include the version of Cn::Maps, the version of Perl, the
platform, the version of Inkscape if a PDF is involved, and a short script that
shows the problem.

Cn::Maps is maintained by one person, unpaid, so there is no guaranteed
response time and no bounty. Reports are nevertheless taken seriously, and
you will be credited in `Changes` for anything that leads to a fix unless you
would rather not be.

## Which versions are supported

Only the most recent release on CPAN. Fixes are shipped as a new release
rather than as a patch to an older one.

## Scope

- **Text that escapes into the SVG.** Group names, notes, the title and the
  label of the undefined states are escaped before they are written. Text that
  nevertheless adds an element, an attribute or a script to the file is in
  scope.
- **Text that escapes into a command.** Inkscape is the only program that the
  module runs. It is started with the list form of `system` and gets the name
  of a temporary file, never a name from the caller. Any other command that an
  argument can start is in scope.

Out of scope:

- **The provenance note.** Every map names the calling script, the input files
  with their full paths, the user and the host. The documentation says so.
  Remove the note before publishing a map if those are private.
- **Paths the caller supplies.** `output_file` is written and `input_files` are
  read exactly as given. A program that builds either out of untrusted data has
  the problem itself.
- **Inkscape's own bugs.** Please report those to Inkscape.
