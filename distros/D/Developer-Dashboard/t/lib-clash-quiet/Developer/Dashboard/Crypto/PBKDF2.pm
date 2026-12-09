package Developer::Dashboard::Crypto::PBKDF2;

# A test double for the derivation funnel, in its quiet form: a
# derivation returns a fixed digest with no warning and no
# signal - the healthy-machine shape, against which the probe
# must still report clean once its child derives.

use strict;
use warnings;

sub native_available { return 1 }

sub derive_sha256 {
    return 'f120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b';
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::Crypto::PBKDF2 - quiet derivation double for the clash probe pins

=head1 PURPOSE

Stand in for the real PBKDF2 in a probe child: derivations
return a fixed digest quietly, so the probe child completes
cleanly even when it derives - the healthy environment, under
which the gate must not skip.

=head1 WHY IT EXISTS

The companion guard to the clashing double: once the item 75
probe child derives before it reports, the gate gains the power
to skip - and a probe that reported affected everywhere would
mask real work as clash skips. This double pins the other side:
a child that derives cleanly still classifies clean.

=head1 WHEN TO USE

Use only from t/1038-libcrypto-clash-probe.t, by placing this
file's directory first in the @INC the probe child is built
from. Never in product code.

=head1 HOW TO USE

    local @INC = ( 't/lib-clash-quiet', @INC );
    my $affected = Local::LibcryptoClashProbe->auth_chain_affected;

The answer must be false: derivation happened, nothing clashed.

=head1 WHAT USES IT

t/1038-libcrypto-clash-probe.t, the derive-trigger pins for
Local::LibcryptoClashProbe.

=head1 EXAMPLES

The double's whole behaviour:

    loading the chain   -> quiet, probe-ok
    one derivation      -> a fixed 64-hex-digit digest, quiet

=cut
