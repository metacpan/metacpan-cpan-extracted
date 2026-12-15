use strict;
use warnings;

use Test::More;

use Benchmark::Timer;

#-----------------------------------------------------------------------------------------------------------------------

# A short description of a value, for test names
sub describe
{
  my $value = shift;

  return defined $value ? "'$value'" : 'undef';
}

#-----------------------------------------------------------------------------------------------------------------------

eval { Benchmark::Timer->new->stop };
like($@, qr/must call/, 'stop() before start()');

eval
{
  my $t = Benchmark::Timer->new;
  $t->start('tag');
  $t->stop;
  $t->stop;
};
like($@, qr/out of sync/, 'More stops than starts');

foreach my $bad (undef, '', 'foo', -1, 1.5)
{
  eval { Benchmark::Timer->new(skip => $bad) };
  like($@, qr/argument skip/, 'Bad skip ' . describe($bad));
}

foreach my $bad (undef, '', 'foo', -1, 1.5)
{
  eval { Benchmark::Timer->new(minimum => $bad) };
  like($@, qr/argument minimum/, 'Bad minimum ' . describe($bad));
}

eval { Benchmark::Timer->new(skip => 2, minimum => 1) };
is($@, '', 'Minimum smaller than skip');

#-----------------------------------------------------------------------------------------------------------------------

# Bad or unpaired confidence and error arguments are fatal, rather than leaving need_more_samples() asking for samples
# forever

foreach my $bad (undef, '', '.', 'x', 0, 100, 150)
{
  foreach my $name ('confidence', 'error')
  {
    my @warnings;
    local $SIG{'__WARN__'} = sub { push @warnings, @_ };

    eval { Benchmark::Timer->new(confidence => 95, error => 2, $name => $bad) };
    like($@, qr/argument $name/, "Bad $name " . describe($bad));
    is("@warnings", '', "No warning for bad $name " . describe($bad));
  }
}

# Confidence and error without Statistics::Distributions croak, rather than failing later
{
  local @INC = (sub { die "Hidden for the test\n" if $_[1] eq 'Statistics/Distributions.pm'; return }, @INC);
  local %INC = %INC;
  delete $INC{'Statistics/Distributions.pm'};

  eval { Benchmark::Timer->new(confidence => 95, error => 2) };
  like($@, qr/need the Statistics::Distributions module/, 'Confidence and error without Statistics::Distributions');
}

eval { Benchmark::Timer->new(confidence => 95) };
like($@, qr/both confidence and error/, 'Confidence without error');

eval
{
  my $t = Benchmark::Timer->new;
  $t->start('tag');
  $t->stop('tag');
  $t->need_more_samples('tag');
};
like($@, qr/must set the confidence and error/, 'need_more_samples() without confidence and error');

#-----------------------------------------------------------------------------------------------------------------------

{
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, shift };

  Benchmark::Timer->new('__this_is_not_a_valid_argument__' => undef);
  like($warnings[0], qr/skipping unknown/, 'Unknown argument');
}

done_testing();
