########################################################################
# what the harness prints: counter, benchmark, the error of a call,
# the return of an unexpected success.  Each case counts the lines
# matching one pattern.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

my $entry   = [ [ 'pair' ], [ 1, 2 ] ];
my $step    = qr{ \A note [ ] Instruction: [ ] ([0-9]+) \z }x;
my $timing  = qr{ \A note [ ] Benchmark: [ ] [0-9.]+ [ ] sec \t pair }x;

my @casez
= (
    {
        name    => 'counter: one instruction note per call'
      , plan    => [ 'counter', $entry, $entry ]
      , match   => $step
      , count   => 2
    }
  , {
        name    => 'no counter: no instruction note'
      , plan    => [ $entry ]
      , match   => $step
      , count   => 0
    }
  , {
        name    => 'benchmark: one timing note per call'
      , plan    => [ 'benchmark', $entry, $entry ]
      , match   => $timing
      , count   => 2
    }
  , {
        name    => 'nobenchmark: turns the timing off'
      , plan    => [ 'benchmark', $entry, 'nobenchmark', $entry ]
      , match   => $timing
      , count   => 1
    }
  , {
        name    => 'an unexpected error: one error diag'
      , plan    => [ [ [ 'boom' ], [ 1 ] ] ]
      , match   => qr{ \A diag [ ] Error: [ ] 'boom' }x
      , count   => 1
    }
  , {
        name    => 'an error expected by undef: one error note'
      , plan    => [ [ [ 'boom' ], undef ] ]
      , match   => qr{ \A note [ ] Error: [ ] 'boom' }x
      , count   => 1
    }
  , {
        name    => 'an error expected by undef: no error diag'
      , plan    => [ [ [ 'boom' ], undef ] ]
      , match   => qr{ \A diag [ ] Error: }x
      , count   => 0
    }
  , {
        name    => 'an error expected by { error }: one error note'
      , plan    => [ [ [ 'boom' ], { error => 'boom!' } ] ]
      , match   => qr{ \A note [ ] Error: [ ] 'boom' }x
      , count   => 1
    }
  , {
        name    => 'an error expected by { error }: no error diag'
      , plan    => [ [ [ 'boom' ], { error => 'boom!' } ] ]
      , match   => qr{ \A diag [ ] Error: }x
      , count   => 0
    }
  , {
        name    => 'a run-only call that died: one error diag'
      , plan    => [ [ [ 'boom' ] ] ]
      , match   => qr{ \A diag [ ] Error: [ ] 'boom' }x
      , count   => 1
    }
  , {
        name    => 'an unexpected success: its return in a diag'
      , plan    => [ [ [ 'fine' ], undef ] ]
      , match   => qr{ \A diag [ ] Return [ ] value: }x
      , count   => 1
    }
);

for my $case ( @casez )
{
    my ( $name, $plan, $match, $count )
    = $case->@{ qw( name plan match count ) };

    my @linez   = plan_lines Exercise::Toy->new, $plan->@*;

    is scalar( grep { $_ =~ $match } @linez ), $count, $name;
}

my @stepz
= map
{
    m{ $step }x
    ? $1
    : ()
}
plan_lines Exercise::Toy->new, 'counter', $entry, $entry;

is $stepz[1] - $stepz[0], 1, 'counter: consecutive calls count by one';

done_testing;
