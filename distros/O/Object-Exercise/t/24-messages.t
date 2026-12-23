########################################################################
# the test name: the method name by default, the message when one is
# given, and the error appended when the call died.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

my @casez
= (
    {
        name    => 'no message: the method name'
      , entry   => [ [ 'fine' ], [ 1 ] ]
      , expect  => [ 'ok fine' ]
    }
  , {
        name    => 'a message: used as given'
      , entry   => [ [ 'fine' ], [ 1 ], 'the toy is fine' ]
      , expect  => [ 'ok the toy is fine' ]
    }
  , {
        name    => 'died, no message: the error after the method name'
      , entry   => [ [ 'boom' ], [ 1 ] ]
      , expect  => [ 'not ok boom (boom!)' ]
    }
  , {
        name    => 'died, a message: the error after the message'
      , entry   => [ [ 'boom' ], [ 1 ], 'blows up' ]
      , expect  => [ 'not ok blows up (boom!)' ]
    }
);

for my $case ( @casez )
{
    my ( $name, $entry, $expect ) = $case->@{ qw( name entry expect ) };

    my @okz
    = grep
    {
        m{ \A (?: not [ ] )? ok [ ] }x
    }
    plan_lines Exercise::Toy->new, $entry;

    is \@okz, $expect, $name;
}

done_testing;
