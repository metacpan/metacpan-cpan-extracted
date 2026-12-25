## New tests

All new tests must preserve the load order that prevents the segfault described in
[Git::Raw issue 231](https://github.com/jacquesg/p5-Git-Raw/issues/231).
Load `CPAN::InGit` before `Git::Raw`, any `Git::Raw::*` module, or any helper
that loads them. Its `BEGIN` block loads `Net::SSLeay` first when available.

If a test must run without loading `CPAN::InGit`, use the same workaround
before any direct or indirect Git::Raw import.

```perl
BEGIN { eval { require Net::SSLeay } }
use Git::Raw;
```
