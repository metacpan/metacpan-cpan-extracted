use strict;
use warnings;

use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

use Developer::Dashboard::HtmlEscape ();
use Developer::Dashboard::GoRoutine;

ok $Developer::Dashboard::HtmlEscape::XS_LOADED,
  'the GoRoutine module shares the already-loaded Dashboard XS object';
ok defined(&go),        'go is exported by Developer::Dashboard::GoRoutine';
ok defined(&wait_all),  'wait_all is exported by Developer::Dashboard::GoRoutine';
ok defined(&channel),   'channel is exported by Developer::Dashboard::GoRoutine';
ok defined(&choose),    'choose is exported by Developer::Dashboard::GoRoutine';
ok defined(&waitgroup), 'waitgroup is exported by Developer::Dashboard::GoRoutine';
ok defined(&context),   'context is exported by Developer::Dashboard::GoRoutine';

# R646 re-pin: this file pinned shared scalars - forty routines
# incrementing one counter, eight appending to one string, the
# results read back by the caller. Share is eliminated from the
# ruled contract (nothing is shared user-side; values cross on
# named channels), so the same integration facts are pinned in
# the channel shape: every routine's result is delivered to the
# caller, and the caller assembles what it needs.
channel( slot => 't231-count', 40 );
for ( 1 .. 40 ) {
    go sub { channel( send => 't231-count', 1 ) };
}
wait_all();
my $total = 0;
$total += channel( receive => 't231-count' ) for 1 .. 40;
is $total, 40, 'every routine result is delivered to the caller over a channel';

channel( slot => 't231-text', 8 );
for ( 1 .. 8 ) {
    go sub { channel( send => 't231-text', '!' ) };
}
wait_all();
my $text = 'worker';
$text .= channel( receive => 't231-text' ) for 1 .. 8;
is $text, 'worker!!!!!!!!', 'routine string parts are delivered to the caller';

# Retired with share, recorded as a decision: the compound-op
# block (subtraction, multiplication, division, modulus,
# decrement, a shared right-hand operand, division by zero on a
# shared scalar) pinned the tied shared scalar's arithmetic.
# On a plain local scalar that arithmetic is Perl's own contract,
# not GoRoutine's, and no shared scalar exists to pin it against.

my $invalid_go_ok = eval {
    &Developer::Dashboard::GoRoutine::go('not a callback');
    1;
};
ok !$invalid_go_ok, 'go rejects a non-callback argument';
like $@, qr/go\(\) expects a code reference/, 'invalid callback error is explicit';

done_testing;

__END__

=head1 NAME

231-goroutine-integration.t - verify the packaged GoRoutine XS runtime

=head1 DESCRIPTION

This integration test checks that the Developer::Dashboard distribution
provides its GoRoutine API, waits for routines, and delivers every
routine's result to the calling interpreter over named channels. It
is a regression contract for packaging the XS extension with the
existing distribution rather than relying on a separately installed
development copy.

=head1 PURPOSE

The GoRoutine package is intended to replace direct Perl C<fork> usage for
asynchronous work. These checks cover the public API and the channel
delivery needed by routines. They do not by themselves prove
Windows or macOS portability, process lifecycle parity, or integration with
every existing runtime call site; those require their own tests and hosted
platform evidence.

=head1 WHY IT EXISTS

The XS library must be built and loaded from the distribution that ships it.
This test catches missing exported APIs, worker shutdown hangs, and lost
results before collectors or runtime supervision depend on the new
concurrency layer.

=head1 WHEN TO USE

Run this test in the dev Docker container after configuring and building the
distribution's XS extension, or as part of the full test suite. A missing
module, failed XS load, unfinished routine, or lost channel value is a
test failure.

=head1 HOW TO USE

  d2 docker compose exec dev prove -lv t/231-goroutine-integration.t

The test starts forty routines that each send one value on a named
channel, waits for them, and checks the caller received all forty.
It then starts eight routines that each send a string part and
checks the caller assembles the full string. It also checks
explicit callback validation. The exact routine completion order
is intentionally unspecified.

=head1 WHAT USES IT

The test suite runs this file through C<prove> and the distribution's normal
test harness. The GoRoutine module is expected to be built and loaded from the
distribution's configured XS library path.

=head1 EXAMPLES

Run the focused contract:

  d2 docker compose exec dev prove -lv t/231-goroutine-integration.t

Run it after rebuilding the XS library and before the full suite:

  d2 docker compose exec dev bash -c 'PERL5LIB=/work/blib/lib:/work/blib/arch prove -lv t/231-goroutine-integration.t'

=cut
