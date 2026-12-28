use v5.12.0;
use warnings;
use Test::More;

use Email::MIME::ContentType;

# Parse a Content-Type, then check the boundary we got and the warnings
# given, which are matched against a list of regexes.
sub boundary_and_warnings_are {
  my ($ct, $want_boundary, $want_warnings, $desc) = @_;

  my @warnings;
  my $parsed = do {
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    parse_content_type($ct);
  };

  subtest $desc => sub {
    is($parsed->{attributes}{boundary}, $want_boundary, "boundary");
    is(@warnings, @$want_warnings, "number of warnings")
      or diag explain \@warnings;
    like($warnings[$_], $want_warnings->[$_], "warning $_")
      for grep { $_ < @warnings } 0 .. $#$want_warnings;
  };
}

subtest "CVE-2026-120618: duplicate boundary parameters warn" => sub {
  boundary_and_warnings_are(
    'multipart/mixed; boundary="A"; boundary="B"',
    'B',
    [ qr/Duplicate 'boundary' parameter/ ],
    "boundary given twice",
  );

  boundary_and_warnings_are(
    'multipart/mixed; BOUNDARY=A; boundary=A',
    'A',
    [ qr/Duplicate 'boundary' parameter/ ],
    "boundary given twice, same value, different case",
  );

  boundary_and_warnings_are(
    q{multipart/mixed; boundary=A; boundary*=us-ascii''B},
    'B',
    [ qr/Both plain and RFC 2231 'boundary'/ ],
    "plain and RFC 2231 boundary",
  );

  boundary_and_warnings_are(
    'multipart/mixed; boundary*0=A; boundary*1=B; boundary*1=C',
    'AC',
    [ qr/Duplicate 'boundary\*1' parameter/ ],
    "boundary continuation given twice",
  );

  boundary_and_warnings_are(
    'multipart/mixed; boundary=A; charset=x; charset=y',
    'A',
    [],
    "other duplicates don't warn",
  );

  boundary_and_warnings_are(
    'multipart/mixed; boundary*0=A; boundary*1=B',
    'AB',
    [],
    "an ordinary continued boundary doesn't warn",
  );

  # Spellings of one RFC 2231 section count as duplicates, and the last one
  # is used, whatever the hash order.
  boundary_and_warnings_are(
    'multipart/mixed; boundary*0=A; boundary*00=B',
    'B',
    [ qr/Duplicate 'boundary\*00' parameter/ ],
    "boundary section with a leading zero",
  );

  boundary_and_warnings_are(
    q{multipart/mixed; boundary*0=A; boundary*0*=us-ascii''B},
    'B',
    [ qr/Duplicate 'boundary\*0\*' parameter/ ],
    "boundary section plain, then extended",
  );

  boundary_and_warnings_are(
    q{multipart/mixed; boundary*0*=us-ascii''B; boundary*0=A},
    'A',
    [ qr/Duplicate 'boundary\*0' parameter/ ],
    "boundary section extended, then plain",
  );

  boundary_and_warnings_are(
    q{multipart/mixed; boundary*=us-ascii''A; boundary*0*=us-ascii''B},
    'B',
    [ qr/Both 'boundary\*' and RFC 2231 'boundary' sections/ ],
    "extended boundary and boundary sections",
  );

  boundary_and_warnings_are(
    'multipart/mixed; boundary=A; name*0=x; name*00=y',
    'A',
    [],
    "other duplicate section spellings don't warn",
  );
};

done_testing;
