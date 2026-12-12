package SimpleDNSPlus::XML;

use 5.014;
use strict;
use warnings;

use Encode ();
use SimpleDNSPlus::Error::Invalid;
use SimpleDNSPlus::Error::Parse;
use SimpleDNSPlus::XML::Element;

our $VERSION = '4.00';

my $NAME   = qr/(?:[^\W\d]|:)[\w:.\-]*/;
my %ENTITY = (amp => q{&}, lt => q{<}, gt => q{>}, quot => q{"}, apos => q{'});

# All the white space XML has, once every line break is a line feed. \s would also take
# characters such as the no-break space, which are text.
my $SPACE = qr/[\x20\t\n]/;

# The code points XML 1.0 allows in a document.
my @CHARACTER_RANGES =
  ([0x9, 0xA], [0xD, 0xD], [0x20, 0xD7FF], [0xE000, 0xFFFD], [0x1_0000, 0x10_FFFF]);
my $NOT_A_CHARACTER = do {
  my $allowed = join q{}, map { sprintf '\x{%X}-\x{%X}', @{$_} } @CHARACTER_RANGES;
  qr/[^$allowed]/;
};

# What a document is mostly made of, each with what is done about it.
my @MARKUP = (
  [qr/\G<($NAME)/,          \&_open_element],
  [qr/\G([^<]+)/,           \&_add_text],
  [qr{\G</($NAME)$SPACE*>}, \&_close_element],
);

# The parts that run from one fixed text to another with anything in between: how each
# begins and ends, what it is called, and what is done with its content.
my @SECTIONS = (
  ['<!--',      '-->', 'a comment',                \&_skip],
  ['<?',        '?>',  'a processing instruction', \&_skip],
  ['<![CDATA[', ']]>', 'a CDATA section',          \&_add_cdata],
);

sub parse {
  my ($class, $bytes) = @_;
  my $text = _decode(_as_bytes($bytes));

  # A reader has to take every kind of line break as a line feed (XML 1.0, section 2.11).
  $text =~ s/\r\n?/\n/g;

  # Nearly every answer is plain ASCII, and such text is stored here one byte to a character:
  # before Perl 5.20, stepping through a long text stored as UTF-8 takes longer the further
  # in it gets. Text with other characters stays as UTF-8 even where bytes would do, so that
  # code without the unicode_strings feature still sees its accented letters as letters.
  utf8::downgrade($text) if $text !~ /[^\x00-\x7F]/;

  my $parser = { text => \$text, open => [], root => undef };
  _fail($parser, $-[0], 'a character that XML does not allow') if $text =~ $NOT_A_CHARACTER;
  _read_markup($parser);

  my $unclosed = $parser->{open}[-1];
  _fail($parser, $unclosed->{offset}, "<$unclosed->{name}> is not closed") if $unclosed;
  _fail($parser, length $text,        'there is no root element')          if !$parser->{root};
  return $parser->{root};
}

# Decoded text cannot be told apart from bytes once it holds only narrow characters, but
# text with a wide one is surely not what a server sent.
sub _as_bytes {
  my ($bytes) = @_;
  my $copy = $bytes // q{};
  return $copy if utf8::downgrade($copy, 1);
  return SimpleDNSPlus::Error::Invalid->throw(
    message  => 'The XML reader takes the bytes of an answer, not text that was decoded already',
    argument => 'bytes',
  );
}

# The encoding is read from the bytes and never from the XML declaration: the server's
# status answer declares utf-16 and is sent as UTF-8.
sub _decode {
  my ($bytes) = @_;
  my ($text, $problem) =
      $bytes =~ /\A(?:\xFF\xFE|<\0)/ ? _decode_utf16($bytes, 'v*')
    : $bytes =~ /\A(?:\xFE\xFF|\0<)/ ? _decode_utf16($bytes, 'n*')
    :                                  _decode_utf8($bytes);
  _fail_at_line(1 + ($text =~ tr/\n//), $problem) if $problem;

  $text =~ s/\A\x{FEFF}//;
  return $text;
}

sub _decode_utf8 {
  my ($bytes) = @_;

  # Decoding stops at the first wrong byte and leaves the rest in place, which tells where.
  my $text = Encode::decode('UTF-8', $bytes, Encode::FB_QUIET);
  return ($text, length $bytes ? 'the bytes are not valid UTF-8' : undef);
}

# Encode is not asked to do this because of what it does with half a surrogate pair: it
# dies with a plain message before Perl 5.26 and quietly writes U+FFFD in its place after.
# Here the half is kept, for the check on characters to refuse it and say where it is.
sub _decode_utf16 {
  my ($bytes, $code_units) = @_;
  my $text = join q{}, map { chr } unpack $code_units, $bytes;
  $text =~ s{([\x{D800}-\x{DBFF}])([\x{DC00}-\x{DFFF}])}
            {chr 0x1_0000 + ((ord($1) - 0xD800) << 10) + (ord($2) - 0xDC00)}ge;
  my $is_cut = length($bytes) % 2;
  return ($text, $is_cut ? 'the UTF-16 text ends in the middle of a character' : undef);
}

sub _read_markup {
  my ($parser) = @_;
  my $text     = $parser->{text};
  my $length   = length ${$text};
  pos(${$text}) = 0;

  while ((my $offset = pos ${$text}) < $length) {
    _read_one($parser, $offset) or _read_section($parser, $offset);
  }
  return;
}

sub _read_one {
  my ($parser, $offset) = @_;
  my $text = $parser->{text};
  for my $markup (@MARKUP) {
    my ($pattern, $handler) = @{$markup};
    if (${$text} =~ /$pattern/gc) {
      $handler->($parser, $offset, $1);
      return 1;
    }
  }
  return 0;
}

sub _read_section {
  my ($parser, $offset) = @_;
  my $text = $parser->{text};
  for my $section (@SECTIONS) {
    my ($opening, $closing, $called, $handler) = @{$section};
    next if substr(${$text}, $offset, length $opening) ne $opening;

    my $content_offset = $offset + length $opening;
    my $end = index ${$text}, $closing, $content_offset;
    _fail($parser, $offset, "$called is not closed") if $end < 0;

    $handler->($parser, $offset, substr ${$text}, $content_offset, $end - $content_offset);
    pos(${$text}) = $end + length $closing;
    return;
  }

  my $is_doctype = substr(${$text}, $offset, length '<!DOCTYPE') eq '<!DOCTYPE';
  return _fail($parser, $offset, $is_doctype ? 'a DOCTYPE is not supported' : 'malformed markup');
}

sub _skip { return }

sub _add_cdata {
  my ($parser, $offset, $data) = @_;
  _innermost($parser, $offset)->{text} .= $data;
  return;
}

sub _add_text {
  my ($parser, $offset, $raw) = @_;
  my ($leading_space) = $raw =~ /\A($SPACE*)/;
  my $is_blank = length $leading_space == length $raw;
  return if $is_blank && !@{ $parser->{open} };

  my $element = _innermost($parser, $offset + length $leading_space);
  $element->{text} .= _expand($parser, $offset, $raw);
  return;
}

sub _innermost {
  my ($parser, $offset) = @_;
  my $element = $parser->{open}[-1];
  _fail($parser, $offset, 'text outside the root element') if !$element;
  return $element;
}

sub _open_element {
  my ($parser, $offset, $name) = @_;
  my $text = $parser->{text};
  _fail($parser, $offset, 'more than one root element') if $parser->{root};

  my %attributes;
  while (${$text} =~ /\G$SPACE+($NAME)$SPACE*=$SPACE*(?:"([^<"]*)"|'([^<']*)')/gc) {
    my ($attribute, $value) = ($1, $2 // $3);
    _fail($parser, $-[1], "<$name> has the attribute '$attribute' twice")
      if exists $attributes{$attribute};

    # The value ends one character before the place the match ended, at its closing quote.
    # That is where its offset comes from, and not from @-, which in text with characters
    # outside Latin-1 is counted from the start of the document each time it is read.
    my $value_offset = pos(${$text}) - 1 - length $value;

    # Line breaks and tabs typed inside a value count as spaces (XML 1.0, section 3.3.3);
    # those written as character references, expanded after this, are kept.
    $attributes{$attribute} = _expand($parser, $value_offset, $value =~ tr/\t\n/  /r);
  }
  my $closes_itself = ${$text} =~ m{\G$SPACE*/>}gc;
  _fail($parser, pos ${$text}, "the tag <$name> is malformed")
    if !$closes_itself && ${$text} !~ /\G$SPACE*>/gc;

  push @{ $parser->{open} },
    { name => $name, attributes => \%attributes, children => [], text => q{}, offset => $offset };
  _finish_innermost($parser) if $closes_itself;
  return;
}

sub _close_element {
  my ($parser, $offset, $name) = @_;
  my $element = $parser->{open}[-1];
  _fail($parser, $offset, "</$name> closes nothing")            if !$element;
  _fail($parser, $offset, "</$name> closes <$element->{name}>") if $element->{name} ne $name;
  _finish_innermost($parser);
  return;
}

sub _finish_innermost {
  my ($parser) = @_;
  my $element  = SimpleDNSPlus::XML::Element->new(%{ pop @{ $parser->{open} } });
  my $parent   = $parser->{open}[-1];
  if ($parent) { push @{ $parent->{children} }, $element }
  else         { $parser->{root} = $element }
  return;
}

sub _expand {
  my ($parser, $offset, $raw) = @_;
  return $raw if index($raw, q{&}) < 0;
  $raw =~ s{&(?:[#]([0-9]{1,7})|[#]x([[:xdigit:]]{1,6})|(\w+));|&}
           {_reference($parser, $offset + $-[0], $1, $2, $3)}ge;
  return $raw;
}

sub _reference {
  my ($parser, $offset, $decimal, $hexadecimal, $name) = @_;
  if (defined $name) {
    _fail($parser, $offset, "the entity &$name; is not known") if !exists $ENTITY{$name};
    return $ENTITY{$name};
  }
  my $code = defined $hexadecimal ? hex $hexadecimal : $decimal;
  _fail($parser, $offset, q{an '&' that does not begin a reference}) if !defined $code;
  _fail($parser, $offset, 'a reference to a character that XML does not allow')
    if !grep { $code >= $_->[0] && $code <= $_->[1] } @CHARACTER_RANGES;
  return chr $code;
}

sub _fail {
  my ($parser, $offset, $problem) = @_;
  my $line = 1 + (substr(${ $parser->{text} }, 0, $offset) =~ tr/\n//);
  return _fail_at_line($line, $problem);
}

sub _fail_at_line {
  my ($line, $problem) = @_;
  return SimpleDNSPlus::Error::Parse->throw(
    message     => "Invalid XML at line $line: $problem",
    line_number => $line,
  );
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::XML - Reader for the XML answers of the server

=head1 SYNOPSIS

  use SimpleDNSPlus::XML;

  # <?xml version="1.0"?><zones><zone name="example.com" type="primary" group="0" />...
  my $zones = SimpleDNSPlus::XML->parse($response->bytes);

  for my $zone ($zones->children('zone')) {
    say $zone->attribute('name'), ' is ', $zone->attribute('type');
  }

=head1 DESCRIPTION

The command style API of Simple DNS Plus (HTTP API v. 1) answers some commands in XML: the
lists of zones, zone groups and alias zones, the status of the server and of a zone, the
stored versions of a zone and the configuration. This module reads those answers into a
tree of L<SimpleDNSPlus::XML::Element> objects. It is used by L<SimpleDNSPlus> itself, and
is small because those answers are simple; it is not a general XML parser.

What it reads:

=over

=item *

Elements, with their attributes in either kind of quotes, their text and the elements
inside them.

=item *

The references C<&lt;>, C<&gt;>, C<&amp;>, C<&quot;> and C<&apos;>, and those to a
character by its number, such as C<&#233;> and C<&#xE9;>.

=item *

CDATA sections, whose content is added to the text of the element as it is.

=item *

Comments, processing instructions and the XML declaration, which are skipped.

=back

What it refuses, with a L<SimpleDNSPlus::Error::Parse>:

=over

=item *

Anything that is not well formed: a tag that is not closed or is closed by another, an
attribute written twice, text outside the root element, a second root element, a reference
that does not exist, a character XML does not allow, or nothing at all.

=item *

A document type declaration (C<DOCTYPE>). The entities one may define are therefore never
read, expanded or fetched.

=back

Namespaces are not interpreted: a prefix stays in the name of the element or attribute.

=head2 Encoding

The answer is given as the bytes the server sent, and the text in the tree is decoded. The
encoding is found in the bytes themselves: UTF-16 if they begin with its byte order mark or
show its pattern of zero bytes, UTF-8 otherwise. What the XML declaration says is ignored,
because the server cannot be trusted there: its status answer declares C<utf-16> and is
sent as UTF-8.

=head2 Line breaks and spaces

Every kind of line break is read as a line feed. A line break or a tab typed inside an
attribute value is read as a space. Text is otherwise kept as written, including the white
space between elements.

=head1 METHODS

=head2 parse

  my $root = SimpleDNSPlus::XML->parse($bytes);

Reads an XML document and returns its root element, a L<SimpleDNSPlus::XML::Element>,
through which the rest is reached.

It dies with a L<SimpleDNSPlus::Error::Parse> if the document cannot be read. The error
says what is wrong and at which line of the document, which is also in its C<line_number>.

It dies with a L<SimpleDNSPlus::Error::Invalid> if it is given text that was decoded
already and holds characters that do not fit in a byte.

=head1 SEE ALSO

L<SimpleDNSPlus::XML::Element>, for what can be asked of the tree.

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
