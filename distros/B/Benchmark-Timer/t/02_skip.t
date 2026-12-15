use strict;
use warnings;

use Test::More;

use Benchmark::Timer;

# Empty trials set off the clock resolution warning, which t/05_measure_trim.t tests
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Trials of / };

#-----------------------------------------------------------------------------------------------------------------------

# Run 10 empty trials with the given skip, and return how many were recorded
sub recorded
{
  my %args = @_;

  my $t = Benchmark::Timer->new(%args);

  foreach (1 .. 10)
  {
    $t->start('tag');
    $t->stop('tag');
  }

  return scalar @{$t->data('tag')};
}

#-----------------------------------------------------------------------------------------------------------------------

is(recorded(), 10, 'No skip');
is(recorded(skip => 0), 10, 'Skip 0');
is(recorded(skip => 1), 9, 'Skip 1');
is(recorded(skip => 9), 1, 'Skip all but one');
is(recorded(skip => 10), 0, 'Skip all');
is(recorded(skip => 11), 0, 'Skip more than all');

done_testing();
