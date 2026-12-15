use strict;
use warnings;

use Test::More;
use Time::HiRes qw(sleep);

use Benchmark::Timer;

# Short trials set off the clock resolution warning, which t/05_measure_trim.t tests
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Trials of / };

#-----------------------------------------------------------------------------------------------------------------------

{
  my $t = Benchmark::Timer->new;
  isa_ok($t, 'Benchmark::Timer');
  is($t->reset, $t, 'reset() returns the timer');

  $t->start('tag');
  sleep 0.01;
  my $elapsed = $t->stop;

  cmp_ok($elapsed, '>=', 0.005, 'stop() returns the elapsed seconds');
  is($t->result('tag'), $elapsed, 'result() of one trial');

  my @results = $t->results;
  is_deeply(\@results, ['tag', $elapsed], 'results() in list context');
  is_deeply(scalar $t->results, \@results, 'results() in scalar context');

  is_deeply([$t->data('tag')], [$elapsed], 'data($tag) in list context');
  is_deeply(scalar $t->data('tag'), [$elapsed], 'data($tag) in scalar context');
  is_deeply([$t->data], ['tag', [$elapsed]], 'data() in list context');
  is_deeply(scalar $t->data, ['tag', [$elapsed]], 'data() in scalar context');
}

#-----------------------------------------------------------------------------------------------------------------------

# A tag of "0" is a tag like any other
{
  my $t = Benchmark::Timer->new;
  $t->start('0');
  $t->start('a');
  $t->stop('a');
  $t->stop('0');

  my @tags = grep { !ref } $t->data;
  is_deeply([\@tags, scalar @{$t->data('0')}], [['0', 'a'], 1], 'Tag 0');
}

done_testing();
