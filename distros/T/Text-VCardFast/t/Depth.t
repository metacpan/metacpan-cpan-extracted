use strict;
use warnings;

use Test::More;
use Text::VCardFast;

# Text::VCardFast's C parser recurses once per BEGIN, so nesting is capped:
# past the cap parsing dies with an ordinary error that eval can catch,
# instead of running the process out of stack.

sub nested {
  my ($depth, %opt) = @_;
  my $nl = $opt{nl} // "\n";
  my $pre = $opt{prefix} // '';
  return join('', map { "${pre}BEGIN:X$nl" } 1..$depth)
       . "P:v$nl"
       . join('', map { "END:X$nl" } 1..$depth);
}

my $default = $Text::VCardFast::MAX_DEPTH;
is($Text::VCardFast::HARD_MAX_DEPTH, 1000, 'HARD_MAX_DEPTH');
is($default, 64, 'default MAX_DEPTH');

for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
  my $parse = Text::VCardFast->can($impl);

  my $ok = eval { $parse->(nested($default)) };
  ok($ok, "$impl: $default deep parses") or diag $@;

  my $deepest = $ok;
  $deepest = $deepest->{objects}[0] for 1..$default;
  is($deepest->{properties}{p}[0]{value}, 'v', "$impl: innermost property kept");

  ok(!eval { $parse->(nested($default + 1)); 1 }, "$impl: one deeper fails");
  like($@, qr/nested too deep/i, "$impl: error says why");

  ok(eval { $parse->(nested(3), max_depth => 3); 1 }, "$impl: max_depth 3 allows 3")
    or diag $@;
  ok(!eval { $parse->(nested(4), max_depth => 3); 1 }, "$impl: max_depth 3 refuses 4");
  like($@, qr/nested too deep/i, "$impl: error with max_depth");

  ok(eval { $parse->(nested(200), max_depth => 200); 1 }, "$impl: max_depth can be raised")
    or diag $@;

  # asking for more than the hard limit gets the hard limit, not a crash
  my $hard = $Text::VCardFast::HARD_MAX_DEPTH;
  ok(eval { $parse->(nested($hard), max_depth => 1e9); 1 }, "$impl: hard limit itself is fine")
    or diag $@;
  ok(!eval { $parse->(nested(100_000), max_depth => 1e9); 1 }, "$impl: huge max_depth is clamped");
  like($@, qr/nested too deep/i, "$impl: clamped error says why");

  # siblings do not add up: depth is nesting, not count
  my $siblings = "BEGIN:VCALENDAR\n" . ("BEGIN:VEVENT\nEND:VEVENT\n" x 1000) . "END:VCALENDAR\n";
  ok(eval { $parse->($siblings); 1 }, "$impl: many siblings are fine") or diag $@;
}

# Odd max_depth values mean the same to both parsers: 0, negative or not
# a number gives the default, a fraction is truncated, and anything over
# the hard limit (even past what a C int holds) is clamped to it.
{
  my %cases = (
    0        => $default,
    -5       => $default,
    'abc'    => $default,
    1.5      => 1,
    2**31    => 1000,
    2**32+3  => 1000,
    1e9      => 1000,
  );
  for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
    my $parse = Text::VCardFast->can($impl);
    for my $md (sort keys %cases) {
      my $want = $cases{$md};
      local $SIG{__WARN__} = sub { fail("$impl: max_depth $md warns: @_") };
      ok(eval { $parse->(nested($want), max_depth => $md); 1 }, "$impl: max_depth $md allows $want")
        or diag $@;
      ok(!eval { $parse->(nested($want + 1), max_depth => $md); 1 }, "$impl: max_depth $md refuses " . ($want + 1));
    }
  }
  # a bad default is no default
  for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
    local $Text::VCardFast::MAX_DEPTH = 0;
    ok(eval { Text::VCardFast->can($impl)->(nested(3)); 1 }, "$impl: MAX_DEPTH 0 still parses") or diag $@;
  }
  for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
    local $Text::VCardFast::MAX_DEPTH = 200;
    ok(eval { Text::VCardFast->can($impl)->(nested(200), max_depth => 0); 1 }, "$impl: max_depth 0 means MAX_DEPTH") or diag $@;
  }
}

# Hostile forms that once got past a line-based pre-scan in callers: every
# one must now be refused by the parser itself, not crash the process.
my %hostile = (
  plain         => nested(100_000),
  tab_indented  => "BEGIN:VCALENDAR\n" . ("\n\tBEGIN:X\n" x 100_000),
  space_lines   => "BEGIN:VCALENDAR\n" . ("\n  BEGIN:X\n" x 100_000),
  folded_key    => "BEGIN:VCALENDAR\n" . ("BEG\n IN:X\n" x 100_000),
  grouped       => "BEGIN:VCALENDAR\n" . ("g.BEGIN:X\n" x 100_000),
  cr_only       => nested(100_000, nl => "\r"),
  crlf          => nested(100_000, nl => "\r\n"),
);
for my $name (sort keys %hostile) {
  ok(!eval { Text::VCardFast::vcard2hash($hostile{$name}); 1 }, "$name: refused");
  # g.BEGIN is refused outright, before nesting counts
  my $why = $name eq 'grouped' ? qr/group on BEGIN/i : qr/nested too deep/i;
  like($@, $why, "$name: refused for the right reason");
}

done_testing;
