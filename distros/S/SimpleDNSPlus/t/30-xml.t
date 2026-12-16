use 5.014;
use warnings;

use Encode     qw(encode);
use File::Find qw(find);
use JSON::PP   qw(decode_json);
use Test::More;

use SimpleDNSPlus::XML;
use SimpleDNSPlus::XML::Element;

my $CAPTURES = 't/fixtures/capture';

# Every XML answer in the captures, as [server, file, label, bytes]. A capture holds the
# decoded text of a UTF-8 answer, so encoding it again gives the bytes the server sent.
my @ANSWERS = xml_answers();

subtest 'an element'                                  => \&element_methods;
subtest 'elements, attributes and text'               => \&elements_attributes_and_text;
subtest 'references'                                  => \&references;
subtest 'CDATA, comments and processing instructions' => \&skipped_markup;
subtest 'line breaks and spaces'                      => \&line_breaks_and_spaces;
subtest 'encoding'                                    => \&encodings;
subtest 'what cannot be read'                         => \&malformed_documents;
subtest 'every XML answer in the captures'            => \&captured_answers;
subtest 'zone lists'                                  => \&zone_lists;
subtest 'zone groups and alias zones'                 => \&zone_groups_and_alias_zones;
subtest 'server status'                               => \&server_status;
subtest 'zone status'                                 => \&zone_status;
subtest 'zone versions'                               => \&zone_versions;
subtest 'configuration'                               => \&configuration;

done_testing;

sub xml_answers {
  my @files;
  find(sub { push @files, $File::Find::name if /\A\d\d-.*[.]json\z/ }, $CAPTURES);

  my @answers;
  for my $file (sort @files) {
    my ($server, $name) = $file =~ m{([^/]+)/([^/]+)[.]json\z};
    for my $exchange (@{ read_json($file)->{exchanges} }) {
      my $body = $exchange->{response}{body} // next;
      next if $body !~ /\A<[?]xml/;
      push @answers, [$server, $name, $exchange->{label}, encode('UTF-8', $body)];
    }
  }
  return @answers;
}

sub read_json {
  my ($file) = @_;
  open my $handle, '<:raw', $file or die "Cannot read $file: $!\n";
  my $json = do { local $/ = undef; <$handle> };
  close $handle or die "Cannot close $file: $!\n";
  return decode_json($json);
}

sub parsed_answer {
  my ($server, $name, $label) = @_;
  my ($answer) = grep { $_->[0] eq $server && $_->[1] eq $name && $_->[2] eq $label } @ANSWERS;
  die "No XML answer '$label' in $server/$name\n" if !$answer;
  return SimpleDNSPlus::XML->parse($answer->[3]);
}

sub parse { return SimpleDNSPlus::XML->parse(@_) }

sub parse_error {
  my ($bytes) = @_;
  my $root = eval { parse($bytes) };
  return $root ? undef : $@;
}

sub utf16le { return encode('UTF-16LE', $_[0]) }
sub utf16be { return encode('UTF-16BE', $_[0]) }
sub bom_be  { return "\xFE\xFF" . utf16be($_[0]) }

sub count_elements {
  my ($element) = @_;
  my $count = 1;
  $count += count_elements($_) for $element->children;
  return $count;
}

sub count_attributes {
  my ($element) = @_;
  my $count = keys %{ $element->attributes };
  $count += count_attributes($_) for $element->children;
  return $count;
}

sub names_of {
  return [map { $_->attribute('name') } @_];
}

sub element_methods {
  my $local_ip = SimpleDNSPlus::XML::Element->new(name => 'ip', text => '192.0.2.1');
  my $subnet =
    SimpleDNSPlus::XML::Element->new(name => 'subnet', attributes => { ip => '10.0.0.0' });
  my $loopback_ip = SimpleDNSPlus::XML::Element->new(name => 'ip', text => '::1');

  my %attributes = (Enabled => 'true', Note => q{});
  my @children   = ($local_ip, $subnet, $loopback_ip);
  my $element    = SimpleDNSPlus::XML::Element->new(
    name       => 'Trusted',
    attributes => \%attributes,
    children   => \@children,
    text       => ' x ',
  );

  is($element->name,                 'Trusted', 'name');
  is($element->text,                 ' x ',     'text');
  is($element->attribute('Enabled'), 'true',    'attribute');
  is($element->attribute('Note'),    q{},       'an empty attribute');
  is($element->attribute('enabled'), undef,     'attribute names are case sensitive');
  is($element->attribute('Missing'), undef,     'an attribute that is not there');
  is_deeply($element->attributes, { Enabled => 'true', Note => q{} }, 'attributes');

  is_deeply([$element->children],       [$local_ip, $subnet, $loopback_ip], 'children, in order');
  is_deeply([$element->children('ip')], [$local_ip, $loopback_ip],          'children of one name');
  is_deeply([$element->children('IP')],     [], 'names are case sensitive');
  is_deeply([$element->children('absent')], [], 'no children of a name');
  is(scalar $element->children,       3,         'the number of children in scalar context');
  is(scalar $element->children('ip'), 2,         'the number of children of one name');
  is($element->child('subnet'),       $subnet,   'child');
  is($element->child('ip'),           $local_ip, 'child gives the first of several');
  is($element->child('absent'),       undef,     'a child that is not there');
  is($element->child,                 $local_ip, 'child without a name gives the first one');

  $element->attributes->{Enabled} = 'false';
  $attributes{Enabled} = 'changed';
  push @children, $local_ip;
  is($element->attribute('Enabled'), 'true', 'the element keeps its own attributes');
  is(scalar $element->children,      3,      'the element keeps its own list of children');

  my $bare = SimpleDNSPlus::XML::Element->new(name => 'Forwarding');
  is($bare->text, q{}, 'the text is empty by default');
  is_deeply($bare->attributes, {}, 'no attributes by default');
  is_deeply([$bare->children], [], 'no children by default');
  is($bare->child, undef, 'no first child when there is none');
  return;
}

sub elements_attributes_and_text {
  my $root =
    parse(q{<zones for="x"><zone name="a.test" type='primary'/><zone name="b.test" /></zones>});
  isa_ok($root, 'SimpleDNSPlus::XML::Element');
  is($root->name,             'zones', 'name of the root');
  is($root->attribute('for'), 'x',     'attribute of the root');
  is_deeply(names_of($root->children('zone')), ['a.test', 'b.test'], 'the children, in order');
  is($root->child('zone')->attribute('type'), 'primary', 'an attribute in single quotes');
  is($root->text,                             q{},       'no text');

  is(parse('<a/>')->name,    'a', 'an element that closes itself');
  is(parse('<a></a>')->name, 'a', 'an empty element with both tags');
  is(parse("<a\n  b = '1'\n  c\t=\t\"2\"\n></a\n>")->attribute('c'),
    '2', 'white space inside the tags');

  is(parse(q{<a b="it's"/>})->attribute('b'), q{it's}, 'an apostrophe inside double quotes');
  is(parse(q{<a b='say "hi"'/>})->attribute('b'),
    q{say "hi"}, 'a double quote inside single quotes');
  is(parse(q{<a b="1 > 0"/>})->attribute('b'), '1 > 0', 'a ">" inside a value');
  is(parse(q{<a b=""/>})->attribute('b'),      q{},     'an empty value');
  is(
    parse(q{<a b="C:\\Program Data"/>})->attribute('b'),
    'C:\\Program Data',
    'a backslash is just a character'
  );

  my $nested = parse('<a>one<b>two<c>three</c></b><b>four</b>five</a>');
  is($nested->text,             'onefive', 'the text of an element, without that of its children');
  is($nested->child('b')->text, 'two',     'the text of a child');
  is($nested->child('b')->child('c')->text, 'three', 'the text of a grandchild');
  is(($nested->children('b'))[1]->text,     'four',  'the text of a second child of the same name');

  my $named = parse('<_a:b-c.d1 x:y-z.w2="v"><:e/></_a:b-c.d1>');
  is($named->name,                  '_a:b-c.d1', 'every character a name may have');
  is($named->attribute('x:y-z.w2'), 'v',         'every character an attribute name may have');
  is($named->child->name,           ':e',        'a name may begin with a colon');
  is(parse("<caf\xC3\xA9 \xC3\xB1=\"1\"/>")->name, "caf\x{E9}",
    'a name with letters outside ASCII');

  my $innermost = parse(('<d>' x 5000) . 'x' . ('</d>' x 5000));
  my $depth     = 1;
  while (my $inner = $innermost->child) {
    $innermost = $inner;
    $depth++;
  }
  is($depth,           5000, 'elements nested very deep');
  is($innermost->text, 'x',  'the text of the innermost one');

  my @many = map { qq{<zone name="zone-$_.test" note="\xE2\x82\xAC &amp; $_" />} } 1 .. 5000;
  my $long = parse("<zones>\n" . join("\n", @many) . "\n</zones>");
  is(scalar $long->children('zone'),           5000,              'a long list');
  is(($long->children)[-1]->attribute('name'), 'zone-5000.test',  'the last name of a long list');
  is(($long->children)[-1]->attribute('note'), "\x{20AC} & 5000", 'a wide character far into it');
  is(parse_error("<zones>\n" . join("\n", @many) . "\n<zone a='&x;'/></zones>")->line_number,
    5002, 'the line of a mistake far into it');
  return;
}

sub references {
  my $root = parse(
    q{<a b="&lt;&gt;&amp;&quot;&apos;">&lt;root&gt; &amp;amp; &quot;q&quot; &apos;a&apos;</a>});
  is($root->attribute('b'), q{<>&"'},                'the five entities in an attribute');
  is($root->text,           q{<root> &amp; "q" 'a'}, 'the five entities in text, expanded once');

  is(parse('<a>&#65;&#x42;&#x6a;&#x6A;</a>')->text,
    'ABjj', 'characters by decimal and hexadecimal number');
  is(parse('<a>&#233;&#x20AC;&#x1F600;</a>')->text,
    "\x{E9}\x{20AC}\x{1F600}", 'characters outside ASCII');
  is(parse('<a>&#9;&#10;&#13;&#32;</a>')->text, "\t\n\r ", 'the control characters XML allows');
  is(
    parse('<a>&#xD7FF;&#xE000;&#xFFFD;&#x10000;&#x10FFFF;</a>')->text,
    "\x{D7FF}\x{E000}\x{FFFD}\x{10000}\x{10FFFF}",
    'the ends of the allowed ranges'
  );
  is(parse('<a>&#0000065;&#x000041;</a>')->text,  'AA',    'leading zeros');
  is(parse('<a>&#38;lt;</a>')->text,              '&lt;',  'a reference is not expanded twice');
  is(parse('<a b="&#38;#65;"/>')->attribute('b'), '&#65;', 'nor in an attribute');
  return;
}

sub skipped_markup {
  is(
    parse('<a><![CDATA[<b> & &lt; ]] ]>]]></a>')->text,
    '<b> & &lt; ]] ]>',
    'CDATA is kept as written'
  );
  is(parse('<a>x<![CDATA[y]]>z<![CDATA[]]></a>')->text, 'xyz',    'CDATA joins the text around it');
  is(parse("<a><![CDATA[l1\nl2]]></a>")->text,          "l1\nl2", 'CDATA over several lines');

  my $commented =
    parse("<!-- before --><a>x<!-- <b> & -> -- \n > -->y<b/><!----></a><!-- after -->");
  is($commented->text,            'xy', 'comments are skipped');
  is(scalar $commented->children, 1,    'markup inside a comment is not read');

  my $instructed =
    parse(qq{<?xml version="1.0"?>\n<?style a="b"?><a>x<?php echo "<b>" ?>y</a>\n<?end?>\n});
  is($instructed->text,            'xy', 'processing instructions are skipped');
  is(scalar $instructed->children, 0,    'markup inside a processing instruction is not read');

  is(parse("\n \t<a/>\n \n")->name, 'a', 'white space around the root');
  is(parse('<a/>')->name,           'a', 'no declaration');
  return;
}

sub line_breaks_and_spaces {
  is(parse("<a>1\r\n2\r3\n4\r\r\n5</a>")->text,
    "1\n2\n3\n4\n\n5", 'every line break becomes a line feed');
  is(parse("<a>  x \t y\n</a>")->text,         "  x \t y\n", 'spaces in text are kept');
  is(parse("<a>\xC2\xA0</a>")->text,           "\x{A0}",     'a no-break space is text');
  is(parse("<a> \xE2\x80\xA8</a>\n")->text,    " \x{2028}",  'so is a line separator');
  is(parse("<a>\n  <b/>\n  <b/>\n</a>")->text, "\n  \n  \n", 'so is the space between elements');
  is(parse("<a b=\" x\ty\nz\r\nw \"/>")->attribute('b'),
    ' x y z w ', 'typed breaks and tabs in a value are spaces');
  is(parse('<a b="x&#9;y&#10;z&#13;w"/>')->attribute('b'),
    "x\ty\nz\rw", 'those written as references are kept');
  return;
}

sub encodings {
  my $text =
    qq{<?xml version="1.0" encoding="ENCODING"?>\n<a b="caf\x{E9} \x{20AC}">\x{F1}and\x{FA} \x{1F600}</a>};
  my %bytes = (
    'UTF-8'                   => encode('UTF-8', $text),
    'UTF-8 with a mark'       => "\xEF\xBB\xBF" . encode('UTF-8', $text),
    'UTF-16LE with a mark'    => "\xFF\xFE" . encode('UTF-16LE', $text),
    'UTF-16BE with a mark'    => "\xFE\xFF" . encode('UTF-16BE', $text),
    'UTF-16LE without a mark' => encode('UTF-16LE', $text),
    'UTF-16BE without a mark' => encode('UTF-16BE', $text),
  );
  for my $encoding (sort keys %bytes) {
    my $root = parse($bytes{$encoding});
    is($root->attribute('b'), "caf\x{E9} \x{20AC}",        "$encoding: attribute");
    is($root->text,           "\x{F1}and\x{FA} \x{1F600}", "$encoding: text");
  }

  for my $declared ('utf-16', 'UTF-16', 'iso-8859-1', 'us-ascii', 'no-such-encoding') {
    my $bytes = encode('UTF-8', $text =~ s/ENCODING/$declared/r);
    is(
      parse($bytes)->text,
      "\x{F1}and\x{FA} \x{1F600}",
      "UTF-8 bytes declared as $declared are read as UTF-8"
    );
  }
  my $declared_wrong = encode('UTF-16LE', $text =~ s/ENCODING/utf-8/r);
  is(
    parse($declared_wrong)->attribute('b'),
    "caf\x{E9} \x{20AC}",
    'UTF-16 bytes declared as utf-8 are read as UTF-16'
  );

  # The pairs made of the first and last of each half, written by hand because not every
  # version of Encode agrees to encode the last character there is.
  my @pairs      = (0xD800, 0xDC00, 0xD800, 0xDFFF, 0xDBFF, 0xDC00, 0xDBFF, 0xDFFF);
  my $characters = "\x{10000}\x{103FF}\x{10FC00}\x{10FFFF}";
  is(parse(utf16le('<a>') . pack('v*', @pairs) . utf16le('</a>'))->text,
    $characters, 'UTF-16LE: the surrogate pairs at the ends of their ranges');
  is(parse(utf16be('<a>') . pack('n*', @pairs) . utf16be('</a>'))->text,
    $characters, 'UTF-16BE: the surrogate pairs at the ends of their ranges');

  my $flagged = '<a>caf&#233;</a>';
  utf8::upgrade($flagged);
  is(parse($flagged)->text, "caf\x{E9}", 'bytes held in an upgraded string are still bytes');

  is(length parse(encode('UTF-8', "<a>\x{E9}</a>"))->text,
    1, 'the text is decoded: one character for a two-byte sequence');

  # Under "use 5.014" every string follows the rules of Unicode. Without that feature, as in
  # much of the code that will get this text, one stored as bytes does not.
  my $accented = parse(encode('UTF-8', "<a b='\x{C9}'>\x{D1}</a>"));
  {
    no feature 'unicode_strings';
    is(lc $accented->text,           "\x{F1}", 'accented letters are letters in older code too');
    is(lc $accented->attribute('b'), "\x{E9}", 'in attributes as well');
  }

  my $bytes = encode('UTF-8', "<a>\x{E9}</a>");
  my $copy  = $bytes;
  parse($bytes);
  is($bytes, $copy, 'the bytes given are left as they were');

  my $error = eval { SimpleDNSPlus::XML->parse("<a>\x{20AC}</a>"); 1 } ? undef : $@;
  my $line  = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'decoded text with a wide character');
  is($error->argument, 'bytes', 'the argument at fault');
  is($error->message,
    'The XML reader takes the bytes of an answer, not text that was decoded already',
    'its message');
  is($error->line, $line, 'placed at the line that asked');
  return;
}

sub malformed_documents {
  my $cut_utf16 = 'the UTF-16 text ends in the middle of a character';

  # For each problem, the documents that have it as [name, bytes, line of the problem].
  my @cases = (
    'there is no root element' => [
      ['undef',              undef,                       1],
      ['nothing',            q{},                         1],
      ['only white space',   "\n\n ",                     3],
      ['only a declaration', qq{<?xml version="1.0"?>\n}, 2],
      ['only a comment',     '<!-- nothing -->',          1],
    ],
    'text outside the root element' => [
      ['text and no element',             'Zone not found',        1],
      ['text before the root',            "\n\n  junk<a/>",        3],
      ['text after the root',             "<a/>\n\njunk",          3],
      ['a reference after the root',      "<a/>\n&amp;",           2],
      ['CDATA before the root',           "\n<![CDATA[x]]><a/>",   2],
      ['CDATA after the root',            "<a/>\n\n<![CDATA[x]]>", 3],
      ['a no-break space after the root', "<a/>\n\xC2\xA0",        2],
      ['a line separator after the root', "<a/>\n\n\xE2\x80\xA8",  3],
    ],
    'more than one root element' => [
      ['a second root',                    "<a/>\n<b/>",           2],
      ['a second root after a closed one', "<a></a>\n\n\n<a></a>", 4],
    ],
    '<a> is not closed'   => [['an element that is not closed',       "<a>\n<b>\n<c/>\n</b>\n", 1]],
    '<c> is not closed'   => [['an inner element that is not closed', "<a>\n<b>\n<c>\n",        3]],
    '</a> closes <b>'     => [['a tag closed by another',             "<a>\n<b>\n</a>",         3]],
    '</A> closes <a>'     => [['a tag closed in another case',        "<a>\n</A>",              2]],
    '</a> closes nothing' => [
      ['a closing tag with nothing open', "\n</a>",     2],
      ['a closing tag after the root',    "<a/>\n</a>", 2],
    ],
    q{<a> has the attribute 'b' twice} => [
      ['an attribute written twice',         "<a\n b='1'\n c='2'\n b='3'/>", 4],
      ['an attribute written twice at once', q{<a b="1" b="1"/>},            1],
    ],
    'the tag <b> is malformed' => [
      ['an attribute without a value', "<a>\n<b c/>",     2],
      ['a tag that is not finished',   "<a>\n<b c='1'\n", 2],
    ],
    'the tag <a> is malformed' => [
      ['a value without quotes',               '<a b=1/>',                1],
      ['a value that is not closed',           qq{<a b="1/>\n<c/>},       1],
      ['quotes that do not match',             q{<a b="1'/>},             1],
      ['a "<" inside a value',                 q{<a b="<"/>},             1],
      ['a "<" inside a value in apostrophes',  q{<a b='<'/>},             1],
      ['attributes that are not separated',    q{<a b="1"c="2"/>},        1],
      ['a tag that stops making sense later',  "<a\n b='1'\n c='2'\n ?>", 3],
      ['a tag cut after its name',             '<a',                      1],
      ['a slash in the wrong place',           '<a / >',                  1],
      ['something else before the ">"',        '<a b="1" !>',             1],
      ['a no-break space before an attribute', "<a\xC2\xA0b='1'/>",       1],
      ['a no-break space before the ">"',      "<a b='1'\xC2\xA0>",       1],
    ],
    'malformed markup' => [
      ['a closing tag that is not finished', "<a>\n</a",                 2],
      ['a closing tag with an attribute',    q{<a></a b="1">},           1],
      ['a "<" alone',                        "<a>\n1 < 2</a>",           2],
      ['a "<" at the end',                   "<a>\n\n<",                 3],
      ['a name that begins with a digit',    '<1a/>',                    1],
      ['a name that begins with a hyphen',   '<a><-b/></a>',             1],
      ['a space before the name',            '< a/>',                    1],
      ['a declaration of something else',    "<a/>\n<!ELEMENT a EMPTY>", 2],
    ],
    'a DOCTYPE is not supported' => [
      ['a document type', qq{<?xml version="1.0"?>\n<!DOCTYPE a SYSTEM "a.dtd">\n<a/>},      2],
      ['a document type with an entity', q{<!DOCTYPE a [<!ENTITY e SYSTEM "x">]><a>&e;</a>}, 1],
    ],
    'a comment is not closed' => [
      ['an open comment',                        "<a>\n<!-- no end -- >\n</a>", 2],
      ['a comment whose opening is all it has',  '<a><!--></a>',                1],
      ['a comment that ends inside its opening', '<a><!---></a>',               1],
    ],
    'a CDATA section is not closed' => [
      ['open CDATA',                "<a>\n\n<![CDATA[ no end ]>", 3],
      ['CDATA with half an ending', '<a><![CDATA[]></a>',         1],
    ],
    'a processing instruction is not closed' => [
      ['an instruction that is not closed', "<a/>\n<?pi no end >",          2],
      ['an instruction that is only "<?>"', '<a><?></a>',                   1],
      ['a declaration that is not closed',  qq{<?xml version="1.0">\n<a/>}, 1],
    ],
    'the entity &nbsp; is not known' =>
      [['an entity that does not exist', "<a>\n\n &nbsp;</a>", 3]],
    'the entity &LT; is not known'  => [['an entity in another case', '<a>&LT;</a>', 1]],
    'the entity &bad; is not known' => [
      ['an unknown entity in an attribute', qq{<a\n b="1"\n c="\n&bad;"/>}, 4],
      ['an unknown entity in apostrophes',  "<a\n b='1'\n c='&bad;'/>",     3],
      ['a second reference that is wrong',  "<a>&lt;\n&gt;\n&bad;</a>",     3],
    ],
    q{an '&' that does not begin a reference} => [
      ['an "&" alone',                           "<a>\nfish & chips</a>", 2],
      ['an "&" alone in an attribute',           q{<a b="x&y"/>},         1],
      ['a reference without its semicolon',      '<a>&lt</a>',            1],
      ['an empty reference',                     '<a>&;</a>',             1],
      ['a number without digits',                '<a>&#;</a>',            1],
      ['a hexadecimal number without digits',    '<a>&#x;</a>',           1],
      ['a decimal number with a letter',         '<a>&#12a;</a>',         1],
      ['a hexadecimal number after a capital X', '<a>&#X41;</a>',         1],
      ['a decimal number with too many digits',  '<a>&#12345678;</a>',    1],
      ['a hexadecimal one with too many',        '<a>&#x1234567;</a>',    1],
    ],
    'a reference to a character that XML does not allow' => [
      ['a reference to character 0',            "<a>\n&#0;</a>",     2],
      ['a reference to character 8',            '<a>&#8;</a>',       1],
      ['a reference to character 11',           '<a>&#11;</a>',      1],
      ['a reference to character 12',           '<a>&#12;</a>',      1],
      ['a reference to character 14',           '<a>&#14;</a>',      1],
      ['a reference to character 31',           '<a>&#x1F;</a>',     1],
      ['a reference to the first surrogate',    '<a b="&#xD800;"/>', 1],
      ['a reference to the last surrogate',     '<a>&#xDFFF;</a>',   1],
      ['a reference to U+FFFE',                 '<a>&#xFFFE;</a>',   1],
      ['a reference to U+FFFF',                 '<a>&#65535;</a>',   1],
      ['a reference past the last character',   '<a>&#x110000;</a>', 1],
      ['a decimal reference past the last one', '<a>&#9999999;</a>', 1],
    ],
    'a character that XML does not allow' => [
      ['a NUL in the text',                      "<a>\n\n\0</a>",                         3],
      ['a control character in the text',        "<a>\n\x01</a>",                         2],
      ['a control character in a comment',       "<a/>\n<!-- \x1F -->",                   2],
      ['a form feed between attributes',         "<a b='1'\fc='2'/>",                     1],
      ['a vertical tab after the root',          "<a/>\n\x0B",                            2],
      ['UTF-16 with the first half of a pair',   bom_be("<a>\n") . "\xD8\x00\x00\x41",    2],
      ['UTF-16 with the second half of a pair',  utf16le("<a>\n\n") . "\x00\xDC\x41\x00", 3],
      ['UTF-16 that ends with half a pair',      utf16be('<a>') . "\xDB\xFF",             1],
      ['UTF-16 with a pair the wrong way round', utf16be('<a>') . "\xDC\x00\xD8\x00",     1],
      ['U+FFFE encoded as UTF-16',               utf16le("<a>\n") . "\xFE\xFF",           2],
      ['UTF-32',                                 "<\0\0\0a\0\0\0/\0\0\0>\0\0\0",          1],
    ],
    'the bytes are not valid UTF-8' => [
      ['bytes that are not UTF-8',            "<a>\n\ncaf\xE9</a>",      3],
      ['a UTF-8 sequence cut short',          "<a>\n\xC3",               2],
      ['a UTF-8 sequence longer than needed', "<a>\xC0\xBC</a>",         1],
      ['a surrogate encoded as UTF-8',        "<a>\xED\xA0\x80</a>",     1],
      ['U+FFFE encoded as UTF-8',             "<a>\n\xEF\xBF\xBE</a>",   2],
      ['UTF-8 past the last character',       "<a>\xF4\x90\x80\x80</a>", 1],
    ],
    $cut_utf16 => [
      ['UTF-16LE with a byte missing', substr(utf16le("<a>\n\n</a>"), 0, -1), 3],
      ['UTF-16BE with a byte missing', utf16be("<a>\n") . "\0",               2],
    ],
  );

  while (my ($problem, $documents) = splice @cases, 0, 2) {
    for my $document (@{$documents}) {
      my ($name, $bytes, $line) = @{$document};
      my $error = parse_error($bytes);
      if (!isa_ok($error, 'SimpleDNSPlus::Error::Parse', $name)) {
        diag(defined $error ? "Got: $error" : 'It was read without an error');
        next;
      }
      is($error->message,     "Invalid XML at line $line: $problem", "$name: message");
      is($error->line_number, $line,                                 "$name: line_number");
    }
  }

  my $error = eval { SimpleDNSPlus::XML->parse('<a>'); 1 } ? undef : $@;
  my $line  = __LINE__ - 1;
  is($error->file, __FILE__, 'the error is placed in the file that asked');
  is($error->line, $line,    'and at its line, which is not the line of the XML');
  is("$error", "Invalid XML at line 1: <a> is not closed at ${\__FILE__} line $line.\n",
    'as a string');
  return;
}

sub captured_answers {
  my %read;
  for my $answer (@ANSWERS) {
    my ($server, $name, $label, $bytes) = @{$answer};
    my $root = eval { parse($bytes) };
    if (!$root) {
      fail("$server/$name: $label");
      diag($@);
      next;
    }

    # None of these answers has a comment, CDATA or a quote inside a value, so the marks
    # that begin elements and attributes can simply be counted in the bytes.
    my $markup     = $bytes =~ s/\A<[?]xml[^>]*[?]>//r;
    my $elements   = () = $markup =~ /<[[:alpha:]]/g;
    my $attributes = () = $markup =~ /\s[[:alnum:]]+="[^"]*"/g;
    is(count_elements($root),   $elements,   "$server/$name: $label: every element")   or next;
    is(count_attributes($root), $attributes, "$server/$name: $label: every attribute") or next;
    $read{$server}{ $root->name }++;
  }

  # The commands that answer in XML on each version, by the name of the root element.
  my @since_51 = qw(config status zonegroups zones zonestatus);
  my %expected = (
    '5.0'       => [qw(status zones)],
    '5.1'       => [sort @since_51, 'aliaszones'],
    '5.2'       => [sort @since_51, 'aliaszones'],
    '5.3'       => [sort @since_51, 'aliaszones'],
    '6.0'       => [sort @since_51, 'zoneversions'],
    '8.0'       => [sort @since_51, 'zoneversions'],
    '9.1-v1-on' => [qw(status zonegroups zones zonestatus zoneversions)],
  );
  is_deeply([sort keys %read], [sort keys %expected], 'the servers that answer in XML');
  for my $server (sort keys %expected) {
    is_deeply([sort keys %{ $read{$server} }],
      $expected{$server}, "$server: the kinds of answer read");
  }
  cmp_ok(scalar @ANSWERS, '>=', 200, 'no fewer answers than when this was written');
  return;
}

sub zone_lists {
  my @in_50 =
    qw(capture.test capture-bad.test capture-grp.test capture-sec.test capture-types.test xn--caf-dma.test);
  my $zones = parsed_answer('5.0', '06-v1-zone-lists', 'zone list, listtype=xml');
  is($zones->name, 'zones', '5.0: the root');
  is_deeply(names_of($zones->children('zone')), \@in_50, '5.0: the zone names, in order');
  is_deeply(
    ($zones->children)[3]->attributes,
    { name => 'capture-sec.test', type => 'secondary', primaryIP => '192.0.2.200', group => '0' },
    '5.0: the attributes of a secondary zone'
  );
  is($zones->child('zone')->attribute('suspended'),
    undef, '5.0: no "suspended" on a zone that is not');

  my $empty = parsed_answer('5.0', '03-v1-empty-lists', 'zone list, listtype=xml');
  is($empty->name,            'zones', '5.0: the root of an empty list');
  is(scalar $empty->children, 0,       '5.0: an empty list has no zones');
  is_deeply($empty->attributes, {}, '5.0: nor attributes');

  my @others =
    qw(capture.test capture-grp.test capture-sec.test capture-types.test xn--caf-dma.test);
  for my $server ('5.1', '5.2', '5.3', '6.0', '8.0') {
    for my $label ('zone list, format=xml', 'zone list, listtype=xml') {
      my $list = parsed_answer($server, '06-v1-zone-lists', $label);
      is_deeply(names_of($list->children('zone')), \@others, "$server: $label: the zone names");
    }
  }
  my $list_91 = parsed_answer('9.1-v1-on', '09-v1-zone-lists', 'zone list, listtype=xml');
  is_deeply(names_of($list_91->children('zone')), \@others, '9.1 with v1 on: the zone names');

  my $of_group = parsed_answer('5.3', '06-v1-zone-lists', 'zone list of group 4, listtype=xml');
  is_deeply(names_of($of_group->children), ['capture-grp.test'], '5.3: the zones of one group');
  is($of_group->child('zone')->attribute('group'),
    undef, '5.3: which are listed without their group');

  my $suspended = parsed_answer('8.0', '12-v1-suspend', 'zone list as XML, one zone suspended');
  my @flags     = map { $_->attribute('suspended') } $suspended->children('zone');
  is_deeply(\@flags, ['true', undef, undef, undef, undef], '8.0: only the suspended zone says so');
  return;
}

sub zone_groups_and_alias_zones {
  my %names = (
    '5.1'       => 'Capture',
    '5.2'       => 'Capture',
    '5.3'       => 'capture',
    '6.0'       => 'Capture',
    '8.0'       => 'Capture',
    '9.1-v1-on' => 'Capture'
  );
  for my $server (sort keys %names) {
    my $file   = $server eq '9.1-v1-on' ? '07-v1-zonegroups' : '04-v1-zonegroups';
    my $groups = parsed_answer($server, $file, 'zone group list as XML');
    is($groups->name, 'zonegroups', "$server: the root");
    is_deeply(
      names_of($groups->children('zonegroup')),
      ["$names{$server} group", "$names{$server} renamed"],
      "$server: the group names"
    );
    like($groups->child('zonegroup')->attribute('id'), qr/\A[1-9]\d*\z/, "$server: a group id");
  }

  for my $server ('5.1', '5.2', '5.3') {
    my $aliases = parsed_answer($server, '13-v1-aliases', 'alias zone list, format=xml');
    is($aliases->name,             'aliaszones',   "$server: the root");
    is($aliases->attribute('for'), 'capture.test', "$server: the zone the aliases are for");
    is_deeply(
      [map { $_->attributes } $aliases->children],
      [{ name => 'capture-alias.test', group => '0' }],
      "$server: the alias zones"
    );
  }
  return;
}

sub server_status {
  my @sections = qw(general InReq DropReq OutResp OutReq InResp);

  for my $server ('5.0', '5.1') {
    my $status = parsed_answer($server, '02-v1-status', 'status as XML');
    is($status->name, 'status', "$server: the root");
    is_deeply([map { $_->attribute('id') } $status->children('section')],
      \@sections, "$server: the sections");
    is($status->text, q{}, "$server: written on one line, with nothing between the sections");
    my ($state) =
      grep { $_->attribute('id') eq 'state' } $status->child('section')->children('item');
    is_deeply(
      $state->attributes,
      { id => 'state', text => 'Current state', value => '1', valueText => 'Running' },
      "$server: the state of the server"
    );
  }

  # 5.1 already counts the requests for the root that it drops, in words of its own.
  my %dropped_51 = map { $_->attribute('id') => $_->attribute('text') }
    (parsed_answer('5.1', '02-v1-status', 'status as XML')->children('section'))[2]->children;
  is($dropped_51{ignoreroot}, 'Ignored request for <root>', '5.1: a text with entities');

  # From 5.2 on the answer declares utf-16, is sent as UTF-8, and is laid out over lines
  # that end in CRLF.
  for my $server ('5.2', '5.3', '6.0', '8.0', '9.1-v1-on') {
    my $file   = $server eq '9.1-v1-on' ? '05-v1-status' : '02-v1-status';
    my $status = parsed_answer($server, $file, 'status as XML');
    is_deeply([map { $_->attribute('id') } $status->children('section')],
      \@sections, "$server: the sections");
    is($status->text, "\n  " x 7 . "\n",
      "$server: the line breaks between elements are line feeds");

    # The only text the server puts inside an element of this answer.
    my @per_second = split /,/, $status->child('ReqPerSec')->text;
    is(scalar @per_second, 60, "$server: one count of requests for each of 60 seconds");
    is(scalar(grep { !/\A\d+\z/ } @per_second), 0, "$server: every one of them a number");

    my %general = map { $_->attribute('id') => $_ } $status->child('section')->children('item');
    is($general{state}->attribute('valueText'), 'Running', "$server: the state of the server");
    like($general{uptime}->attribute('value'), qr/\A\d+\z/, "$server: the uptime");
    is($general{zones}->attribute('valueText'), undef, "$server: no text for a plain number");

    my %dropped = map { $_->attribute('id') => $_->attribute('text') }
      ($status->children('section'))[2]->children;
    is($dropped{ignoreroot},   'Ignored UDP request for <root>', "$server: a text with entities");
    is($dropped{ignoreudpany}, q{Ignored UDP 'ANY' request}, "$server: a text with apostrophes");
  }
  return;
}

sub zone_status {
  my %file_of = (
    '5.1' => 'capture.test.dns',
    '5.2' => 'capture.test.dns',
    '5.3' => 'capture.test.dns',
    '6.0' => q{-},
    '8.0' => q{-}
  );
  for my $server (sort keys %file_of) {
    my $status = parsed_answer($server, '07-v1-zone-details', 'status of capture.test');
    is($status->name, 'zonestatus', "$server: the root");
    is_deeply(
      $status->attributes,
      {
        name      => 'capture.test',
        file      => $file_of{$server},
        serial    => '2026010101',
        group     => '0',
        suspended => 'false',
        loaded    => 'true',
        type      => 'primary',
      },
      "$server: the status of a primary zone"
    );
    is(scalar $status->children, 0, "$server: nothing inside");
  }

  my $secondary = parsed_answer('9.1-v1-on', '10-v1-zone-details', 'status of capture-sec.test');
  is($secondary->attribute('type'),      'secondary',   '9.1 with v1 on: a secondary zone');
  is($secondary->attribute('primaryIP'), '192.0.2.200', '9.1 with v1 on: its primary server');
  is($secondary->attribute('serial'),    q{-}, '9.1 with v1 on: its serial, not known yet');
  is($secondary->attribute('lastRefresh'),
    '1970-01-01T00:00:00', '9.1 with v1 on: its last refresh');

  for my $server ('5.1', '5.2') {
    my $suspended = parsed_answer($server, '12-v1-suspend', 'status of a suspended zone');
    is($suspended->attribute('suspended'), 'true', "$server: a suspended zone");
  }
  return;
}

sub zone_versions {
  my %count = ('6.0' => 19, '8.0' => 19, '9.1-v1-on' => 18);
  for my $server (sort keys %count) {
    my $file     = $server eq '9.1-v1-on' ? '17-v1-versions' : '14-v1-versions';
    my $versions = parsed_answer($server, $file, 'stored versions of a zone');
    is($versions->name,              'zoneversions', "$server: the root");
    is($versions->attribute('zone'), 'capture.test', "$server: the zone");

    my @versions = $versions->children('version');
    is(scalar @versions, $count{$server}, "$server: the number of versions");
    is_deeply(
      [map { $_->attribute('current') } @versions],
      [('false') x ($count{$server} - 1), 'true'],
      "$server: only the last one is current"
    );
    is($versions[0]->attribute('serial'), '2026010101', "$server: the first serial");
    is(
      $versions[0]->attribute('description'),
      'Zone added through HTTP API (v. 1)',
      "$server: a description"
    );
    is(
      $versions[1]->attribute('description'),
      q{Zone updated by HTTP API v. 1 'addrecord' command},
      "$server: a description with apostrophes"
    );
    like($versions[0]->attribute('timeutc'), qr/\A2026-12-\d\dT\d\d:\d\d:\d\d\z/,
      "$server: a time");
  }
  return;
}

sub configuration {
  my %version = (
    '5.1' => '5.1.138.0',
    '5.2' => '5.2.129.0',
    '5.3' => '5.3.104.0',
    '6.0' => '6.0.120.0',
    '8.0' => '8.0.110.0'
  );
  for my $server (sort keys %version) {
    my $config = parsed_answer($server, '15-v1-misc', 'configuration');
    is($config->name,                 'config',          "$server: the root");
    is($config->attribute('Version'), $version{$server}, "$server: the version");
    is(
      $config->attribute('GUIPort'),
      $server lt '6' ? '53053' : undef,
      "$server: the port of the old user interface"
    );
    is($config->attribute('version'), undef, "$server: attribute names are case sensitive");

    my $dns = $config->child('DNS');
    is($dns->child('Inbound')->attribute('Port'), '53', "$server: an option two levels down");
    is_deeply($dns->child('Forwarding')->attributes, {}, "$server: an element with nothing in it");
    is($dns->child('Misc')->attribute('BINDVerTXT'), q{}, "$server: an empty attribute");

    my $trusted = $dns->child('ResponseFiltering')->child('Trusted');
    is_deeply(
      [map { $_->text } $trusted->children('ip')],
      ['127.0.0.1', '::1'],
      "$server: the text of elements"
    );
    is_deeply(
      [map { $_->name } $trusted->children],
      [qw(subnet ip subnet subnet ip subnet subnet)],
      "$server: elements of two kinds keep their order"
    );
    is_deeply(
      ($trusted->children('subnet'))[0]->attributes,
      { ip => '10.0.0.0', masksize => '8' },
      "$server: the attributes of a repeated element"
    );
    is(
      $config->child('Log')->child('Files')->attribute('Path'),
      'C:\ProgramData\JH Software\Simple DNS Plus\LogFiles',
      "$server: a Windows path"
    );
    is($config->child('HTTPAPI')->attribute('Enabled'), 'true', "$server: the HTTP API is on");
  }

  my $config_80 = parsed_answer('8.0', '15-v1-misc', 'configuration');
  is($config_80->child('HTTPAPI')->attribute('EnableV1'),
    'true', '8.0: the option that turns API v. 1 on');
  my $config_60 = parsed_answer('6.0', '15-v1-misc', 'configuration');
  is($config_60->child('HTTPAPI')->attribute('EnableV1'),
    undef, '6.0: which older versions do not have');
  return;
}
