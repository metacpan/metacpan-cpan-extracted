use strict;
use warnings;

use Test::More;
use Text::VCardFast qw(hash2vcard vcard2hash);

# hash2vcard must write what vcard2hash reads back as the same thing,
# whatever the values hold: a value must not be able to end its line,
# its parameter, or its property early.

sub card { +{ objects => [ { type => 'vcard', properties => { map { ($_->{name} => [$_]) } @_ } } ] } }

# write one property, read it back
sub roundtrip {
  my ($prop, @opts) = @_;
  my $text = hash2vcard(card($prop));
  my $back = vcard2hash($text, @opts);
  return ($back->{objects}[0]{properties}{$prop->{name}}, $text, $back);
}

# parameter values
for my $pv ("foo\\", "C:\\dir\\file", "a\\\"b", "\\", "\\\\", "x\;y", "^", "a^'b") {
  my ($got, $text) = roundtrip({ name => 'note', params => { 'x-a' => [$pv] }, value => '":real-value' });
  is(scalar @$got, 1, "param " . quotemeta($pv) . ": one property") or diag $text;
  is_deeply($got->[0]{params}{'x-a'}, [$pv], "param " . quotemeta($pv) . ": value kept") or diag $text;
  is($got->[0]{value}, '":real-value', "param " . quotemeta($pv) . ": property value kept") or diag $text;
}

# a newline in a LABEL parameter
{
  my ($got, $text) = roundtrip({ name => 'adr', params => { label => ["1 Main St\\\nTown"] }, value => 'x' });
  is_deeply($got->[0]{params}{label}, ["1 Main St\\\nTown"], 'label with backslash and newline kept') or diag $text;
}

# CR and other control characters: other parsers take a bare CR (or VT,
# FF, FS...) as a line end, so one in a value could start a property of
# its own.  They are dropped; TAB is kept, and LF is escaped.
{
  my $evil = "Alice\rEND:VCARD\rBEGIN:VCARD\rFN:Mallory\x0bX:1\x0cY:2\x1cZ:3\x00\x7f\tend\nline";
  my $clean = "AliceEND:VCARDBEGIN:VCARDFN:MalloryX:1Y:2Z:3\tend\nline";
  my ($got, $text) = roundtrip({ name => 'note', value => $evil });
  unlike($text, qr/[\x00-\x08\x0b-\x1f\x7f]/, 'no control characters written in a value');
  is(scalar @$got, 1, 'still one property');
  is($got->[0]{value}, $clean, 'controls dropped, tab and newline kept');

  ($got, $text) = roundtrip({ name => 'n', values => [$evil, 'b'] }, multival => ['n']);
  unlike($text, qr/[\x00-\x08\x0b-\x1f\x7f]/, 'none in a multi-value either');
  is_deeply($got->[0]{values}, [$clean, 'b'], 'multi-value: controls dropped');

  ($got, $text) = roundtrip({ name => 'note', params => { 'x-a' => [$evil] }, value => 'v' });
  unlike($text, qr/[\x00-\x08\x0b-\x1f\x7f]/, 'none in a parameter value');
  is_deeply($got->[0]{params}{'x-a'}, [$clean], 'parameter: controls dropped, tab and newline kept');
}

# Names come from callers, not only from the parser.  One holding the
# characters that end it could inject a parameter, a value or a whole
# property, so it is refused; other control characters are dropped, as
# in values (the parser can produce those, and they must still write).
{
  my %refuse = (
    'name with colon'      => { name => "note:x\r\nX-INJ", value => 'v' },
    'name with semicolon'  => { name => 'note;x-a=1', value => 'v' },
    'name with dot'        => { name => 'a.b', value => 'v' },
    'name with newline'    => { name => "note\nX-INJ", value => 'v' },
    'name leading space'   => { name => ' note', value => 'v' },
    'group with colon'     => { name => 'tel', group => 'g:x', value => 'v' },
    'group with dot'       => { name => 'tel', group => 'g.h', value => 'v' },
    'group leading tab'    => { name => 'tel', group => "\tg", value => 'v' },
    'param name with eq'   => { name => 'note', params => { 'x=a' => ['b'] }, value => 'v' },
    'param name with semi' => { name => 'note', params => { 'x;a' => ['b'] }, value => 'v' },
    'param name with colon'=> { name => 'note', params => { 'x:a' => ['b'] }, value => 'v' },
    'param name with CR'   => { name => 'note', params => { "x\ra" => ['b'] }, value => 'v' },
  );
  for my $name (sort keys %refuse) {
    ok(!eval { hash2vcard(card($refuse{$name})); 1 }, "$name: refused");
    like($@, qr/can't be written/i, "$name: error says why");
  }

  my ($got, $text) = roundtrip({ name => "x-a\x01b", value => 'v' });
  unlike($text, qr/[\x00-\x08\x0b-\x1f\x7f]/, 'control in a name: not written');
  my $props = vcard2hash($text)->{objects}[0]{properties};
  ok($props->{'x-ab'}, 'control in a name: dropped');

  # the card type is a value, escaped like one
  my $hash = { objects => [ { type => "x\\y\rEND:VCARD", properties => {} } ] };
  $text = hash2vcard($hash);
  unlike($text, qr/[\x00-\x08\x0b-\x1f\x7f]/, 'card type: no controls written');
  my $back = vcard2hash($text);
  is($back->{objects}[0]{type}, "x\\yend:vcard", 'card type reads back');

  # a group that is false in Perl is still a group
  ($got, $text) = roundtrip({ name => 'tel', group => '0', value => '1' });
  is($got->[0]{group}, '0', 'group "0" kept') or diag $text;

  # what the parser reads, hash2vcard writes
  for my $in ("BEGIN:VCARD\nF\x01N;X\x02Y=1:x\nEND:VCARD\n",
              "BEGIN:VCARD\nFN :x\nEND:VCARD\n",
              "BEGIN:VCARD\nitem1.TEL:1\nEND:VCARD\n") {
    ok(eval { hash2vcard(vcard2hash($in)); 1 }, 'parsed input writes back') or diag $@;
  }
}

# Folding: no line over 75 octets, no continuation where there was none,
# never ending a line inside an escape, and always reading back.
{
  # a name the parser accepts but folding could not break: the first line
  # came out indented, and read back as part of the property before
  my $in = "BEGIN:VCARD\r\nVERSION:3.0\r\n" . ("\\" x 76) . "Z:x\r\nEND:VCARD\r\n";
  my $text = hash2vcard(vcard2hash($in));
  my $back = vcard2hash($text)->{objects}[0]{properties};
  is($back->{version}[0]{value}, '3.0', 'unbreakable name: VERSION unchanged') or diag $text;
  is(scalar(keys %$back), 2, 'unbreakable name: still two properties');

  my %values = (
    ascii       => 'word ' x 100,
    nospace     => 'x' x 400,
    backslashes => "\\" x 300,
    commas      => ',;' x 200,
    newlines    => "line\n" x 40,
    utf8_chars  => do { my $v = "\x{e9}t\x{e9} \x{263a}" x 60; $v },
    utf8_bytes  => do { my $v = "\x{e9}t\x{e9} \x{263a}" x 60; utf8::encode($v); $v },
    cont_bytes  => "\x80" x 500,
  );
  for my $name (sort keys %values) {
    my $v = $values{$name};
    my $text = hash2vcard(card({ name => 'note', value => $v }));
    my $octets = $text;
    utf8::encode($octets) if utf8::is_utf8($octets);
    my @lines = split /\n/, $octets;
    my @long = grep { length > 75 } @lines;
    ok(!@long, "$name: no line over 75 octets") or diag "longest: " . (sort { $b <=> $a } map { length } @lines)[0];
    ok(!(grep { /(?<!\\)(?:\\\\)*\\$/ } @lines), "$name: no line ends inside an escape");
    is($lines[1] =~ /^ / ? 1 : 0, 0, "$name: property line not indented");
    my $got = vcard2hash($text)->{objects}[0]{properties}{note};
    is(scalar @$got, 1, "$name: one property");
    my $want = $v;
    $want =~ tr/\x00-\x08\x0b-\x1f\x7f//d;
    is($got->[0]{value}, $want, "$name: reads back");
  }
}

# A bare parameter (as barekeys reads EMAIL;INTERNET;HOME) is written
# bare, not dropped.
{
  my ($got, $text) = roundtrip({ name => 'email', params => { internet => [undef], home => [undef] }, value => 'a@b' }, barekeys => 1);
  is_deeply($got->[0]{params}, { internet => [undef], home => [undef] }, 'bare parameters kept') or diag $text;

  ($got, $text) = roundtrip({ name => 'email', params => { x => [undef, 'y'] }, value => 'a@b' }, barekeys => 1);
  is_deeply($got->[0]{params}, { x => [undef, 'y'] }, 'bare and valued parameter of one name kept') or diag $text;

  # undef on its own, not in a list, is one bare parameter too
  ($got, $text) = roundtrip({ name => 'email', params => { q => undef }, value => 'a@b' }, barekeys => 1);
  like($text, qr/^EMAIL;Q:a\@b$/m, 'scalar undef: written once') or diag $text;
  is_deeply($got->[0]{params}, { q => [undef] }, 'scalar undef: read back');
}

# BEGIN and END lines mark components: a property of either name would
# be read back as one, so it is refused, grouped or not.
for my $n (qw(begin end BEGIN End)) {
  for my $g (undef, 'item1') {
    my $prop = { name => $n, value => 'VCARD', (defined $g ? (group => $g) : ()) };
    ok(!eval { hash2vcard(card($prop)); 1 }, "property '$n'" . (defined $g ? " in a group" : "") . ": refused");
    like($@, qr/can't be written/, "property '$n': says why");
  }
}

# Control characters are dropped from a name as it is written, so it is
# the name without them that must not be BEGIN or END, nor start with
# whitespace: "\x01END" read as an ordinary property would be written as
# the end of its component.
for my $n ("\x01END", "B\x02EGIN", "e\x7fnd\x1f", "\x01 fn", "\x0b\tfn") {
  ok(!eval { hash2vcard(card({ name => $n, value => 'VCARD' })); 1 }, "property " . quotemeta($n) . ": refused");
  like($@, qr/can't be written/, "... says why");
}
ok(!eval { hash2vcard(card({ name => 'fn', group => "\x01 item1", value => 'v' })); 1 }, 'group that would start with whitespace: refused');
{
  # elsewhere in a name they are just dropped
  my $text = hash2vcard(card({ name => "f\x01n", group => "item\x021", value => 'v' }));
  like($text, qr/^ITEM1\.FN:v$/m, 'control characters inside a name: dropped') or diag $text;

  # what the parser reads with them in can't be written back as structure
  my $in = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:x\n\x01END:VEVENT\n\x01BEGIN:VALARM\n"
    . "ACTION:EMAIL\n\x01END:VALARM\n\x01BEGIN:VEVENT\nEND:VEVENT\nEND:VCALENDAR\n";
  my $hash = vcard2hash($in);
  ok(!$hash->{objects}[0]{objects}[0]{objects}, 'read: no component inside the event');
  ok(!eval { hash2vcard($hash); 1 }, '... and not written with one');
}

# A refused name is quoted in part, however long it is.
for my $n (("\x01" x 100_000) . "END", "\x01 " . ("a" x 100_000), ("a" x 100_000) . "\n", ("\x{10ffff}" x 100_000) . ":") {
  ok(!eval { hash2vcard(card({ name => $n, value => 'v' })); 1 }, 'long bad name: refused');
  like($@, qr/can't be written/, '... says why');
  cmp_ok(length $@, '<', 1000, '... in a short message');
}

# Parameters are written in a fixed order, every time: a croak part way
# through a hash's parameters must not lose any from the next call.
{
  my $params = { b => ['2'], pref => ['1'], a => ['3'], type => ['home'], "bad\n" => ['x'] };
  my $h = card({ name => 'note', value => 'v', params => $params });
  ok(!eval { hash2vcard($h); 1 }, 'bad parameter name: refused');
  delete $params->{"bad\n"};
  my $text = hash2vcard($h);
  like($text, qr/^NOTE;TYPE=home;PREF=1;A=3;B=2:v$/m, 'after a croak: every parameter, type and pref first') or diag $text;
  is(hash2vcard($h), $text, 'same output again');
}

# binary: ENCODING=b is added to the output only, and a string encoding
# is taken as it is
{
  my $prop = { name => 'photo', value => 'abc', binary => 1 };
  my $text = hash2vcard(card($prop));
  like($text, qr/^PHOTO;ENCODING=b:YWJj$/m, 'binary: ENCODING=b written') or diag $text;
  ok(!exists $prop->{params}, 'binary: input not changed');

  $prop = { name => 'photo', value => 'abc', binary => 1, params => { encoding => 'B' } };
  $text = eval { hash2vcard(card($prop)) } // "died: $@";
  like($text, qr/^PHOTO;ENCODING=B:YWJj$/m, 'binary: string encoding kept') or diag $text;

  $prop = { name => 'photo', value => 'abc', binary => 1, params => { encoding => [] } };
  $text = hash2vcard(card($prop));
  like($text, qr/^PHOTO;ENCODING=b:YWJj$/m, 'binary: empty encoding filled in') or diag $text;
  is_deeply($prop->{params}{encoding}, [], 'binary: empty encoding not changed');
}

# names and types are upper-cased as ASCII, as they are lower-cased on
# reading: anything else would not read back as itself
{
  use utf8;
  my $h = { objects => [ { type => 'straße', properties => { 'grüße' => [ { name => 'grüße', group => 'ß', value => 'v' } ] } } ] };
  my $back = vcard2hash(hash2vcard($h));
  is($back->{objects}[0]{type}, 'straße', 'non-ASCII type kept');
  my $p = $back->{objects}[0]{properties}{'grüße'};
  ok($p, 'non-ASCII property name kept') or diag explain $back;
  is($p && $p->[0]{group}, 'ß', 'non-ASCII group kept');
}

# proto_strip (a URI prefix a caller cut off the value, such as "tel:")
# goes back on the value before it is escaped and cleaned, so it reads
# back as the value it was cut from, and can't end the line
{
  my ($got, $text) = roundtrip({ name => 'tel', value => '+61 3 1234', proto_strip => 'tel:' });
  like($text, qr/^TEL:tel:\+61 3 1234$/m, 'proto_strip: put back') or diag $text;
  is($got->[0]{value}, 'tel:+61 3 1234', 'proto_strip: reads back');

  ($got, $text) = roundtrip({ name => 'tel', value => 'x', proto_strip => "a;b\\c\nd\re\x00:" });
  is(scalar @$got, 1, 'hostile proto_strip: one property') or diag $text;
  is($got->[0]{value}, "a;b\\c\nde:x", 'hostile proto_strip: escaped and cleaned like the value') or diag $text;
  unlike($text, qr/\r/, 'hostile proto_strip: no CR written');

  ($got, $text) = roundtrip({ name => 'x-multi', values => ['a', 'b'], proto_strip => 'p;' }, multival => ['x-multi']);
  is_deeply($got->[0]{values}, ['p;a', 'b'], 'proto_strip on values: on the first') or diag $text;
}

done_testing;
