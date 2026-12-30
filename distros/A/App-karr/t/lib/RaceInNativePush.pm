package RaceInNativePush;
use strict;
use warnings;

# Loaded with -MRaceInNativePush into one karr process: the first libgit2
# board push it makes (Git::Native::Remote::push with a refs/karr/ refspec)
# runs the shell command in KARR_TEST_RACE first -- typically a karr command
# in a second clone -- and only then connects. On the native guarded route
# that is after everything karr itself looked at before pushing, so the
# other clone's push lands in the last window there is: the one only the
# remote's own advertisement, read at push time, can see (k366).
#
# RaceBeforePush (t/lib) fires earlier, before App::karr::Git::push starts.

use Git::Native;
use TestShell;

my $orig = \&Git::Native::Remote::push;
my $fired;

{
    no warnings 'redefine';
    *Git::Native::Remote::push = sub {
        my ( $self, %args ) = @_;
        if ( !$fired && defined $ENV{KARR_TEST_RACE}
            && grep { m{refs/karr/} } @{ $args{refspecs} || [] } )
        {
            $fired = 1;
            TestShell::sh_system( $ENV{KARR_TEST_RACE} ) == 0
                or die "RaceInNativePush: the racing command failed\n";
        }
        goto &$orig;
    };
}

1;
