use v5.12.0;
use warnings;
use Test::More;
use Time::HiRes ();

plan skip_all => "timing tests run only when AUTHOR_TESTING is set"
  unless $ENV{AUTHOR_TESTING};

use Email::Simple;

# One field folded over many lines must parse in linear time.  MAX_FIELDS
# counts fields, not lines, so it does not bound this.  Linear code takes
# about twice as long on twice the input; quadratic code about four times.
sub parse_time {
  my ($lines) = @_;
  my $message = "Subject: x\n" . (" y\n" x $lines) . "\nbody\n";
  my $start = Time::HiRes::time();
  my $email = Email::Simple->new($message);
  my $time = Time::HiRes::time() - $start;
  is(length $email->header('Subject'), 1 + 2 * $lines, "$lines lines unfolded");
  return $time;
}

parse_time(100_000); # warm up
my $small = parse_time(100_000);
my $large = parse_time(200_000);
cmp_ok($large, '<', 3 * $small + 0.05, "a long folded field parses in linear time")
  or diag sprintf "100000 lines: %.3fs; 200000 lines: %.3fs", $small, $large;

done_testing;
