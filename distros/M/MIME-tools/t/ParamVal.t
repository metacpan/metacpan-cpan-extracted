use strict;
use warnings;
use Test::Deep;
use Test::More tests => 48;

use MIME::Field::ContType;
use MIME::Field::ParamVal;
use MIME::WordDecoder;

use Encode;

# catch any warnings the test calls below may emit
my @warnings;
$SIG{__WARN__} = sub { push @warnings, @_ };

# Trivial test
{
	my $field = Mail::Field->new('Content-type');

	isa_ok( $field, 'MIME::Field::ParamVal');
	isa_ok( $field, 'Mail::Field');

	$field->param('_', 'stuff');
	$field->param('answer', 42);

	is( $field->stringify, 'stuff; answer="42"', 'Object stringified to expected value');
}

# Test for CPAN RT #34451
{
	my $header = 'stuff; answer*=utf-8\'\'%c3%be%20%c3%bf';

	my $field = Mail::Field->new('Content-type');
	$field->parse( $header );
	is( $field->param('_'), 'stuff', 'Got body of header');

	# We get it back in UTF-8!
	my $expected = pack('CCCCC', 0xc3, 0xbe, 0x20, 0xc3, 0xbf);
	my $wd = supported MIME::WordDecoder 'UTF-8';

	is( encode('utf8', $wd->decode($field->param('answer'))), $expected, 'answer param was unpacked correctly');
}

# Test for CPAN RT #105455
{
	my $header = 'attachment; filename=wookie.zip size=3; junk=cabbage';

	my $field = Mail::Field->new('Content-type');
	$field->parse( $header );
	is( $field->param('_'), 'attachment', 'Got body of header');
	is ($field->param('filename'), 'wookie.zip', 'Got correct filename');
	is ($field->param('junk'), 'cabbage', 'Got correct final param');

	$header = 'attachment; filename="wookie.zip size=3"';

	$field = Mail::Field->new('Content-type');
	$field->parse( $header );
	is( $field->param('_'), 'attachment', 'Got body of header');
	is ($field->param('filename'), 'wookie.zip size=3', 'Got correct filename');

	$header = 'attachment; filename="wookie.zip;x=1"; (crap); (more_crap) adhesive=glueme';

	$field = Mail::Field->new('Content-type');
	$field->parse( $header );
	is( $field->param('_'), 'attachment', 'Got body of header');
	is ($field->param('filename'), 'wookie.zip;x=1', 'Got correct filename');
	is ($field->param('adhesive'), 'glueme', 'Got correct final parameter');
}

# CRLF folding inside a quoted value is a legal unfold and must not leave
# a stray \r in the value; a bare CR is data that other readers keep or
# treat as a line break, so strip it but flag the field
{
	my $p = MIME::Field::ParamVal->parse_params("attachment; filename=\"evil\r\n .exe\"");
	is( $p->{filename}, 'evil .exe', 'CRLF fold inside a quoted value unfolds cleanly');
	ok( !$p->{'@bare_cr'}, '... and stays unflagged');

	$p = MIME::Field::ParamVal->parse_params("attachment; filename=\"evil\r .exe\"");
	is( $p->{filename}, 'evil .exe', 'Bare CR in a quoted value is stripped');
	ok( $p->{'@bare_cr'}, '... but the field is flagged');
}

# Junk containing '=' between parameters hides a parameter from readers
# that split on ';': mark the list as unparsed
{
	my $p = MIME::Field::ParamVal->parse_params('attachment; foo=bar filename="evil.exe"; name="ok.doc"');
	ok( $p->{'@unparsed_parameters'}, 'Hidden param=value between parameters is flagged');
}

# Text directly after a value (FIRST or parameter) that is not
# comment/whitespace extends the value for readers that split on ';':
# mark the list as unparsed
{
	my $p = MIME::Field::ParamVal->parse_params('attachment; filename=a=b');
	ok( $p->{'@unparsed_parameters'}, 'Unquoted value followed by = is flagged');

	$p = MIME::Field::ParamVal->parse_params('multipart/mixed; boundary=----=_Part_1');
	ok( $p->{'@unparsed_parameters'}, 'Unquoted boundary followed by junk is flagged');

	$p = MIME::Field::ParamVal->parse_params('attachment; filename=a b.txt; charset=utf-8');
	ok( $p->{'@unparsed_parameters'}, 'Value followed by junk before the next parameter is flagged');

	$p = MIME::Field::ParamVal->parse_params('text/plain junk; charset=utf-8');
	ok( $p->{'@unparsed_parameters'}, 'Junk after the first value is flagged');

	# negative controls: one per false-positive class
	ok( !MIME::Field::ParamVal->parse_params('attachment; filename="a b.txt"')->{'@unparsed_parameters'},
		'Quoted value with spaces stays clean');
	ok( !MIME::Field::ParamVal->parse_params('attachment; filename=a (comment); charset=utf-8')->{'@unparsed_parameters'},
		'Comment after a value stays clean');
	ok( !MIME::Field::ParamVal->parse_params('text/plain; junk')->{'@unparsed_parameters'},
		'Bare token after a separator stays clean');
}

# Junk at the other parse sites (before the type, after a ';', around '=',
# where parsing gave up) can mislead readers that split on ';' or '=',
# count quotes, or strip comments: one case per site/rule
{
	my %flagged = map { $_ => (MIME::Field::ParamVal->parse_params($_)->{'@unparsed_parameters'} ? 1 : 0) } (
		'text/plain; (a (b) c) charset=us-ascii',			# nested comment, parameter lost
		'text/plain; x=y; "junk',					# odd quote where parsing gave up
		'attachment; filename="ok.txt"; (open comment',			# open comment where parsing gave up
		'attachment; filename="unterminated',				# truncated quoted value
	);
	cmp_deeply(\%flagged, { map { $_ => 1 } keys %flagged },
		'Junk at every parse site is flagged');

	my %clean = map { $_ => (MIME::Field::ParamVal->parse_params($_)->{'@unparsed_parameters'} ? 1 : 0) } (
		'text/plain; charset=utf-8; name="ok.doc"',			# clean parameters
		'text/plain (plain comment); charset=us-ascii',			# balanced comment without '='
		'attachment; filename="a\\b.pdf"',				# backslash inside a quoted value
		'text/plain; charset=us-ascii (Plain text)',			# RFC 2045 5.1.1 legal trailing comment
		'text/plain (hidden=x); charset=us-ascii',			# comment holding '=' before the type
		'text/plain; (hidden=x) charset=us-ascii',			# comment holding '=' after a ';'
		'text/plain; charset (hidden=x) = us-ascii',			# comment holding '=' around '='
		'application/octet-stream; name="ok.doc" (backup\) ; filename="evil.exe"',	# quoted-pair in comment
	);
	cmp_deeply(\%clean, { map { $_ => 0 } keys %clean },
		'Clean fields stay unlabelled');

	# RFC-conformant comments whose content could be read differently
	# by readers that split on ';' or '=', count quotes, or strip
	# comments with flat patterns: suspicious, but not unparsed
	my %suspicious = map { $_ => (MIME::Field::ParamVal->parse_params($_)->{'@suspicious_comments'} ? 1 : 0) } (
		'text/plain (hidden=x); charset=us-ascii',			# comment holding '=' before the type
		'text/plain; (hidden=x) charset=us-ascii',			# comment holding '=' after a ';'
		'text/plain; charset (hidden=x) = us-ascii',			# comment holding '=' around '='
		'application/octet-stream; name="ok.doc" (backup\) ; filename="evil.exe"',	# quoted-pair in comment
		'text/plain; (a;b) charset=us-ascii',				# comment holding ';'
		'text/plain; (a"b) charset=us-ascii',				# comment holding '"'
		'text/plain; (a (b) c) charset=us-ascii',			# nested comment
	);
	cmp_deeply(\%suspicious, { map { $_ => 1 } keys %suspicious },
		'Suspicious comment content is flagged');

	my %not_suspicious = map { $_ => (MIME::Field::ParamVal->parse_params($_)->{'@suspicious_comments'} ? 1 : 0) } (
		'text/plain; charset=utf-8; name="ok.doc"',			# clean parameters
		'text/plain (plain comment); charset=us-ascii',			# balanced comment without '='
		'attachment; filename="a\\b.pdf"',				# backslash inside a quoted value
		'text/plain; charset=us-ascii (Plain text)',			# RFC 2045 5.1.1 legal trailing comment
		'text/plain; x=y; "junk',					# odd quote, no comment
		'attachment; filename="ok.txt"; (open comment',			# open comment
		'attachment; filename="unterminated',				# truncated quoted value
	);
	cmp_deeply(\%not_suspicious, { map { $_ => 0 } keys %not_suspicious },
		'Fields without suspicious comments stay unsuspicious');
	is( MIME::Field::ParamVal->parse_params('text/plain; charset=us-ascii (Plain text)')->{charset},
		'us-ascii', 'RFC 2045 legal trailing comment still parses');
}

# Repeated parameters: identical values are benign, as are values that
# differ only in case for the parameters whose values are case-insensitive
# per their defining RFC (see %case_insensitive_parameters in ParamVal);
# boundary is exempt: any repeated boundary tag stays flagged
{
	my %dup = map { $_ => MIME::Field::ParamVal->parse_params($_)->{'@duplicate_parameters'} } (
		'text/plain; charset=UTF-8; charset=UTF-8',				# identical values
                'application/octet-stream; filename="=?ISO-8859-1?Q?=E9=E9n?="; filename="=?UTF-8?Q?=C3=A9=C3=A9n?="',  # Identical values AFTER decoding
                'application/octet-stream; filename="=?ISO-8859-1?Q?=E9=E9n?="; filename*0="=?UTF-8?Q?=C3=A9?="; filename*1="=?ISO-8859-1?Q?=E9n?="',  # RFC 2231 sections without charset are literal: values differ
                "application/octet-stream; filename=\"=?ISO-8859-1?Q?=E9=E9n?=\"; filename*0*=iso-8859-1''%E9%E9n",  # RFC 2231 charset vs plain encoded word: equal after decoding
                "application/octet-stream; filename=\"\xC3\xA9n\"; filename=\"=?UTF-8?Q?=C3=A9n?=\"",  # raw UTF-8 vs encoded word: equal after decoding
		'text/plain; charset=UTF-8; charset=utf-8',				# case-insensitive value
		'text/plain; charset=UTF-8; charset=utf-8; x-foo=1; x-foo=2',		# benign dup must not mask a differing dup
		'multipart/mixed; boundary="a"; boundary="a"',			# boundary repeats stay flagged
	);
	cmp_deeply(\%dup, {
		'text/plain; charset=UTF-8; charset=UTF-8' => undef,
                'application/octet-stream; filename="=?ISO-8859-1?Q?=E9=E9n?="; filename="=?UTF-8?Q?=C3=A9=C3=A9n?="' => undef,
                'application/octet-stream; filename="=?ISO-8859-1?Q?=E9=E9n?="; filename*0="=?UTF-8?Q?=C3=A9?="; filename*1="=?ISO-8859-1?Q?=E9n?="' => ['filename'],
                "application/octet-stream; filename=\"=?ISO-8859-1?Q?=E9=E9n?=\"; filename*0*=iso-8859-1''%E9%E9n" => undef,
                "application/octet-stream; filename=\"\xC3\xA9n\"; filename=\"=?UTF-8?Q?=C3=A9n?=\"" => undef,
		'text/plain; charset=UTF-8; charset=utf-8' => undef,
		'text/plain; charset=UTF-8; charset=utf-8; x-foo=1; x-foo=2' => ['x-foo'],
		'multipart/mixed; boundary="a"; boundary="a"' => ['boundary'],
        }, 'Benign and reported duplicates');
}

# values that cannot be decoded (invalid UTF-8, unknown charset) are
# flagged as unparsed; the duplicate is reported unless the two raw
# values are byte-identical
{
	my $p = MIME::Field::ParamVal->parse_params("application/octet-stream; filename=\"\xE9n\"; filename=\"=?ISO-8859-1?Q?=E9n?=\"");
	ok( $p->{'@unparsed_parameters'}, 'Undecodable raw 8-bit duplicate is unparsed');
	cmp_deeply($p->{'@duplicate_parameters'}, ['filename'], '... and reported as a duplicate');

	$p = MIME::Field::ParamVal->parse_params("application/octet-stream; filename=\"\xE9n\"; filename=\"\xE9n\"");
	ok( $p->{'@unparsed_parameters'}, 'Byte-identical undecodable duplicate is unparsed');
	cmp_deeply($p->{'@duplicate_parameters'}, undef, '... but not reported as a duplicate');

	$p = MIME::Field::ParamVal->parse_params('application/octet-stream; filename="=?x-crazy?Q?abc?="; filename="=?x-crazy?Q?abc?="');
	ok( $p->{'@unparsed_parameters'}, 'Duplicate with unknown charset is unparsed');
	cmp_deeply($p->{'@duplicate_parameters'}, undef, '... identical unknown-charset values are not a duplicate');
}

# values with bytes invalid for their declared charset cannot be decoded
# either: they are flagged as unparsed, and the duplicate is reported
{
	my $p = MIME::Field::ParamVal->parse_params('application/octet-stream; filename="=?utf-8?Q?ok?="; filename*0*=utf-8\'\'%FFn');
	ok( $p->{'@unparsed_parameters'}, 'Bytes invalid for a declared charset are unparsed');
	cmp_deeply($p->{'@duplicate_parameters'}, ['filename'], '... and the pair is reported as a duplicate');

	# a value holding the literal text \xFF must not collide with one
	# holding the invalid byte 0xFF: the latter cannot be decoded
	$p = MIME::Field::ParamVal->parse_params('application/octet-stream; filename="=?UTF-8?Q?=5Cx=46=46?="; filename="=?UTF-8?Q?=FF?="');
	ok( $p->{'@unparsed_parameters'}, 'Invalid byte under a declared charset is flagged despite a \xFF-text twin');
	cmp_deeply($p->{'@duplicate_parameters'}, ['filename'], '... and the pair is reported as a duplicate');
}

# RFC 2231 section numbers: a non-numeric section number is not a
# duplicate but an unparseable section; leading zeros are ignored, so
# "0" and "00" are the same section
{
	my $p = MIME::Field::ParamVal->parse_params('text/plain; x*y=1');
	ok( $p->{'@unparsed_parameters'}, 'Non-numeric RFC 2231 section is unparsed');
	ok( !$p->{'@duplicate_parameters'}, '... and not a duplicate');

	$p = MIME::Field::ParamVal->parse_params('multipart/mixed; boundary*1="abc"');
	ok( $p->{'@unparsed_parameters'}, 'Gapped RFC 2231 sections are unparsed');

	$p = MIME::Field::ParamVal->parse_params('text/plain; x*0=/tmp');
	ok( $p->{'@unparsed_parameters'}, 'Non-token RFC 2231 value is unparsed');

	$p = MIME::Field::ParamVal->parse_params('multipart/mixed; boundary*0="abc"; boundary*01="def"');
	ok( !$p->{'@unparsed_parameters'}, 'Leading-zero RFC 2231 section is accepted');

	$p = MIME::Field::ParamVal->parse_params('multipart/mixed; boundary*0="abc"; boundary*00="def"');
	cmp_deeply($p->{'@duplicate_parameters'}, ['boundary'], 'RFC 2231 section "00" collides with section 0');
}

is_deeply(\@warnings, [], 'Parsing emits no warnings');
