use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Local::LibcryptoClashProbe ();
use Test::More;

# The detector behind the item 71 gates, pinned both ways. The
# classification is the whole mechanism: if it called an ordinary
# failure 'affected', real defects would be masked as skips; if it
# missed either clash signature, the gated files would still abort
# on an affected machine. So each signature is pinned on its own,
# and the ordinary-failure shapes are pinned as NOT affected.

my $probe = 'Local::LibcryptoClashProbe';

# classify(): the pure decision over a captured child result.
is( $probe->classify( stderr => "perl is loading libcrypto in an unsafe way\n", exit => 0, signal => 0 ),
    'affected', 'the unsafe-load warning alone classifies a child as affected' );
is( $probe->classify( stderr => '', exit => 0, signal => 6 ),
    'affected', 'death by signal 6 alone classifies a child as affected' );
is( $probe->classify( stderr => '', exit => 0, signal => 0 ),
    'clean', 'a quiet successful child classifies as clean' );
is( $probe->classify( stderr => "some other warning\n", exit => 0, signal => 0 ),
    'clean', 'an unrelated warning does not classify a child as affected' );
is( $probe->classify( stderr => "Died at fixture line 1.\n", exit => 255, signal => 0 ),
    'error', 'an ordinary die classifies as error, never as affected' );
is( $probe->classify( stderr => "Can't locate Foo.pm in \@INC\n", exit => 2, signal => 0 ),
    'error', 'a load failure classifies as error, never as affected' );

# probe_child(): the same decisions end to end, through real child
# processes shaped like the three outcomes.
my $dir = tempdir( CLEANUP => 1 );
my %fixture = (
    warning => "print STDERR qq{perl is loading libcrypto in an unsafe way\n}; exit 0;\n",
    abort   => "kill 6, \$\$;\n",
    clean   => "print qq{ok\n}; exit 0;\n",
    die     => "die qq{an ordinary failure\n};\n",
);
for my $name ( sort keys %fixture ) {
    my $path = File::Spec->catfile( $dir, "$name.pl" );
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $fixture{$name};
    close $fh;
    $fixture{$name} = $path;
}
is( $probe->probe_child( $^X, $fixture{warning} ), 'affected',
    'a child printing the unsafe-load warning probes as affected' );
is( $probe->probe_child( $^X, $fixture{abort} ), 'affected',
    'a child dying by SIGABRT probes as affected' );
is( $probe->probe_child( $^X, $fixture{clean} ), 'clean',
    'a child completing quietly probes as clean' );
is( $probe->probe_child( $^X, $fixture{die} ), 'error',
    'a child dying ordinarily probes as error, not affected' );

# The live probe agrees with itself: the Auth-chain child run
# through probe_child and through auth_chain_affected gives the
# same answer on whatever machine this runs on. The inline child
# is the same probe - same chain, and the same single derivation
# (item 75) - so the agreement is between like and like. (On this
# Linux machine both read clean; the pin is the agreement, not
# the machine's state.)
my @inc = grep { defined && -d } @INC;
my $live = $probe->probe_child(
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
is( $probe->auth_chain_affected() ? 'affected' : 'not-affected',
    $live eq 'affected' ? 'affected' : 'not-affected',
    'the live Auth-chain probe and auth_chain_affected agree' );

# The derive-trigger pins (item 75). The clash fires on the
# first derivation, not on loading the chain, so the probe child
# must derive before it reports - a child that only loads
# reports a false clean on exactly the machines the gate exists
# for. The doubles sit at the derivation funnel itself,
# Developer::Dashboard::Crypto::PBKDF2: every Auth derivation
# passes through it, and only a derivation can fire the clashing
# one. Each double's directory goes first in the @INC the probe
# child is built from.
my $fires_dir = File::Spec->catdir( $FindBin::Bin, 'lib-clash-fires' );
my $quiet_dir = File::Spec->catdir( $FindBin::Bin, 'lib-clash-quiet' );
{
    local @INC = ( $fires_dir, @INC );
    ok( $probe->auth_chain_affected(),
        'a clash that fires on derivation is reported affected, not a false clean' );
}
{
    local @INC = ( $quiet_dir, @INC );
    ok( !$probe->auth_chain_affected(),
        'a child that derives cleanly still reports clean' );
}

done_testing;

__END__

=pod

=head1 NAME

t/1038-libcrypto-clash-probe.t - the dual-libcrypto detector, pinned both ways

=head1 PURPOSE

Pin Local::LibcryptoClashProbe's classification: the unsafe-load
warning and death by signal 6 classify a child as affected; a
quiet success classifies as clean; an ordinary failure classifies
as error and never as affected, so the gates built on the probe
cannot mask a real defect as a skip.

=head1 WHY IT EXISTS

Item 71: the two pure Auth test files abort on an affected
machine before they can report anything, so they gate on this
probe in the t/108 shape. A detector that merely skipped
everything would meet the letter of a skip and none of its
purpose; this file pins the detector's decisions against fixture
children shaped like each outcome, plus the live probe's
self-agreement.

=head1 WHEN TO USE

Run whenever Local::LibcryptoClashProbe changes, whenever a new
file takes the clash gate, and when a skip on an affected machine
needs its reason checked.

=head1 HOW TO USE

    prove -v t/1038-libcrypto-clash-probe.t

The classification cases run in memory; the fixture cases write
four small child scripts to a temporary directory and probe each
through a real child process.

=head1 WHAT USES IT

Nothing calls this file; it is a suite test. The module it pins,
t/lib/Local/LibcryptoClashProbe.pm, is used by the item 71
gates at the head of t/1025-auth-legacy-rehash.t and
t/57-hunt-auth.t.

=head1 EXAMPLES

The four fixture children and the classification each must get:

    warning child  -> affected
    SIGABRT child  -> affected
    clean child    -> clean
    ordinary die   -> error

=cut
