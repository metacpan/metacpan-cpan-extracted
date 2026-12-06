use strict;
use warnings;

use Test::More;
use Text::VCardFast;

# How input is read before and around the grammar, by both parsers.

for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
  my $parse = Text::VCardFast->can($impl);

  # The C parser reads a C string: a NUL used to end the input there,
  # silently dropping whatever came after it.  NULs are dropped instead.
  my $hash = $parse->("BEGIN:VCARD\r\nFN:a\0b\r\nEND:VCARD\r\n");
  is($hash->{objects}[0]{properties}{fn}[0]{value}, 'ab', "$impl: NUL in a value is dropped");

  $hash = $parse->("BEGIN:VCARD\r\nFN:a\r\nEND:VCARD\r\n\0BEGIN:VCARD\r\nFN:b\r\nEND:VCARD\r\n");
  is(scalar @{$hash->{objects}}, 2, "$impl: nothing after a NUL is lost");

  # BEGIN and END are literal lines: a group on one is refused
  for my $in ("g.BEGIN:VCARD\nEND:VCARD\n",
              "BEGIN:VCARD\ng.END:VCARD\n",
              "BEGIN:VCARD\ng.BEGIN:X\nEND:X\nEND:VCARD\n") {
    ok(!eval { $parse->($in); 1 }, "$impl: group on BEGIN/END refused");
    like($@, qr/group on BEGIN or END/i, "$impl: error says why");
  }
}

# With character input, a non-ASCII property or parameter name is a
# character string key, as in the name it carries
for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
  my $in = "BEGIN:VCARD\nX-CAF\x{c9};PAR\x{c9}=1:v\nEND:VCARD\n";
  utf8::upgrade($in);
  my $props = Text::VCardFast->can($impl)->($in)->{objects}[0]{properties};
  my ($item) = map { @$_ } values %$props;
  ok($props->{$item->{name}}, "$impl: property found by its name");
  ok($props->{"x-caf\x{c9}"}, "$impl: property found by the name in the input");
  is_deeply([keys %{$item->{params}}], ["par\x{c9}"], "$impl: parameter name is characters");
}

done_testing;
