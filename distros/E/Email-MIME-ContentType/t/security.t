use v5.12.0;
use warnings;
use Test::More;

use Email::MIME::ContentType;
use Time::HiRes ();

# Each helper here takes a whole case: the input, and what we expect of it.
# These cases come from reports of security problems, so each one notes the
# CVE that it covers.

# The timing cases here compare a large input to one twice its size.  Linear
# code takes about twice as long on the larger one; quadratic code takes about
# four times as long.  We fail if it takes more than three times as long.
sub runs_in_linear_time {
  my ($code, $n, $desc) = @_;

  my $time = sub {
    my ($size) = @_;
    my $start = Time::HiRes::time();
    $code->($size);
    return Time::HiRes::time() - $start;
  };

  $time->($n); # warm up
  my $small = $time->($n);
  my $large = $time->($n * 2);

  cmp_ok($large, '<', 3 * $small + 0.05, $desc)
    or diag sprintf "size %d: %.3fs; size %d: %.3fs", $n, $small, 2*$n, $large;
}

sub build_croaks {
  my ($builder, $input, $error_re, $desc) = @_;
  my $ok = eval { $builder->($input); 1 };
  ok(!$ok, $desc) && like($@, $error_re, "$desc: error");
}

subtest "CVE-2026-120614: checking for token characters is linear" => sub {
  runs_in_linear_time(
    sub {
      build_content_disposition({
        type       => 'attachment',
        attributes => { filename => ("a" x $_[0]) . " " },
      });
    },
    10_000,
    "a long filename ending in a space",
  );

  runs_in_linear_time(
    sub {
      eval { build_content_type({ type => ("a" x $_[0]) . " ", subtype => 'x' }) };
    },
    10_000,
    "a long type ending in a space",
  );

  build_croaks(
    \&build_content_type,
    { type => "text\n", subtype => 'plain' },
    qr/Invalid Content-Type 'type'/,
    "a type with a trailing newline",
  );
};

subtest "CVE-2026-120617: parsing parameters is linear in their number" => sub {
  runs_in_linear_time(
    sub { parse_content_type("text/plain" . join "", map {; ";\n a$_=b" } 1 .. $_[0]) },
    40_000,
    "many parameters in a Content-Type",
  );

  runs_in_linear_time(
    sub { parse_content_disposition("inline" . join "", map {; "; a$_=b" } 1 .. $_[0]) },
    40_000,
    "many parameters in a Content-Disposition",
  );
};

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
};

done_testing;
