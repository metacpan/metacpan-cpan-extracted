package TestNoRepo;
use strict;
use warnings;

# k402: the cheap start for a fake agent or hook written in perl that opens no
# repository. Loading TestSandbox compiles App::karr::Git, about a second per
# perl start; a script that needs none of it takes this instead:
#
#     PERL5OPT=-MTestNoRepo '$^X' agent.pl
#
# The k369 guard is replaced, not dropped: this process cannot open a
# repository at all. App::karr::Git and Git::Native count as loaded, and every
# method on them dies. The perls it starts inherit the same PERL5OPT, so they
# cannot either. A script that reads or moves a card keeps the inherited
# PERL5OPT (the guard); never start one with an empty `PERL5OPT=`.

BEGIN {
    $INC{$_} = __FILE__ for 'App/karr/Git.pm', 'Git/Native.pm';
}

sub _refuse {
    my ($what) = @_;
    die "TestNoRepo (k402): $what in a process started with -MTestNoRepo, which "
      . "may not open a repository. Start this script with the inherited "
      . "PERL5OPT (-MTestSandbox) instead.\n";
}

{
    package App::karr::Git;
    our $AUTOLOAD;
    sub AUTOLOAD { TestNoRepo::_refuse("$AUTOLOAD called") }
    sub import   { }
    sub unimport { }
    sub DESTROY  { }
}

{
    package Git::Native;
    our $AUTOLOAD;
    sub AUTOLOAD { TestNoRepo::_refuse("$AUTOLOAD called") }
    sub import   { }
    sub unimport { }
    sub DESTROY  { }
}

1;
