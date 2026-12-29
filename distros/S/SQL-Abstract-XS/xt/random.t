use strict;
use warnings;
use Test::More;

# Random statements, compared with SQL::Abstract::Pg. Every seed runs in a process of its own with a cap on memory
# and time (xt/guard.sh), so a crash or a runaway is a failed test and nothing worse. Repeat a failure with
#
#   perl -Mblib xt/random.t <seed> <statements>
#
# and run more or other seeds with TEST_SEEDS="100 101 102" and TEST_STATEMENTS=20000.
#
# Circular data must never be generated here: SQL::Abstract follows it until memory runs out.
plan skip_all => 'SQL::Abstract::Pg required' unless eval 'use SQL::Abstract::Pg; 1';

use FindBin;
use lib "$FindBin::Bin/lib";
use SQLAXSFuzz;
use SQL::Abstract::XS;

my @sets = (
  [array_datatypes => 1, name_sep => '.', quote_char => '"'],
  [name_sep => '.', quote_char => '"'],
  [],
  [array_datatypes => 1,   name_sep   => '.',        quote_char  => '`', case => 'lower'],
  [name_sep        => '.', quote_char => ['[', ']'], escape_char => '\\'],
  [name_sep        => '.', quote_char => '"',        logic       => 'and', cmp      => 'like', sqltrue => 'TRUE'],
  [array_datatypes => 1,   name_sep   => '.',        quote_char  => '"',   bindtype => 'columns'],
  [name_sep        => '.', case       => 'lower',    cmp         => '!=',  sqlfalse => 'FALSE'],
);

if (@ARGV) { child(@ARGV) }
else {
  my $statements = $ENV{TEST_STATEMENTS} || 5000;
  for my $seed (split ' ', $ENV{TEST_SEEDS} || join(' ', 1 .. 16)) {
    my @cmd    = ("$FindBin::Bin/guard.sh", 1_000_000, 300, $^X, (map {"-I$_"} @INC), $0, $seed, $statements);
    my $output = do { open my $pipe, '-|', @cmd or die "guard.sh: $!"; local $/; <$pipe> };
    like $output, qr/^different: 0$/m,   "seed $seed: nothing different";
    like $output, qr/^exit status: 0$/m, "seed $seed: no crash" or diag $output;
    note $output;
  }
  done_testing;
}

sub child {
  my ($seed, $statements) = @_;
  my $fuzz = SQLAXSFuzz->new($seed);
  my $set  = $sets[$seed % @sets];
  my ($pg, $xs) = (SQL::Abstract::Pg->new(@$set, array_datatypes => 1), SQL::Abstract::XS->new(@$set));
  local $SIG{__WARN__} = sub { };
  require Data::Dumper;
  no warnings 'once';
  local $Data::Dumper::Sortkeys = 1;
  $| = 1;

  my (%count, %strict) = map { $_ => 0 } qw(identical rejected strict fixed different);
  for (1 .. $statements) {
    my $code  = $fuzz->call;
    my $list  = $fuzz->rand < .9;
    my @want  = eval($list ? "\$pg->$code" : "scalar \$pg->$code");
    my $error = $@;
    die "$code: $error" if $error =~ /^syntax error|^Global symbol|^Bareword/;
    my @got = eval($list ? "\$xs->$code" : "scalar \$xs->$code");

    # Stricter is fine, different is not
    if (my $strict = $@) {
      $count{$error ? 'rejected' : 'strict'}++;
      $strict{$strict =~ s/ at \(eval.*//sr =~ s/["'].*["']/.../r}++ unless $error;
      next;
    }

    # SQL::Abstract 2.000004 binds {-json => ...} in values before SQL::Abstract::Pg 1.01 gets to see it, so
    # {-json => ...} and {json => ...} are the same bind value here
    for (@got, @want) {
      my $value = ref $_ eq 'ARRAY' && @$_ == 2 ? $_->[1] : $_;
      $_ = {json => $value->{-json}} if ref $value eq 'HASH' && keys %$value == 1 && exists $value->{-json};
    }
    if (!$error && Data::Dumper::Dumper(\@got) eq Data::Dumper::Dumper(\@want)) { $count{identical}++; next }

    # SQL::Abstract::Pg loses bind values of literal SQL in these two places
    if (!$error && $got[0] eq $want[0] && @got > @want && $code =~ /order_by => \\\[|returning => \\\[/) {
      $count{identical}++;
      next;
    }

    # Keys that start with a non-ASCII character are always identifiers here, see "DIFFERENCES" in the documentation
    if ($code =~ /"\\x\{(?:263a|e9)\}"/) { $count{fixed}++; next }

    $count{different}++;
    print "DIFFERENT: $code\n  SQL::Abstract::XS: ", join(' | ', map { substr $_ // 'undef', 0, 200 } @got),
      "\n  SQL::Abstract::Pg: ", ($error || join(' | ', map { substr $_ // 'undef', 0, 200 } @want)), "\n";
  }
  print "seed $seed (@{[map { ref $_ ? qq{[@$_]} : $_ } @$set]})\n";
  print "$_: $count{$_}\n"   for sort keys %count;
  print "  $strict{$_} $_\n" for sort { $strict{$b} <=> $strict{$a} } keys %strict;
}
