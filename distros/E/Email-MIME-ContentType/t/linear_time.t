use v5.12.0;
use warnings;
use Test::More;

use Email::MIME::ContentType;
use Time::HiRes ();

plan skip_all => "timing tests run only when AUTHOR_TESTING is set"
  unless $ENV{AUTHOR_TESTING};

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

subtest "removing comments is linear in their number" => sub {
  runs_in_linear_time(
    sub { parse_content_type(("() " x $_[0]) . "text/plain") },
    40_000,
    "many comments before a Content-Type",
  );

  runs_in_linear_time(
    sub { parse_content_type("text/plain " . ("() " x $_[0])) },
    40_000,
    "many comments after a Content-Type",
  );

  runs_in_linear_time(
    sub { parse_content_disposition(("() " x $_[0]) . "inline") },
    40_000,
    "many comments before a Content-Disposition",
  );
};

subtest "non-strict: a '\"' that starts no quoted string is not retried" => sub {
  local $Email::MIME::ContentType::STRICT_PARAMS = 0;
  local $SIG{__WARN__} = sub {};

  runs_in_linear_time(
    sub { parse_content_type("text/plain; a=" . (q{"\\} x $_[0])) },
    10_000,
    "one value of many escaped quotes",
  );

  runs_in_linear_time(
    sub { parse_content_type("text/plain" . join "", map {; q{; a=\\"} } 1 .. $_[0]) },
    4_000,
    "many parameters, each with an escaped quote",
  );
};

done_testing;
