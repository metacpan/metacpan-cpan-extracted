#!/usr/bin/perl
# Hostile input: refused, never a crash.
use strict;
use warnings;
use Test::More;
use lib 'lib';
use Text::JSContact qw(vcard_to_jscontact);

my $n = 60000;
is(vcard_to_jscontact(("BEGIN:VCARD\r\n" x $n) . ("END:VCARD\r\n" x $n)), undef,
   'vCards nested 60000 deep: refused, not a crash in Text::VCardFast');
ok(vcard_to_jscontact("BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Ann\r\nEND:VCARD\r\n"), 'an ordinary vCard still converts');

# forms a line-based check missed: a TAB or spaces before BEGIN after a
# blank line, a folded BEGIN, CR-only line ends
my %forms = (
  tab_indented => "BEGIN:VCARD\n" . ("\n\tBEGIN:X\n" x 100_000),
  space_lines  => "BEGIN:VCARD\n" . ("\n  BEGIN:X\n" x 100_000),
  folded       => "BEGIN:VCARD\n" . ("BEG\n IN:X\n" x 100_000),
  cr_only      => ("BEGIN:VCARD\r" x 100_000) . ("END:VCARD\r" x 100_000),
);
is(vcard_to_jscontact($forms{$_}), undef, "$_ nesting: refused, not a crash") for sort keys %forms;

# the limit is ours (16), not Text::VCardFast's default
is(vcard_to_jscontact("BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Ann\r\n" . ("BEGIN:X\r\n" x 16) . ("END:X\r\n" x 16) . "END:VCARD\r\n"),
   undef, 'nested 17 deep: refused');

# a trailing backslash in a parameter value no longer breaks the card
{
  use Text::JSContact qw(jscontact_to_vcard);
  my $v = jscontact_to_vcard({ '@type' => 'Card', version => '2.0', uid => 'u',
                               name => { full => 'A', sortAs => { surname => "a \\" } } });
  ok(vcard_to_jscontact($v), 'a backslash in SORT-AS: the card still reads back');
}

done_testing;
