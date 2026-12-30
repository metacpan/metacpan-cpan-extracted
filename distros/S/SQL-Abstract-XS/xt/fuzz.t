use strict;
use warnings;

# Random statements, many of them broken on purpose. Whatever comes in, the generator returns a statement with as
# many placeholders as values, or dies with a message, and it does the same thing every time. The random numbers
# are our own (xt/lib/SQLAXSFuzz.pm), so this tests the same statements everywhere.
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use SQLAXSFuzz;
use SQL::Abstract::XS;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my @sets = (
  [],
  [array_datatypes => 1, name_sep   => '.',        quote_char  => '"'],
  [name_sep => '.',      quote_char => ['[', ']'], escape_char => '\\', case => 'lower', logic => 'and', cmp => 'like'],
  [name_sep => '.',      quote_char => '"',        dialect     => 'SQLite'],
);

for my $seed (1 .. 8) {
  my $fuzz   = SQLAXSFuzz->new($seed);
  my @set    = @{$sets[$seed % @sets]};
  my $sql    = SQL::Abstract::XS->new(@set);
  my $quoted = grep { $_ eq '"' } @set;
  my ($generated, $rejected, @failed) = (0, 0);
  for (1 .. 1500) {
    my $code   = $fuzz->call;
    my @first  = eval "\$sql->$code";
    my $error  = $@;
    my @second = eval "\$sql->$code";
    my $again  = $@;
    die "$code: $error" if $error =~ /^syntax error|^Global symbol|^Bareword/;

    # An error is one line that says what is wrong, and where the call was
    if ($error) {
      $rejected++;
      my $place = qr/ at \(eval \d+\) line \d+\.\n\z/;
      push @failed, "$code: $error"
        unless $error =~ /^[^\n]{10,300}$place/ && $error =~ s/$place//r eq $again =~ s/$place//r;
      next;
    }
    $generated++;
    my $same = ref $first[0] || ($first[0] // '') eq ($second[0] // '');
    push @failed, "$code: $first[0]" unless !$again && @first == @second && $same;

    # Question marks in names are not placeholders, and only names in double quotes can be told apart here
    next if $code =~ /^values/ || !$quoted;
    my $placeholders = () = $first[0] =~ s/"[^"]*"//gr =~ /\?/g;
    push @failed, "$code: $first[0] ($placeholders placeholders)" unless $placeholders == $#first;
  }
  is_deeply \@failed, [], "seed $seed: every statement is right or rejected";
  ok $generated > 300, "seed $seed: statements were generated ($generated)";
  ok $rejected > 300,  "seed $seed: statements were rejected ($rejected)";
}

is_deeply \@warnings, [], 'no warnings' or diag explain [map { substr $_, 0, 300 } @warnings[0 .. 3]];

done_testing;
