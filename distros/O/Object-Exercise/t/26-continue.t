########################################################################
# continue and nocontinue: an unexpected error stops a nocontinue run
# and the later entries are not called; with continue they are.  A
# success or an expected error never stops the run.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

my $failing = [ [ 'boom' ], [ 1 ] ];
my $counted = [ [ 'count' ] ];

like dies { plan_lines Exercise::Toy->new, 'nocontinue', $failing },
qr{ \A Error [ ] during [ ] processing [ ] \(continue [ ] turned [ ] off\) }x,
'nocontinue: an unexpected error dies';

my $stopped = Exercise::Toy->new;

try
{
    plan_lines $stopped, 'nocontinue', $failing, $counted;
}
catch( $err )
{
    # the death itself is the test above; this one counts the calls
}

is $stopped->calls, 0, 'nocontinue: the entry after the error is not run';

my $carried = Exercise::Toy->new;

plan_lines $carried, 'continue', $failing, $counted;

is $carried->calls, 1, 'continue: the entry after the error is run';

my @livez
= (
    {
        name    => 'nocontinue: a run-only success does not die'
      , entry   => [ [ 'fine' ] ]
    }
  , {
        name    => 'nocontinue: a passing test does not die'
      , entry   => [ [ 'fine' ], [ 1 ] ]
    }
  , {
        name    => 'nocontinue: an expected error does not die'
      , entry   => [ [ 'boom' ], undef ]
    }
  , {
        name    => 'nocontinue: an error matching { error } does not die'
      , entry   => [ [ 'boom' ], { error => 'boom!' } ]
    }
  , {
        name    => 'nocontinue: an error failing { error } does not die'
      , entry   => [ [ 'boom' ], { error => 'bang' } ]
    }
);

for my $case ( @livez )
{
    my ( $name, $entry ) = $case->@{ qw( name entry ) };

    ok lives { plan_lines Exercise::Toy->new, 'nocontinue', $entry },
    $name;
}

done_testing;
