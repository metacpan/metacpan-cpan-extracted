#!/usr/bin/perl -w
use strict;
use warnings;
use Test::Deep;
use Test::More tests => 76;

use MIME::Entity;
use MIME::Head;
use MIME::Parser;
use lib qw( ./t );

my $parser = MIME::Parser->new();
$parser->output_to_core(1);

my $entity = $parser->parse_open('testmsgs/double-boundary.msg');
my $ans = $entity->head->mime_attr('content-type.@duplicate_parameters');
cmp_deeply($ans, ['boundary'], 'Duplicate "boundary" parameter was detected in bad message');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in bad message');
ok($entity->ambiguous_content(), 'Entity method matches parser method');
$entity = $parser->parse_open('testmsgs/attachment-filename-encoding-UTF8.msg');
$ans  = $entity->head->mime_attr('content-type.@duplicate_parameters');
ok(!defined($ans), 'No duplicate "boundary" parameter was detected in good message');
ok(!$parser->ambiguous_content(), 'Ambiguous content was not detected in good message');
ok(!$entity->ambiguous_content(), 'Entity method matches parser method');

$entity = $parser->parse_open('testmsgs/double-content-type.msg');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with two Content-Type headers');
ok($entity->ambiguous_content(), 'Entity method matches parser method');

$entity = $parser->parse_open('testmsgs/double-content-transfer-encoding.msg');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with two Content-Transfer-Encoding headers');
ok($entity->ambiguous_content(), 'Entity method matches parser method');

$entity = $parser->parse_open('testmsgs/double-content-disposition.msg');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with two Content-Disposition headers');
ok($entity->ambiguous_content(), 'Entity method matches parser method');
ok(!$entity->head->ambiguous_content(), 'Ambiguous content is not in top-level part');
ok(!$entity->parts(0)->head->ambiguous_content(), '... or the first sub-part');
ok($entity->parts(1)->head->ambiguous_content(), '... but it is in the second sub-part');
$entity = $parser->parse_open('testmsgs/double-content-id.msg');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with two Content-Id headers');
ok($entity->ambiguous_content(), 'Entity method matches parser method');

### Identical duplicate singleton header lines are ignored: if all lines of a
### header that should appear only once are equal after unfolding and
### whitespace trimming, every reader derives the same value, so there is no
### ambiguity.  Differing duplicates are still flagged.
sub parse_raw {
    my ($line1, $line2) = @_;
    my $raw = "From: x\@example.org\nTo: y\@example.org\nMIME-Version: 1.0\n" .
              "$line1\n$line2\n\n" .
              "--bar\nContent-Type: text/plain\n\nhi\n--bar--\n";
    open my $fh, '<', \$raw or die "open: $!";
    my $parser = MIME::Parser->new();
    $parser->output_to_core(1);
    my $entity = $parser->parse($fh) or die "parse: $!";
    return $entity->ambiguous_content();
}

ok(!parse_raw('Content-Type: multipart/mixed; boundary="bar"',
              'Content-Type: multipart/mixed; boundary="bar"'),
   'Identical duplicate Content-Type lines are not ambiguous');
ok(!parse_raw('Content-Disposition: attachment; filename="a.pdf"',
              'Content-Disposition: attachment; filename="a.pdf"'),
   'Identical duplicate Content-Disposition lines are not ambiguous');
ok(!parse_raw('Content-Type: multipart/mixed; boundary="bar"',
              "Content-Type: multipart/mixed;\n boundary=\"bar\""),
   'Duplicate lines equal after unfolding are not ambiguous');
ok(!parse_raw('Content-Type: multipart/mixed; boundary="bar"',
              'Content-Type:  multipart/mixed; boundary="bar" '),
   'Duplicate lines equal after whitespace trimming are not ambiguous');
ok(!parse_raw('Content-Disposition: inline', 'Content-Disposition: inline'),
   'Identical duplicate Content-Disposition: inline lines are not ambiguous');
ok(parse_raw('Content-Type: multipart/mixed; boundary="bar"',
             "Content-Type: multipart/mixed;\n  boundary=\"bar\""),
   'Duplicate lines with differing fold whitespace are still ambiguous');
ok(parse_raw('Content-Type: multipart/mixed; boundary="bar"',
             'Content-Type: multipart/mixed; boundary="BAR"'),
   'Differing duplicate Content-Type lines are still ambiguous');

$entity = $parser->parse_open('testmsgs/double-content-disposition-param.msg');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with duplicated Content-Disposition parameters');
ok($entity->ambiguous_content(), 'Entity method matches parser method');

### Now create an entity with ambiguous content
$entity = MIME::Entity->build(From => 'x@example.org',
                              To   => 'y@example.org',
                              'Content-Disposition' => 'attachment; filename="foo"; filename="bar"',
                              Type => 'text/plain',
                              Data => ['Hello, world!']);
ok($entity->ambiguous_content(), 'Newly-built entity correctly detects ambiguous content');

$entity = $parser->parse_open('testmsgs/triple-boundary-one-empty.msg');
$ans = $entity->head->mime_attr('content-type.@duplicate_parameters');
cmp_deeply($ans, ['boundary'], 'Duplicate "boundary" parameter was detected in bad message');
$ans = $entity->head->mime_attr('content-type.@empty_parameters');
cmp_deeply($ans, ['boundary'], 'Empty "boundary" parameter value was detected in bad message');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with 3 boundary parameters, one of them empty');
ok($entity->ambiguous_content(), 'Entity method matches parser method');

$entity = $parser->parse_open('testmsgs/empty-boundary.msg');
$ans = $entity->head->mime_attr('content-type.@duplicate_parameters');
ok(!defined($ans), 'No duplicate parameters');
$ans = $entity->head->mime_attr('content-type.@empty_parameters');
cmp_deeply($ans, ['boundary'], 'Empty "boundary" parameter value was detected in bad message');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with empty boundary parameter');
ok($entity->ambiguous_content(), 'Entity method matches parser method');

$entity = $parser->parse_open('testmsgs/empty-quoted-boundary.msg');
$ans = $entity->head->mime_attr('content-type.@duplicate_parameters');
ok(!defined($ans), 'No duplicate parameters');
$ans = $entity->head->mime_attr('content-type.@empty_parameters');
cmp_deeply($ans, ['boundary'], 'Empty "boundary" parameter value was detected in bad message');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with "" boundary parameter');
ok($entity->ambiguous_content(), 'Entity method matches parser method');

$entity = $parser->parse_open('testmsgs/rfc2231boundary.msg');
$ans = $entity->head->mime_attr('content-type.@boundary_ambiguous');
ok(defined($ans), 'No ambiguous boundary found');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with rfc2231 boundary parameter');
# Ensure that we actually decoded the boundary
is ($entity->head->multipart_boundary, 'X', 'Boundary parameter was decoded');

# And ensure we parsed the message using the decoded boundary
my @parts = $entity->parts;
is (scalar(@parts), 2, 'Got two parts');
is ($parts[0]->head->mime_type, 'text/plain', 'First part is text/plain');
is ($parts[1]->head->mime_type, 'application/octet-stream', 'Second part is application/octet-stream');

$entity = $parser->parse_open('testmsgs/qpboundary.msg');
$ans = $entity->head->mime_attr('content-type.@boundary_ambiguous');
ok(defined($ans), 'No ambiguous boundary found');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with quoted-printable encoded boundary parameter');
# Ensure that we actually decoded the boundary
is ($entity->head->multipart_boundary, 'X', 'Boundary parameter was decoded');

# And ensure we parsed the message using the decoded boundary
@parts = $entity->parts;
is (scalar(@parts), 2, 'Got two parts');
is ($parts[0]->head->mime_type, 'text/plain', 'First part is text/plain');
is ($parts[1]->head->mime_type, 'application/octet-stream', 'Second part is application/octet-stream');

$entity = $parser->parse_open('testmsgs/invalid-boundary.msg');
$ans = $entity->head->mime_attr('content-type.@boundary_ambiguous');
ok(defined($ans), 'No ambiguous boundary found');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with non rfc 2045 conform boundary parameter');

$entity = $parser->parse_open('testmsgs/invalid-quoted-boundary.msg');
$ans = $entity->head->mime_attr('content-type.@boundary_ambiguous');
ok(defined($ans), 'No ambiguous boundary found');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with non rfc 2045 conform boundary parameter');

$entity = $parser->parse_open('testmsgs/unusual-space-in-boundary.msg');
$ans = $entity->head->mime_attr('content-type.@boundary_ambiguous');
ok(defined($ans), 'No ambiguous boundary found');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with unusual white space in boundary parameter');

$entity = $parser->parse_open('testmsgs/double-boundary-with-comment.msg');
$ans = $entity->head->mime_attr('content-type.@duplicate_parameters');
ok(defined($ans), 'No duplicate parameters');
cmp_deeply($ans, ['boundary'], 'Duplicate "boundary" parameter was detected in bad message');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with duplicate boundary parameters, one of them with comment');

# A quoted boundary with trailing whitespace: multipart_boundary() strips it
# (RFC 2046), but parsers keeping the quoted value verbatim see a different
# boundary, so it must be marked ambiguous
$entity = $parser->parse_open('testmsgs/trailing-space-boundary.msg');
$ans = $entity->head->mime_attr('content-type.@boundary_ambiguous');
ok(defined($ans), 'Trailing whitespace in quoted boundary marked ambiguous');
ok($parser->ambiguous_content(), 'Ambiguous content was detected in message with trailing whitespace in boundary parameter');
ok($entity->ambiguous_content(), 'Entity method matches parser method');
is($entity->head->multipart_boundary, 'FOO', 'Boundary parameter was stripped');
@parts = $entity->parts;
is(scalar(@parts), 1, 'Smuggled block is not a MIME part');
like(join('', @{ $entity->epilogue || [] }), qr/evil\.exe/,
     'Smuggled attachment is in epilogue');
# mimic a sanitizer: strip epilogue and write back the stripped boundary
$entity->epilogue([]);
$entity->head->mime_attr('Content-Type.boundary', $entity->head->multipart_boundary);
ok(!$entity->ambiguous_content(), 'Sanitized message is no longer ambiguous');

# Blank filenames should not raise ambiguous content warning
$entity = $parser->parse_open('testmsgs/blank-filename.msg');
ok($entity, 'Got an entity');
ok(!$entity->ambiguous_content(), 'Blank filename parameter not a cause for indicating an ambiguous parse');
is($entity->parts(1)->head->recommended_filename(), undef, 'Got no recommended filename as expected');

### Repeated parameters: values differing only in case are not ambiguous
### for case-insensitive parameters
$entity = MIME::Entity->build(From => 'x@example.org',
                              To   => 'y@example.org',
                              Type => 'text/plain; charset=UTF-8; charset=utf-8',
                              Data => ['Hello, world!']);
ok(!$entity->ambiguous_content(), 'Duplicate charset differing only in case is not ambiguous');

# A different value hidden in a comment between identical repeats is
# still ambiguous: the benign-duplicate rule must not mask it
$entity = MIME::Entity->build(From => 'x@example.org',
                              To   => 'y@example.org',
                              Type => 'text/plain; charset=UTF-8; (charset=iso-8859-1) charset=UTF-8',
                              Data => ['Hello, world!']);
ok($entity->ambiguous_content(), 'Hidden different charset in comment is still ambiguous');

# A repeated charset with a different value is still ambiguous
$entity = MIME::Entity->build(From => 'x@example.org',
                              To   => 'y@example.org',
                              Type => 'text/plain; charset=UTF-8; charset=iso-8859-1',
                              Data => ['Hello, world!']);
ok($entity->ambiguous_content(), 'Duplicate charset with different values is ambiguous');

# The junk rules apply to Content-Disposition parameter lists as well:
# an unquoted value followed by more text parses differently elsewhere
$entity = MIME::Entity->build(From => 'x@example.org',
                              To   => 'y@example.org',
                              'Content-Disposition' => 'attachment; filename=a=b',
                              Type => 'text/plain',
                              Data => ['Hello, world!']);
ok($entity->ambiguous_content(), 'Unquoted filename followed by = is ambiguous via Content-Disposition');

# A bare CR in a parameter field (not part of a CRLF fold) is stripped,
# but the field is marked with @bare_cr, which ambiguous_content() checks
ok(MIME::Head->new(["Content-Type: text/plain;\r charset=utf-8\n"])->ambiguous_content(),
   'Bare CR in a Content-Type field is ambiguous');
ok(!MIME::Head->new(["Content-Type: text/plain;\r\n charset=utf-8\n"])->ambiguous_content(),
   'CRLF fold in a Content-Type field is not ambiguous');
