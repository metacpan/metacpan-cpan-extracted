package TestEnv;
use strict;
use warnings;

# k288: a test process must not inherit the developer's own KARR_CLAIM --
# every command that takes --claim defaults to it (ADR 0005), the skill has
# every agent export it first thing, and a suite that only passes under an
# unset KARR_CLAIM fails for exactly the people it tells to set one. Deleting
# it here, at load time, covers both a dispatched in-process command object
# and a spawned bin/karr child, since both read it from this same %ENV. A
# test that wants KARR_CLAIM sets it itself, after loading this module
# (typically `local $ENV{KARR_CLAIM} = '...'` inside one subtest).
delete $ENV{KARR_CLAIM};

# k328: on MSWin32 the sh-style setup commands of the test files go to Git's
# sh instead of cmd.exe. A no-op everywhere else.
use TestShell;

# k370: every test that loads this helper (TestGit and TestKarr do) also loads
# the sandbox guard, in this process and, through PERL5OPT and PERL5LIB, in
# every perl it starts: no karr run of a test may open the repository the test
# run started in, however it is started. @INC is made absolute first, as
# TestKarr does (k336), so loading App::karr::Git here cannot pin a relative
# `lib` that a later chdir would resolve against another repository.
BEGIN {
    require File::Spec;
    @INC = map {
        ref $_ || File::Spec->file_name_is_absolute($_) ? $_ : File::Spec->rel2abs($_)
    } @INC;
}
use TestSandbox;

1;
