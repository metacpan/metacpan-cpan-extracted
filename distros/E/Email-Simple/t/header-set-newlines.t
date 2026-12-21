use v5.12.0;
use warnings;
use Test::More;

use Email::Simple;

# Set a header, render the message, and parse it again.  Then check the
# value of the header we set, and that no other header has appeared.
sub header_set_roundtrips {
  my ($value, $want, $desc) = @_;

  my $email = Email::Simple->new("From: a\@example.com\n\nbody\n");

  my $string = do {
    local $SIG{__WARN__} = sub {};
    $email->header_set(Subject => $value);
    $email->as_string;
  };

  my $reparsed = Email::Simple->new($string);

  subtest $desc => sub {
    is($reparsed->header('Subject'), $want, "Subject is as expected");
    is_deeply([ $reparsed->header_names ], [ qw(From Subject) ], "no new headers");
    is($reparsed->body, "body\n", "body is unchanged");
  };
}

# A line break in a value given to header_set must not start a new header
# field or end the header.  (CVE-2026-120599)
header_set_roundtrips("hi\rBcc: evil\@evil.test", "hi Bcc: evil\@evil.test", "bare CR");
header_set_roundtrips("hi\n\nBcc: evil\@evil.test", "hi Bcc: evil\@evil.test", "blank line");
header_set_roundtrips("hi\r\n\r\nevil", "hi evil", "blank line, CRLF");
header_set_roundtrips("hi\n \nevil", "hi evil", "whitespace-only line");
header_set_roundtrips("hi\n there", "hi there", "a proper fold is kept");

# A value that ends in a line break, and whose lines need indenting, gets
# exactly one line break at its end.
header_set_roundtrips("hi\nthere\n", "hi there", "unindented line, trailing LF");
header_set_roundtrips("hi\r\nthere\r\n", "hi there", "unindented line, trailing CRLF");
header_set_roundtrips("hi\r\n\r\nthere\r\n", "hi there", "blank line, trailing CRLF");
header_set_roundtrips(("x" x 90) . "\nthere\n", ("x" x 90) . " there", "long line, trailing LF");

done_testing;
