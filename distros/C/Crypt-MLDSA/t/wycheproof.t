use v5.24;
use warnings;
use Test::More;
use Crypt::MLDSA;
require './t/vectors.pl';

for my $level (44, 65, 87) {
    my $set = "ML-DSA-$level";
    for my $kind (qw(verify sign_seed)) {
        my $data = vector('wycheproof', "mldsa_${level}_${kind}_test.json");
        die 'Unknown schema' unless $data->{algorithm} eq $set
            && $data->{schema} eq "mldsa_${kind}_schema.json";
        my (%seen, $groups, $rejected, $unsupported);
        for my $group ($data->{testGroups}->@*) {
            ++$groups;
            my $sign = $kind eq 'sign_seed';
            die 'Wrong group' unless $group->{type} eq ($sign ? 'MlDsaSign' : 'MlDsaVerify');
            for my $t ($group->{tests}->@*) {
                my $id = $t->{tcId};
                my $name = "$set $kind group $groups tcId $id";
                die $name unless $id && !$seen{$id}++ && $t->{result} =~ /\A(?:valid|invalid)\z/;
                my %flags = map { $_ => 1 } $t->{flags}->@*;
                die $name if grep { $_ ne "InvalidSignature" && !exists $data->{notes}{$_} } keys %flags;
                my $valid = $t->{result} eq 'valid';
                ++$rejected unless $valid;
                my $seed = $sign ? octets($group->{privateSeed}) : undef;
                if ($flags{IncorrectPrivateKeyLength}) {
                    eval { Crypt::MLDSA::PrivateKey->from_seed($set, $seed) };
                    like $@, qr/seed length/, $name;
                    next;
                }
                my $raw = octets($group->{publicKey});
                if ($flags{IncorrectPublicKeyLength}) {
                    eval { Crypt::MLDSA::PublicKey->from_raw($set, $raw) };
                    like $@, qr/public key length/, $name;
                    next;
                }
                my $pk = Crypt::MLDSA::PublicKey->from_raw($set, $raw);
                my $sk;
                if ($sign) {
                    $sk = Crypt::MLDSA::PrivateKey->from_seed($set, $seed);
                    ok $sk->public_key->export_raw eq $raw, "$name public key";
                }
                if ($flags{Internal}) {
                    ++$unsupported;
                    note "$name requires external mu";
                    next;
                }
                my $sig = octets($t->{sig});
                my @input = (octets($t->{msg}), octets($t->{ctx} // ''));
                if ($flags{InvalidContext}) {
                    eval { $sign ? $sk->sign(@input) : $pk->verify($sig, @input) };
                    like $@, qr/Context exceeds/, $name;
                    next;
                }
                if ($sign) {
                    my $rnd = octets($t->{rnd} // ('00' x 32));
                    ok fixed_sign($sk, $rnd, @input) eq $sig, "$name signature";
                }
                is !!$pk->verify($sig, @input), !!$valid, $name;
            }
        }
        is scalar keys %seen, $data->{numberOfTests}, "$set $kind count";
        note sprintf '%d executed, %d rejected, %d unsupported, 0 skipped',
            scalar(keys %seen) - ($unsupported // 0), $rejected // 0, $unsupported // 0;
    }
}
done_testing;
