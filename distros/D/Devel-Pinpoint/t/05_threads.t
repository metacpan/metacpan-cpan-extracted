=pod

In another thread than the first one a warning is not explained, but it comes out.

=cut

use v5.38;
use Test2::Require::Threads;
use Test2::V0;

use lib 't/lib';
use Program;

is warnings_of(<<'PROGRAM'), <<'WARNINGS', 'the first thread goes on as before';
use v5.38;
use threads;
my $none;
my $before = $none + 1;
threads->create(sub { my $text = "a $none b" })->join;
my $after = $none - 1;
PROGRAM
Use of uninitialized value $none in addition (+) at program.pl line 4.
  4 | my $before = $none + 1;
    |              ^^^^^ undef
Use of uninitialized value $none in concatenation (.) or string at program.pl line 5.
Use of uninitialized value $none in subtraction (-) at program.pl line 6.
  6 | my $after = $none - 1;
    |             ^^^^^ undef
WARNINGS

done_testing;
