package Developer::Dashboard::Crypto::PBKDF2;

# A test double for the derivation funnel, in its clashing form:
# loading is quiet, but a derivation prints the unsafe-libcrypto
# warning and kills its own process with signal 6 - the
# derive-triggered form of the item 71 clash, under which a probe
# that only loads the Auth chain reports a false clean.

use strict;
use warnings;

sub native_available { return 1 }

sub derive_sha256 {
    print STDERR "WARNING: $^X is loading libcrypto in an unsafe way\n";
    kill 6, $$;
    return 'unreachable';
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::Crypto::PBKDF2 - clashing derivation double for the clash probe pins

=head1 PURPOSE

Stand in for the real PBKDF2 in a probe child: loads quietly,
and on the first derivation reproduces the dual-libcrypto
clash signature - the unsafe-load warning on stderr and death
by signal 6.

=head1 WHY IT EXISTS

The item 75 verdict: the clash is derive-triggered, so a gate
probe child that only loads the Auth chain can never see it and
reports a false clean on exactly the machines the gate exists
for. Pinning that requires an environment where loading is
clean and deriving clashes, which no real machine in the suite
provides on demand - this double is that environment.

=head1 WHEN TO USE

Use only from t/1038-libcrypto-clash-probe.t, by placing this
file's directory first in the @INC the probe child is built
from. Never in product code, and never where a real derivation
is wanted.

=head1 HOW TO USE

    local @INC = ( 't/lib-clash-fires', @INC );
    my $affected = Local::LibcryptoClashProbe->auth_chain_affected;

A probe whose child derives reports affected; a probe whose
child only loads reports clean - the false clean under pin.

=head1 WHAT USES IT

t/1038-libcrypto-clash-probe.t, the derive-trigger pins for
Local::LibcryptoClashProbe.

=head1 EXAMPLES

The double's whole behaviour:

    loading the chain   -> quiet, probe-ok
    one derivation      -> warning on stderr, signal 6

=cut
