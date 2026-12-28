use v5.12.0;
use warnings;
use Test::More;

use Email::MIME::ContentType;

# Parse a Content-Disposition, then check the attributes we got and the
# warnings given, which are matched against a list of regexes.
sub attributes_and_warnings_are {
  my ($cd, $want_attributes, $want_warnings, $desc) = @_;

  my @warnings;
  my $parsed = do {
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    parse_content_disposition($cd);
  };

  subtest $desc => sub {
    is_deeply($parsed->{attributes}, $want_attributes, "attributes");
    is(@warnings, @$want_warnings, "number of warnings")
      or diag explain \@warnings;
    like($warnings[$_], $want_warnings->[$_], "warning $_")
      for grep { $_ < @warnings } 0 .. $#$want_warnings;
  };
}

# An empty section is the empty string.  (An empty value followed by a
# semicolon is invalid, and gets a warning of its own.)
attributes_and_warnings_are(
  'attachment; filename*0=',
  { filename => '' },
  [],
  "one empty section",
);

attributes_and_warnings_are(
  'attachment; filename*0=a; filename*1=; filename*2=b',
  { filename => 'ab' },
  [ qr/Unquoted ';' not allowed/ ],
  "an empty section between others",
);

# An extended value should start with charset'language', but when it
# doesn't, we take it as it is, after decoding %XX, as Python's email
# package does.  For a boundary, readers may differ, so we warn.
attributes_and_warnings_are(
  'attachment; filename*=a%41b',
  { filename => 'aAb' },
  [],
  "an extended value with no charset",
);

attributes_and_warnings_are(
  'attachment; filename*0*=a%41; filename*1*=b',
  { filename => 'aAb' },
  [],
  "extended sections with no charset",
);

attributes_and_warnings_are(
  'attachment; boundary*0*=b',
  { boundary => 'b' },
  [ qr/'boundary' parameter has no charset/ ],
  "an extended boundary with no charset",
);

# An empty extended value doesn't replace a plain one.
attributes_and_warnings_are(
  'attachment; filename="report.pdf"; filename*=',
  { filename => 'report.pdf' },
  [],
  "an empty extended value after a plain one",
);

attributes_and_warnings_are(
  'attachment; boundary=X; boundary*=',
  { boundary => 'X' },
  [],
  "an empty extended boundary after a plain one",
);

# A name with "**" is left alone, rather than taken for the name it looks
# like, and for a boundary we warn.
attributes_and_warnings_are(
  q{attachment; boundary*=us-ascii''A; boundary**=B},
  { boundary => 'A', 'boundary**' => 'B' },
  [ qr/Malformed RFC 2231 'boundary' parameter name/ ],
  "boundary** beside boundary*",
);

attributes_and_warnings_are(
  q{attachment; boundary**=B; boundary*=us-ascii''A},
  { boundary => 'A', 'boundary**' => 'B' },
  [ qr/Malformed RFC 2231 'boundary' parameter name/ ],
  "boundary** before boundary*",
);

attributes_and_warnings_are(
  q{attachment; boundary*0*=us-ascii''A; boundary**0=B},
  { boundary => 'A', 'boundary**0' => 'B' },
  [ qr/Malformed RFC 2231 'boundary' parameter name/ ],
  "boundary**0 beside boundary*0*",
);

done_testing;
