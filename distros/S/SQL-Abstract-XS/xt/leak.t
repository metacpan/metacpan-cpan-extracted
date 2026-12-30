use strict;
use warnings;
use Test::More;

# Memory does not grow, no matter how often statements are generated and rejected. Every statement of xt/corpus.pl
# with every set of options, a few hundred times.
use FindBin;
use SQL::Abstract::XS;

sub rss { (`ps -o rss= -p $$` // '') =~ /(\d+)/ ? $1 : undef }
plan skip_all => 'ps required' unless rss();

my $corpus     = do "$FindBin::Bin/corpus.pl" or die $@ || $!;
my @statements = map { eval "sub { \$_[0]->$_->{code} }" or die $@ } map { @{$_->[1]} } @{$corpus->{sections}};
my @sets       = (@{$corpus->{sets}}, @{$corpus->{dialects}});
my @objects    = map { SQL::Abstract::XS->new(@$_) } @sets;

sub round {
  for my $sql (@objects) {
    for my $statement (@statements) {
      my @list   = eval { $statement->($sql) };
      my $scalar = eval { $statement->($sql) };
    }
  }

  # Objects come and go too, and so do the ones that are never finished
  SQL::Abstract::XS->new(@$_) for @sets;
  eval { SQL::Abstract::XS->new(quote_char => '"', $_ => {}) } for qw(name_sep case cmp dialect bogus);
}

round() for 1 .. 10;
my $before = rss();
round() for 1 .. ($ENV{TEST_ROUNDS} || 150);
my $growth = rss() - $before;
cmp_ok $growth, '<', 1024, "memory did not grow ($growth KB)";

done_testing;
