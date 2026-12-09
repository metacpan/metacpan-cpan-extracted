package Local::LibcryptoClashProbe;

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;

# Detection for the dual-libcrypto abort family (item 71): on an
# affected machine a process that loads the Auth chain can die with
# signal 6 (SIGABRT) after printing Apple's "perl is loading
# libcrypto in an unsafe way" warning. A test file that loads the
# Auth chain cannot report that failure itself - it dies first -
# so the detection runs in a probe child and classifies the result.
#
# classify() is the pure decision, kept separate so it can be
# pinned both ways against fixture results:
#   'affected' - the clash signature is present: the unsafe-load
#                warning on stderr, or death by signal 6.
#   'clean'    - the child completed with no signature.
#   'error'    - the child failed some other way (an ordinary die,
#                a missing module). That is a real failure, NOT a
#                skip reason: the gate must not mask it.
#
# auth_chain_affected() runs the live probe: a child perl loading
# exactly the Auth chain the gated files load, under the same @INC
# the caller runs with, and deriving once through the chain's
# derivation funnel - the clash is derive-triggered (item 75), so
# a child that only loads would report a false clean on exactly
# the machines the gate exists for. It returns true only for
# 'affected'.

my $WARNING_PATTERN = qr/loading libcrypto in an unsafe way/;

sub classify {
    my $class = shift;
    my (%result) = @_;
    my $stderr = defined $result{stderr} ? $result{stderr} : '';
    my $signal = $result{signal} || 0;
    return 'affected' if $stderr =~ $WARNING_PATTERN;
    return 'affected' if $signal == 6;
    return 'clean'    if ( $result{exit} || 0 ) == 0;
    return 'error';
}

sub run_child {
    my ( $class, @command ) = @_;
    my $status;
    my ( $stdout, $stderr ) = capture { $status = system @command };
    return {
        stdout => $stdout,
        stderr => $stderr,
        exit   => $status >> 8,
        signal => $status & 127,
    };
}

sub probe_child {
    my ( $class, @command ) = @_;
    my $result = $class->run_child(@command);
    return $class->classify( %{$result} );
}

sub auth_chain_affected {
    my ($class) = @_;
    my @inc = grep { defined && -d } @INC;
    my @command = (
        $^X, ( map { "-I$_" } @inc ),
        '-e',
        'use Developer::Dashboard::Auth; use Developer::Dashboard::FileRegistry;'
          . ' use Developer::Dashboard::JSON qw(json_encode json_decode);'
          . ' use Developer::Dashboard::PathRegistry;'
          . ' use Developer::Dashboard::Crypto::PBKDF2;'
          . ' Developer::Dashboard::Crypto::PBKDF2->derive_sha256('
          . ' password => q{probe}, salt => q{probe-salt}, iterations => 1 );'
          . ' print qq{probe-ok\n};',
    );
    return $class->probe_child(@command) eq 'affected' ? 1 : 0;
}

1;

__END__

=pod

=head1 NAME

Local::LibcryptoClashProbe - detect the dual-libcrypto clash before it aborts a test

=head1 PURPOSE

Run a probe child that loads the Auth chain and derives once
through its derivation funnel, and classify the outcome:
'affected' when the child shows the clash signature (the
unsafe-load libcrypto warning, or death by signal 6), 'clean'
when it completes quietly, and 'error' when it fails any other
way - a distinction the gates rely on, because an ordinary
failure must never be masked as a skip.

=head1 WHY IT EXISTS

Item 71: on an affected machine the two pure Auth test files
die with signal 6 before any subtest can report, so the files
cannot detect their own situation from inside. The detection
has to happen in a child process that can die safely, with the
decision made by the parent - this module is that mechanism,
in the t/108 gate shape.

=head1 WHEN TO USE

Use at the head of a test file whose own loads can abort on a
dual-libcrypto machine, before those loads happen. Do not use
it to skip around ordinary failures: only a positive 'affected'
classification is a skip reason.

=head1 HOW TO USE

    BEGIN {
        require Local::LibcryptoClashProbe;
        if ( Local::LibcryptoClashProbe->auth_chain_affected ) {
            print "1..0 # SKIP ...\n";
            exit 0;
        }
    }

classify() is also callable directly over a captured child
result (stderr, exit, signal) for tests of the detector itself.

=head1 WHAT USES IT

The item 71 gates at the head of t/1025-auth-legacy-rehash.t
and t/57-hunt-auth.t; its decisions are pinned by
t/1038-libcrypto-clash-probe.t.

=head1 EXAMPLES

The classifications over three captured child results:

    warning on stderr, exit 0   -> affected
    no output, signal 6         -> affected
    ordinary die, exit 255      -> error

=cut
