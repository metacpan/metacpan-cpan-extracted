use strict;
use warnings;

# Issue 276 pins: a process that takes the GoRoutine process
# functions spawn, process_exited and wait_process by runtime import
# (a require plus import carried out after compile time) and then
# performs a single spawn and wait cycle completes the work
# correctly, then dies by SIGSEGV during interpreter teardown,
# exit 139. The same cycle exits clean when the functions are
# imported at compile time with use, and when the calls are made
# fully qualified (t/1007, which calls them fully qualified, passes
# whole at master 52ffdbb6).
#
# Each case runs in a separate child interpreter, so the teardown
# death shows up as that child's exit status instead of
# killing this test file. The child prints its WORK_DONE marker
# before it exits, so the pins can tell the work completing (which
# happens in every shape) apart from the process surviving its own
# teardown (which is what the ticket is about).
#
# The child loads File::Spec at compile time before the runtime
# import. That is the reproducing shape found in the investigation
# probes on this platform: with no module loaded at compile time
# before the runtime import, the teardown death does not occur in
# this environment (10 clean exits out of 10); with File::Spec
# loaded first it occurs every time (10 out of 10 for a Perl child
# and 10 out of 10 for the system true binary, each after printing WORK_DONE).
# The preload is part of the pin, stated here so the fixer can see
# exactly which shape is pinned.
#
# The child is also launched with the test-harness environment
# kept out of it: prove rewrites this process's environment
# (HARNESS_ACTIVE and its companions, and the repo lib paths
# prepended to PERL5LIB), and with that environment inherited the
# child exits clean and the pins pass whole under prove at the
# broken head, as Faye's double-check of the first version found.
# See _run_case.

use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use Cwd qw(abs_path);
use FindBin qw($Bin);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

my $root = abs_path( File::Spec->catdir( $Bin, '..' ) );
my @inc  = map { File::Spec->catdir( $root, $_ ) } ( 'lib', 'blib/lib', 'blib/arch' );

my $dir    = tempdir( CLEANUP => 1 );
my $child  = File::Spec->catfile( $dir, 'runtime-import-cycle.pl' );
my $script = <<'CHILD';
use strict;
use warnings;
use File::Spec;

require Developer::Dashboard::GoRoutine;
Developer::Dashboard::GoRoutine->import(qw(spawn process_exited wait_process));

my $kind = $ARGV[0] || 'perl';
# The non-Perl child is the system true binary, resolved rather
# than assumed: POSIX guarantees a true utility, not its path,
# and not every system places it at /bin/true (Q's finding on
# PR 282, accepted by Ryan). The parent skips the true case
# where no true binary exists at either path; this guard is the
# child's own backstop for the same condition.
my $true_bin = ( grep { -x $_ } qw(/bin/true /usr/bin/true) )[0];
if ( $kind eq 'true' && !defined $true_bin ) {
    print "NO_TRUE_BINARY kind=true\n";
    exit 4;
}
my $argv = $kind eq 'perl' ? [ $^X, '-e', 'exit 0;' ] : [$true_bin];

my $pid = spawn( $argv, {} );
die "spawn returned no pid\n" if !defined $pid || $pid < 1;

my $exited   = 0;
my $deadline = time() + 10;
while ( time() < $deadline ) {
    if ( process_exited($pid) ) { $exited = 1; last }
    select undef, undef, undef, 0.05;
}
my $status = wait_process($pid);
print "WORK_DONE kind=$kind exited=$exited status=$status\n";
CHILD

open my $cfh, '>', $child or die "cannot write $child: $!";
print {$cfh} $script;
close $cfh or die "cannot close $child: $!";

# The eval-string child: the same cycle, but the process functions
# are taken by a compile-time use inside an eval string. Felix's
# fix comment in GoRoutine.pm claims that shape for the
# compile-time path - a use inside an eval string reaches import
# from a BEGIN block while the eval is compiling, so the generated
# import runs and the source filter registers as designed - and
# Robin's review flagged that no pin covered it. This case is that
# pin: it is a preservation case, green at master and at the fixed
# head, and it fails if the eval-string use ever stops taking the
# compile-time path or stops exiting clean.
my $eval_child  = File::Spec->catfile( $dir, 'eval-use-cycle.pl' );
my $eval_script = <<'CHILD';
use strict;
use warnings;
use File::Spec;

my $code = q{
    use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process);
    my $pid = spawn( [ $^X, '-e', 'exit 0;' ], {} );
    die "spawn returned no pid\n" if !defined $pid || $pid < 1;
    my $exited   = 0;
    my $deadline = time() + 10;
    while ( time() < $deadline ) {
        if ( process_exited($pid) ) { $exited = 1; last }
        select undef, undef, undef, 0.05;
    }
    my $status = wait_process($pid);
    print "WORK_DONE kind=eval exited=$exited status=$status\n";
};
eval $code;
if ($@) {
    print "EVAL_FAILED: $@";
    exit 3;
}
CHILD

open my $efh, '>', $eval_child or die "cannot write $eval_child: $!";
print {$efh} $eval_script;
close $efh or die "cannot close $eval_child: $!";

sub _run_case {
    my ( $kind, $script_file ) = @_;
    $script_file = $child if !defined $script_file;
    my $out_file = File::Spec->catfile( $dir, "out-$kind.txt" );
    my $err_file = File::Spec->catfile( $dir, "err-$kind.txt" );
    my @cmd = ( $^X, ( map { "-I$_" } @inc ), $script_file, $kind );
    # The child is launched with the test-harness environment kept
    # out of it. Faye's double-check of the first version of these
    # pins found the file passes whole under prove at the broken
    # head: prove rewrites this process's environment for the
    # harness (HARNESS_ACTIVE=1 and its companions, TAP_VERSION,
    # TEST_ACTIVE, and the repo's lib paths prepended to PERL5LIB),
    # a child inherits all of it, and under that inherited
    # environment the child exits clean. A pin is only a pin if it
    # shows its shape under the standard runner, so for the child
    # launch only: the harness variables are deleted, and PERL5LIB
    # is filtered back to the entries that were not added by the
    # harness - the repo lib paths prove prepends are dropped,
    # because the child already receives those exact paths as -I
    # flags above. This process's own environment is restored when
    # the block ends. (Verified in investigation: with the harness
    # PERL5LIB entries present the child exits 0; with them filtered
    # out it dies at 139, with and without HARNESS_ACTIVE set.)
    # The launch goes through a shell string deliberately: the
    # shell is what surfaces a teardown SIGSEGV as exit 139
    # (128 + signal), the shape the ticket names and the exit
    # assertions below are written against. Every element of the
    # string - each command element and both redirection paths -
    # is single-quoted with embedded single quotes escaped by the
    # standard sequence, so a quote inside any path cannot
    # corrupt the command (Q's findings on PR 282, both on this
    # one construction; Ryan's adjudication keeps the shell form
    # and lands the escaping).
    my $shell_quote = sub {
        my ($value) = @_;
        $value =~ s/'/'\\''/g;
        return "'$value'";
    };
    my $shell = join( ' ', map { $shell_quote->($_) } @cmd )
      . ' >' . $shell_quote->($out_file)
      . ' 2>' . $shell_quote->($err_file);
    my $rc;
    {
        local %ENV = %ENV;
        delete @ENV{
            grep { /\AHARNESS_/ or $_ eq 'TAP_VERSION' or $_ eq 'TEST_ACTIVE' or $_ eq 'TEST2_ACTIVE' }
              keys %ENV
        };
        if ( defined $ENV{PERL5LIB} ) {
            my %repo_path = map { $_ => 1 } @inc;
            my @kept = grep {
                my $abs = File::Spec->file_name_is_absolute($_)
                  ? $_
                  : File::Spec->catdir( $root, $_ );
                !$repo_path{$abs};
            } split /:/, $ENV{PERL5LIB};
            if (@kept) { $ENV{PERL5LIB} = join ':', @kept }
            else       { delete $ENV{PERL5LIB} }
        }
        system $shell;
        $rc = $?;
    }
    open my $ofh, '<', $out_file or die "cannot read $out_file: $!";
    local $/;
    my $out = <$ofh> // '';
    close $ofh;
    return ( $rc, $out );
}

for my $kind (qw(perl)) {
    my ( $rc, $out ) = _run_case($kind);
    my $exit = $rc >> 8;
    like( $out, qr/WORK_DONE kind=$kind exited=1 status=0/,
        "$kind child: the runtime-import spawn and wait cycle completes its work" );
    # The child is run through the shell form of system, so a
    # teardown SIGSEGV surfaces as exit 139 (128 + 11), the shape
    # the ticket names. A clean teardown is exit 0.
    is( $exit, 0, "$kind child: the process exits clean through its teardown" )
      or diag "got exit $exit (139 is the teardown SIGSEGV shape), output: $out";
}

SKIP: {
    # The true case runs only where a system true binary exists
    # at one of the resolved paths; the child script resolves the
    # same paths, and where neither exists the case is skipped
    # rather than failed for a reason outside the pin.
    my $have_true = ( grep { -x $_ } qw(/bin/true /usr/bin/true) )[0];
    skip 'no system true binary at /bin/true or /usr/bin/true', 2 if !defined $have_true;
    my ( $rc, $out ) = _run_case('true');
    my $exit = $rc >> 8;
    like( $out, qr/WORK_DONE kind=true exited=1 status=0/,
        'true child: the runtime-import spawn and wait cycle completes its work' );
    is( $exit, 0, 'true child: the process exits clean through its teardown' )
      or diag "got exit $exit (139 is the teardown SIGSEGV shape), output: $out";
}

{
    my ( $rc, $out ) = _run_case( 'eval', $eval_child );
    my $exit = $rc >> 8;
    like( $out, qr/WORK_DONE kind=eval exited=1 status=0/,
        'eval child: a use inside an eval string completes the spawn and wait cycle' );
    is( $exit, 0, 'eval child: the eval-string use exits clean through its teardown' )
      or diag "got exit $exit, output: $out";
}

done_testing();

__END__

=head1 NAME

t/1100-goroutine-runtime-import-teardown.t - issue 276 pins for the GoRoutine runtime-import teardown segfault

=head1 PURPOSE

Pins that a single spawn and wait cycle, performed with spawn,
process_exited and wait_process taken by runtime require plus
import, leaves the calling process alive through its own teardown:
exit status 0, for a Perl child and for a non-Perl
child (the system true binary). At master 52ffdbb6 both cases complete their
work and then die by SIGSEGV in teardown (exit 139), so both cases
fail on the exit assertions and on nothing else. A third case pins
the preservation claim in the fix's own comment: a compile-time
use inside an eval string takes the compile-time import path and
exits clean - green at master and at the fixed head.

=head1 WHY IT EXISTS

A tester investigation during issue 273 found that the
runtime-import shape segfaults at teardown while the compile-time
use shape and the fully qualified shape exit clean. Issue 276 is
the product ticket for that defect; these pins are its failing
tests, written before any fix.

=head1 WHEN TO USE

Run this file whenever the GoRoutine import path, the process
functions (spawn, process_exited, wait_process) or the XS bundle
loading changes.

=head1 HOW TO USE

    prove -v t/1100-goroutine-runtime-import-teardown.t

Each case runs in a child interpreter, so a teardown segfault is
reported as that child's exit status rather than
killing the test harness.

=head1 WHAT USES IT

Nothing calls this file directly. It guards
lib/Developer/Dashboard/GoRoutine.pm's runtime-import path for the
process functions.

=head1 EXAMPLES

A runtime-import cycle that exits clean prints, in the child:

    WORK_DONE kind=perl exited=1 status=0

and the child itself exits with status 0.

=cut
