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

# is_utf8 is not an option: whether the output is characters follows the
# input, as in the pure-Perl parser.  Passed with bytes, it would have
# flagged them as UTF-8, whatever they held.
for my $impl (qw(vcard2hash_c vcard2hash_pp)) {
  my $bytes = "BEGIN:VCARD\nFN:caf\xe9\nEND:VCARD\n";    # Latin-1, not UTF-8
  my $fn = Text::VCardFast->can($impl)->($bytes, is_utf8 => 1)->{objects}[0]{properties}{fn}[0]{value};
  ok(!utf8::is_utf8($fn), "$impl: bytes in, bytes out, whatever is_utf8 says");
  is($fn, "caf\xe9", "$impl: value as given");

  my $chars = "BEGIN:VCARD\nFN:caf\x{e9}\nEND:VCARD\n";
  utf8::upgrade($chars);
  $fn = Text::VCardFast->can($impl)->($chars, is_utf8 => 0)->{objects}[0]{properties}{fn}[0]{value};
  is($fn, "caf\x{e9}", "$impl: characters in, characters out, whatever is_utf8 says");
}

done_testing;
