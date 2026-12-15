use strict;
use warnings;

use Test::More;

use Benchmark::Timer;

# Empty trials set off the clock resolution warning, which t/05_measure_trim.t tests
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Trials of / };

#-----------------------------------------------------------------------------------------------------------------------

{
  my $t = Benchmark::Timer->new;

  $t->start('tag1');
  $t->stop;
  like($t->report, qr/^1 trial of tag1 \(.* total\)\n$/, 'Report of one trial');

  $t->start('tag1');
  $t->stop;
  like($t->report, qr/^2 trials of tag1 \(.* total\), .*\/trial\n$/, 'Report of two trials');

  $t->start('tag2');
  $t->stop;
  like($t->report, qr/^1 trial of tag2 \(.* total\)\n$/, 'report() defaults to the last tag');

  like(scalar $t->reports, qr/^2 trials of tag1 \(.* total\), .*\/trial\n1 trial of tag2 \(.* total\)\n$/,
       'reports() in scalar context, in tag order');

  my @reports = $t->reports;
  is_deeply([@reports[0, 2]], ['tag1', 'tag2'], 'reports() in list context, in tag order');
  like($reports[1], qr/^2 trials of tag1 /, 'reports() in list context, first report');
  like($reports[3], qr/^1 trial of tag2 /, 'reports() in list context, second report');
}

#-----------------------------------------------------------------------------------------------------------------------

# A tag with no finished trials keeps its place in the list of reports and results, so that the tags and values still
# pair up
{
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, shift };

  my $t = Benchmark::Timer->new(skip => 1);
  $t->start('skipped');
  $t->stop('skipped');
  $t->start('done');
  $t->stop('done');
  $t->start('done');
  $t->stop('done');

  my %reports = $t->reports;
  ok(exists $reports{'skipped'} && !defined $reports{'skipped'}, 'Reports of a tag with no finished trials');
  like($reports{'done'}, qr/^1 trial of done /, 'Reports of the next tag');

  my %results = $t->results;
  ok(exists $results{'skipped'} && !defined $results{'skipped'} && defined $results{'done'},
     'Results of a tag with no finished trials');

  like(scalar $t->reports, qr/^1 trial of done [^\n]*\n$/, 'Scalar reports skip a tag with no finished trials');
  is(scalar(grep { /uninitialized/ } @warnings), 0, 'No uninitialized warnings');
}

done_testing();
