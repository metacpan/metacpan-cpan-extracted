use strict;
use warnings;
use Test::More;

# A dialect changes how something is written, and nothing else: every statement of the corpus and random ones have to
# be the same as in the Pg dialect, with the same values or the same error, except for what is listed here. The Pg
# dialect itself is compared with SQL::Abstract::Pg in xt/differential.t and xt/random.t.
use FindBin;
use lib "$FindBin::Bin/lib";
use SQLAXSFuzz;
use Data::Dumper;
use SQL::Abstract::XS;

# From Pg to the dialect. What is written here cannot be part of a name, they are all quoted.
my %rewrite = (
  SQLite => sub {
    $_[0] =~ s/(?<! LIMIT \?) OFFSET \?/ LIMIT -1 OFFSET ?/;
    $_[0] =~ s/(?<! limit \?) offset \?/ limit -1 offset ?/;
  }
);

$SIG{__WARN__} = sub { };
local $Data::Dumper::Sortkeys = 1;
my $corpus = do "$FindBin::Bin/corpus.pl" or die $@ || $!;
my @corpus = map { $_->{code} } map { @{$_->[1]} } @{$corpus->{sections}};

for my $set (@{$corpus->{dialects}}, map { [@$_, bindtype => 'columns'] } @{$corpus->{dialects}}) {
  my %options = @$set;
  my $name    = join ', ', @$set;
  my $rewrite = $rewrite{$options{dialect}} or die "Nothing is known about $options{dialect}";
  my ($pg, $dialect) = (SQL::Abstract::XS->new(%options, dialect => 'Pg'), SQL::Abstract::XS->new(%options));

  my $fuzz = SQLAXSFuzz->new(23);
  my ($changed, @different) = (0);
  for my $code (@corpus, map { $fuzz->call } 1 .. 20_000) {
    my @want  = eval "\$pg->$code";
    my $error = $@ =~ s/ at \(eval \d+\) line \d+\.\n\z//r;
    my @got   = eval "\$dialect->$code";
    die "$code: $@" if $@ =~ /^syntax error|^Global symbol|^Bareword/;
    if (!$error && $code !~ /^values/) {
      my $before = $want[0];
      $rewrite->($want[0]);
      $changed++ if $want[0] ne $before;
    }
    push @different, $code if $error ne $@ =~ s/ at \(eval \d+\) line \d+\.\n\z//r || Dumper(\@got) ne Dumper(\@want);
  }
  is_deeply \@different, [], "$name: nothing else is different";
  cmp_ok $changed, '>', 100, "$name: dialect was used ($changed)";
}

done_testing;
