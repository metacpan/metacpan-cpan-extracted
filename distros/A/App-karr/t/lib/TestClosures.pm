package TestClosures;
use strict;
use warnings;

# k386: on some Windows machines passing an FFI closure to a native function
# kills perl, with FFI::Platypus alone. Seen: the libffi-7__.dll of Strawberry
# 5.30 to 5.34 uses BMI1 instructions, an illegal instruction (0xC000001D) on a
# CPU without BMI1 (before Intel Haswell). libgit2's push, fetch and list_refs
# take a closure, so a test that reaches them ends with exit 29 and no message.
#
# Where that is so, the three methods of Git::Native::Remote die instead, and
# karr takes its git CLI fallback: what a test asserts about the board is still
# checked, over the other transport. What only the native transport can show
# (KARR_NO_CLI_FALLBACK, a test calling Git::Native itself) is skipped by the
# test, with require_native_transport() or $NO_CLOSURES.
#
# Loaded by TestSandbox, so it holds in every perl a test starts as well.
#
# Probed in a child perl rather than matched on a version or CPU, and only on
# MSWin32: once, when the test process loads this, and the answer goes to the
# processes it starts through KARR_TEST_CLOSURES. Not at the first transport:
# the probe takes seconds on a loaded machine, which is the whole budget of a
# karr child asking a remote whether it has a board. KARR_TEST_CLOSURES=kill
# forces the answer on any platform, to run the skip paths where closures work.

# Every karr process of a test run loads this, so it brings nothing else along:
# Test::More (Test2 turns autoflush on for STDOUT and STDERR, which hides what
# t/241 is about) and File::Temp are required only where they are used.
use Exporter qw( import );
use Git::Native::Remote;

our @EXPORT_OK = qw( closures_kill_perl require_native_transport );

our $ENV_KEY = 'KARR_TEST_CLOSURES';

our $NO_CLOSURES = 'the native transport cannot run here: an FFI::Platypus '
  . 'closure kills this perl (seen: a libffi built for BMI1 on a CPU without it)';

sub closures_kill_perl {
    my $known = $ENV{$ENV_KEY} // '';
    return 1 if $known eq 'kill';
    return 0 if $known eq 'ok' || $^O ne 'MSWin32';
    $ENV{$ENV_KEY} = _probe() ? 'kill' : 'ok';
    return $ENV{$ENV_KEY} eq 'kill' ? 1 : 0;
}

sub _probe {
    require File::Temp;
    my $probe  = File::Temp->new( TEMPLATE => 'karr-probe-XXXXXXXX', TMPDIR => 1,
        SUFFIX => '.pl' );
    my $marker = File::Temp->new( TEMPLATE => 'karr-probe-marker-XXXXXXXX',
        TMPDIR => 1 );
    print {$probe} <<'PROBE';
use strict;
use warnings;
use FFI::Platypus 2.00;
my $ffi = FFI::Platypus->new( api => 2 );
# SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX: without it Windows Error
# Reporting holds the dying child for about ten seconds.
FFI::Platypus->new( api => 2, lib => 'kernel32.dll' )
    ->function( SetErrorMode => ['uint'] => 'uint' )->call(0x0003)
    if $^O eq 'MSWin32';
$ffi->type( '()->void' => 'probe_t' );
my $closure = $ffi->closure( sub { } );
# The marker says the child got as far as the cast.
open my $marker, '>', $ARGV[0] or die "marker: $!";
print {$marker} 'cast';
close $marker or die "marker: $!";
# An ordinary die here is not the crash this looks for: caught, the child ends
# with status 0, and only a child that was killed leaves another one.
eval { $ffi->cast( 'probe_t' => 'opaque', $closure ) };
exit 0;
PROBE
    close $probe or die "probe: $!";
    local $?;
    local $ENV{$ENV_KEY} = 'ok';    # the child is not to probe in turn
    local $ENV{PERL5OPT};           # FFI::Platypus alone, no test guard
    delete $ENV{PERL5OPT};
    # system(1, ...) is Windows' spawn without waiting. A plain system() takes
    # the status 0xC000001D for a failed spawn, warns "Can't spawn" and runs
    # the child a second time through cmd.exe.
    my $pid = system 1, $^X, $probe->filename, $marker->filename;
    return 0 unless $pid > 0 && waitpid( $pid, 0 ) == $pid;
    # Only a child that reached the cast and then failed counts.
    return $? != 0 && -s $marker->filename;
}

# For a whole file, or a subtest, that is about the native transport itself.
sub require_native_transport {
    return unless closures_kill_perl();
    require Test::More;
    Test::More::plan( skip_all => $NO_CLOSURES );
    return;
}

for my $method (qw( push fetch list_refs )) {
    no strict 'refs';
    my $glob = "Git::Native::Remote::$method";
    my $orig = \&{$glob};
    no warnings 'redefine';
    *{$glob} = sub {
        die "$NO_CLOSURES\n" if closures_kill_perl();
        goto &$orig;
    };
}

closures_kill_perl();

1;
