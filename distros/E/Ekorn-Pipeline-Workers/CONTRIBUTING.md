# Contributing

Thank you for wanting to help. Ekorn-Pipeline-Workers welcomes **bug reports
and feature requests**, as issues on the repository MetaCPAN links to.
It doesn't accept pull requests.

## Why no pull requests

Ekorn-Pipeline-Workers is written by Iain Campbell, with Claude, as the
README's Acknowledgements say, and every change goes through the same
checks: tests across every Perl from 5.36 on, on Linux and on Windows,
and documentation written alongside the code.
Owning every line keeps the credit honest, and the code safe to depend
on: no one else's code can be merged in, by mistake or by design.

A good report helps more than a pull request would. Its reproduction
becomes the failing test that comes before the fix. If you have a fix in
mind, sketch it in the issue: it will be written into the code with
tests, and you'll be thanked by name in `Changes`.

## A good bug report

- The versions: Ekorn::Pipeline::Workers' and Ekorn::Pipeline's
  (`perl -MEkorn::Pipeline::Workers -E 'say Ekorn::Pipeline::Workers->VERSION'`),
  and Perl's, with the platform, as workers start differently on Windows.
- The smallest program that shows the problem, with the stages, the
  function the workers run, and the values given to them.
- What you expected, and what happened instead.

## A good feature request

- What you're trying to do, more than how: the values, the stages you
  would write, and where the current interface gets in the way.
- How you'd do it without a pipeline, if you know.

Some requests will be out of scope. The README says what
Ekorn-Pipeline-Workers is for, and saying no to a good idea that
doesn't fit keeps it simple to use. A request about stages in general
belongs in Ekorn-Pipeline.

## Security

Please don't report a vulnerability in a public issue. See
[SECURITY.md](SECURITY.md).

## What to expect

Ekorn-Pipeline-Workers is one person's project, kept up as time allows. Reports
are read, but a reply can take a while.
