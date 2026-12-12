use 5.014;
use warnings;

use Test::More;

use SimpleDNSPlus::ZoneFile::Lexer;

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

sub entries { return SimpleDNSPlus::ZoneFile::Lexer::entries(@_) }

# The tokens of each entry, to compare many entries at once.
sub words {
  return [map { [@{ $_->{tokens} }] } entries(@_)];
}

sub fails {
  my ($text, $line, $like, $label) = @_;
  my $error = eval { entries($text); 1 } ? undef : $@;
  isa_ok($error, 'SimpleDNSPlus::Error::Parse', "$label: the error") or return;
  is($error->line_number, $line, "$label: the line");
  like($error->message, $like,                        "$label: the message");
  like($error->message, qr/\AZone file line $line: /, "$label: the message names the line");
  return;
}

subtest 'one line' => sub {
  my @entries = entries("www\t300\tIN\tA\t192.0.2.10 ; web server \r\n");
  is(scalar @entries, 1, 'one entry');
  is_deeply(
    $entries[0],
    {
      tokens      => [qw(www 300 IN A 192.0.2.10)],
      line_number => 1,
      indented    => q{},
      comment     => 'web server',
    },
    'its parts'
  );
};

subtest 'lines' => sub {
  is_deeply([entries(q{})],          [], 'an empty text has no entries');
  is_deeply([entries("\r\n\r\n")],   [], 'empty lines have none');
  is_deeply([entries(" \t \n;x\n")], [], 'lines of spaces or of a comment have none');

  my $expected = [[qw(a 1)], [qw(b 2)], [qw(c 3)]];
  is_deeply(words("a 1\r\nb 2\r\nc 3\r\n"), $expected, 'CR LF');
  is_deeply(words("a 1\nb 2\nc 3\n"),       $expected, 'LF');
  is_deeply(words("a 1\rb 2\rc 3\r"),       $expected, 'CR');
  is_deeply(words("a 1\nb 2\nc 3"),         $expected, 'no line break at the end');
  is_deeply(words("a 1\r\nb 2\nc 3\r"),     $expected, 'all of them together');

  my @numbered = entries("; top\n\na 1\n\n\n  b 2\n; end\n");
  is_deeply([map { $_->{line_number} } @numbered],
    [3, 6], 'lines are counted from 1, empty ones too');
};

subtest 'the start of a line' => sub {
  my @entries = entries("a 1\n b 2\n\tc 3\nd 4\n");
  is_deeply([map { $_->{indented} ? 1 : 0 } @entries], [0, 1, 1, 0], 'a space or a tab indents');
  is_deeply(words("a\t \t1  2\t"), [[qw(a 1 2)]], 'spaces and tabs between words, and after them');
};

subtest 'comments' => sub {
  my @entries = entries("a 1;one\nb 2 ;  two  \nc 3 ;\nd 4 ; five ; six\ne 5\n");
  is_deeply(
    [map { $_->{comment} } @entries],
    ['one', 'two', undef, 'five ; six', undef],
    'what follows the first ";" without the space around it'
  );
};

subtest 'quoted text' => sub {
  is_deeply(
    words('t TXT "v=spf1 mx -all"'),
    [['t', 'TXT', '"v=spf1 mx -all"']],
    'spaces inside are kept, and so are the quotes'
  );
  is_deeply(
    words('t TXT "one ; two" "three (four)" ; five'),
    [['t', 'TXT', '"one ; two"', '"three (four)"']],
    'a ";" and parentheses inside are text'
  );
  is((entries('t TXT "one ; two" ; five'))[0]{comment}, 'five', 'and the comment starts after it');
  is_deeply(
    words('t TXT "say \\"hi\\"" "back\\\\slash" "\\065"'),
    [['t', 'TXT', '"say \\"hi\\""', '"back\\\\slash"', '"\\065"']],
    'escapes inside are kept as written'
  );
  is_deeply(words('t TXT ""'), [['t', 'TXT', '""']], 'an empty quoted text');
  is_deeply(
    words('h HTTPS 1 . alpn="h2,h3" key="a b"'),
    [['h', 'HTTPS', '1', q{.}, 'alpn="h2,h3"', 'key="a b"']],
    'quoted text may be part of a longer word'
  );
  is_deeply(words(qq{t TXT "tab\there"}), [['t', 'TXT', qq{"tab\there"}]], 'a tab inside is kept');
};

subtest 'escapes outside quotes' => sub {
  is_deeply(
    words('a\\;b c\\(d\\) e\\"f g\\ h i\\\\ j\\046k ; real comment'),
    [['a\\;b', 'c\\(d\\)', 'e\\"f', 'g\\ h', 'i\\\\', 'j\\046k']],
    'an escaped character does not do what it would do alone'
  );
  is_deeply(
    words('p TYPE65534 \\# 4 0A000001'),
    [['p', 'TYPE65534', '\\#', '4', '0A000001']],
    'the generic form of RFC 3597'
  );
  is_deeply(words('a\\255 "\\000"'), [['a\\255', '"\\000"']], 'the smallest and the largest byte');
};

subtest 'parentheses' => sub {
  my $soa = join "\r\n",
    "@\t\tIN SOA\t( ns1.example.com. ; Primary DNS server",
    "\t\t\t  hostmaster.example.com. ; Responsible person",
    "\t\t\t  2026010101   ; Serial number",
    "\t\t\t  3600       ) ; Minimum TTL",
    "\t\tNS\tns1.example.com.", q{};
  my @entries = entries($soa);
  is_deeply(
    $entries[0],
    {
      tokens      => [qw(@ IN SOA ns1.example.com. hostmaster.example.com. 2026010101 3600)],
      line_number => 1,
      indented    => q{},
      comment     => undef,
    },
    'lines inside are one entry with no comment, and the parentheses are not words'
  );
  is_deeply(
    $entries[1],
    { tokens => [qw(NS ns1.example.com.)], line_number => 5, indented => 1, comment => undef },
    'the entry after it starts on its own line'
  );

  is_deeply(
    words("a TXT (\n\n ; note\n \"one\"\n\n\"two\" )\nb A 1"),
    [['a', 'TXT', '"one"', '"two"'], [qw(b A 1)]],
    'empty and comment lines inside are skipped'
  );
  is_deeply(words('a SOA m r ( 1 2 3 4 5 )'), [[qw(a SOA m r 1 2 3 4 5)]], 'on one line');
  is((entries('a SOA m r ( 1 2 3 4 5 ) ; note'))[0]{comment}, 'note', 'which keeps its comment');
  is_deeply(words('a TXT ("one")("two")'), [['a', 'TXT', '"one"', '"two"']], 'two pairs in a line');
  is_deeply(words("a TXT (x\n) b"), [[qw(a TXT x b)]], 'words after the closing one belong too');
  is((entries(" (\na 1 )"))[0]{indented}, 1, 'the first line says whether the entry is indented');
  is_deeply([entries("(\n\n)")], [], 'parentheses with nothing inside give no entry');
};

subtest 'text that breaks the rules' => sub {
  fails("a 1\nt TXT \"open\n",   2, qr/quoted text is never closed/, 'a quote not closed');
  fails("t TXT \"one\" \"two\n", 1, qr/quoted text is never closed/, 'a second quote not closed');
  fails("t TXT x\"open\n", 1, qr/quoted text is never closed/, 'a quote not closed in a word');
  fails("\"open\n",        1, qr/quoted text is never closed/, 'a quote not closed at the start');
  fails("\\",              1, qr/backslash that escapes nothing/, 'only a backslash');
  fails("a 1\n\nb 2\\",    3, qr/backslash that escapes nothing/, 'a backslash at the end');
  fails("a \\12 b\n",      1, qr/backslash that escapes nothing/, 'two digits after a backslash');
  fails("a \\1x2\n",       1, qr/backslash that escapes nothing/, 'a digit and a letter');
  fails("t TXT \"x\\\n",  1, qr/quoted text is never closed/, 'a backslash before the end, quoted');
  fails("a 1\na \\256\n", 2, qr/\\256 is more than a byte/,   'an escape above 255');
  fails("t TXT \"\\999\"\n",   1, qr/\\999 is more than a byte/, 'an escape above 255, quoted');
  fails("a 1 )\n",             1, qr/"\)" with no "\("/,         'a ")" alone');
  fails("a ( 1 )\nb 2 ) (\n",  2, qr/"\)" with no "\("/,         'a ")" after a closed pair');
  fails("a ( 1\nb ( 2 )\n",    2, qr/"\(" inside parentheses/,   'a "(" inside another');
  fails("a 1\nb ( 2\nc 3\n\n", 2, qr/"\(" is never closed/,      'a "(" not closed');
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
