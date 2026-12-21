use v5.12.0;
use warnings;
use Test::More;

use Email::Simple;

sub parse_is_refused {
  my ($message, $want_refusal, $desc) = @_;

  my $ok = eval { Email::Simple->new($message); 1 };
  my $error = $@;

  if ($want_refusal) {
    like($error, qr/more than \d+ fields/, $desc);
  } else {
    ok($ok, $desc) or diag $error;
  }
}

# A header may have at most $MAX_FIELDS fields.  (CVE-2026-120600)
{
  local $Email::Simple::Header::MAX_FIELDS = 100;

  parse_is_refused(("a: b\n" x 100) . "\nbody\n", 0, "100 fields: ok");
  parse_is_refused(("a: b\n" x 101) . "\nbody\n", 1, "101 fields: refused");
  parse_is_refused(
    "a: b\n" . (" more\n" x 500) . "\nbody\n",
    0,
    "continuation lines don't count",
  );
}

{
  local $Email::Simple::Header::MAX_FIELDS = 0;
  parse_is_refused(("a: b\n" x 5000) . "\nbody\n", 0, "zero means no limit");
}

done_testing;
