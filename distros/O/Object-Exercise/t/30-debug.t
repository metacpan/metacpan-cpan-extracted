########################################################################
# break and debug set $DB::single, which stops the debugger: break
# before every call, debug after a call that died.  Outside the
# debugger the variable only holds the value.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

my @casez
= (
    {
        name    => 'break: set before the call'
      , plan    => [ 'break', [ [ 'fine' ] ] ]
      , expect  => 1
    }
  , {
        name    => 'debug: set after a call that died'
      , plan    => [ 'debug', [ [ 'boom' ], undef ] ]
      , expect  => 1
    }
  , {
        name    => 'debug: not set after a call that worked'
      , plan    => [ 'debug', [ [ 'fine' ] ] ]
      , expect  => 0
    }
);

for my $case ( @casez )
{
    my ( $name, $plan, $expect ) = $case->@{ qw( name plan expect ) };

    local $DB::single   = 0;

    plan_lines Exercise::Toy->new, $plan->@*;

    is 0 + $DB::single, $expect, $name;
}

done_testing;
