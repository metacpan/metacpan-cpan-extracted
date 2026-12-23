########################################################################
# local flags: a flag inside an entry applies to that entry only; an
# entry of nothing but flags is reported as bogus.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

my $entry   = [ [ 'fine' ], [ 1 ] ];
my $local   = [ verbose => [ 'fine' ], [ 1 ] ];
my $clean   = qr{ \A note [ ] Clean: [ ] 'fine' }x;

my @casez
= (
    {
        name    => 'local verbose: its entry is reported clean'
      , plan    => [ $local ]
      , match   => $clean
      , count   => 1
    }
  , {
        name    => 'local verbose: the next entry is not'
      , plan    => [ $local, $entry ]
      , match   => $clean
      , count   => 1
    }
  , {
        name    => 'local noverbose: overrides the plan flag for its entry'
      , plan    => [ 'verbose', [ noverbose => [ 'fine' ], [ 1 ] ], $entry ]
      , match   => $clean
      , count   => 1
    }
  , {
        name    => 'an entry of flags only: one bogus test diag'
      , plan    => [ $entry, [ 'verbose' ] ]
      , match   => qr{ \A diag [ ] Bogus [ ] test: [ ] contains [ ] only }x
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

done_testing;
