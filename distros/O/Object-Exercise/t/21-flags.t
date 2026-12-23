########################################################################
# flags in a plan: name, noname, name=value; a flag-shaped word that
# names no flag is an unknown option; any other string is a message.
# Each case counts the lines matching one pattern.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

my $entry   = [ [ 'fine' ], [ 1 ] ];
my $clean   = qr{ \A note [ ] Clean: [ ] 'fine' }x;
my $unknown = qr{ \A diag [ ] Unknown [ ] option: }x;

my @casez
= (
    {
        name    => 'verbose: the call is reported clean'
      , plan    => [ 'verbose', $entry ]
      , match   => $clean
      , count   => 1
    }
  , {
        name    => 'no flag: the call is not reported clean'
      , plan    => [ $entry ]
      , match   => $clean
      , count   => 0
    }
  , {
        name    => 'noverbose: turns verbose off'
      , plan    => [ 'verbose', 'noverbose', $entry ]
      , match   => $clean
      , count   => 0
    }
  , {
        name    => 'verbose=1: turns verbose on'
      , plan    => [ 'verbose=1', $entry ]
      , match   => $clean
      , count   => 1
    }
  , {
        name    => 'verbose=0: leaves verbose off'
      , plan    => [ 'verbose=0', $entry ]
      , match   => $clean
      , count   => 0
    }
  , {
        name    => 'a flag-shaped unknown word: one unknown option diag'
      , plan    => [ 'verbos', $entry ]
      , match   => qr{ \A diag [ ] Unknown [ ] option: [ ] 'verbos' \z }x
      , count   => 1
    }
  , {
        name    => 'a negated unknown word: one unknown option diag'
      , plan    => [ 'noverbos', $entry ]
      , match   => qr{ \A diag [ ] Unknown [ ] option: [ ] 'noverbos' \z }x
      , count   => 1
    }
  , {
        name    => 'a free-text string: printed as a note'
      , plan    => [ 'Checking the toy.', $entry ]
      , match   => qr{ \A note [ ] Checking [ ] the [ ] toy[.] \z }x
      , count   => 1
    }
  , {
        name    => 'a free-text string: not an unknown option'
      , plan    => [ 'Checking the toy.', $entry ]
      , match   => $unknown
      , count   => 0
    }
  , {
        name    => 'a message starting with a flag name: does not set it'
      , plan    => [ 'verbose output follows', $entry ]
      , match   => $clean
      , count   => 0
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
