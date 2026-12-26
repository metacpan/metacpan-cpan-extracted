#!/usr/bin/perl
use strict;
use warnings;

use MIME::Lite;
use Test::More;

$MIME::Lite::VANILLA = 1;

sub header_for {
  my (%arg) = @_;

  my $msg = MIME::Lite->new(
    From => 'me@myhost.com',
    To   => 'you@yourhost.com',
    Data => 'x',
    %arg,
  );

  my ($head) = split /\n\n/, $msg->as_string, 2;
  return $head;
}

sub header_ok {
  my ($desc, $new_arg, $expect) = @_;

  my $head = header_for(%$new_arg);

  subtest $desc => sub {
    unlike($head, qr/^Bcc:/m, "no injected Bcc header");
    like($head, qr/^To: you\@yourhost\.com$/m, "To stays in the header");
    like($head, $expect, "the attribute is rendered as expected");
  };
}

header_ok(
  "newline and quote in Filename",
  { Type => 'application/pdf', Filename => qq{x.pdf"\nBcc: o\@example.net\n\nX: "} },
  qr/^Content-Type: application\/pdf; name="x\.pdf\\"Bcc: o\@example\.netX: \\""$/m,
);

header_ok(
  "CRLF in Type",
  { Type => "text/plain\r\nBcc: o\@example.net" },
  qr/^Content-Type: text\/plainbcc: o\@example\.net$/m,
);

header_ok(
  "backslash in Filename",
  { Type => 'application/pdf', Filename => q{a\\b.pdf} },
  qr/^Content-Disposition: inline; filename="a\\\\b\.pdf"$/m,
);

done_testing;
