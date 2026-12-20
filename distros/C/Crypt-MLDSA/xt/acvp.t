use v5.24;
use warnings;
use experimental 'signatures';
use Test::More;
use IPC::Open2;
use Crypt::MLDSA;
require './t/vectors.pl';
require './xt/harness.pl';

is system(harness('failures')), 0, 'native failure paths';
my $backend = Crypt::MLDSA->backend_info->{implementation};
my $native = $backend ne 'portable C';
my $exe = harness('acvp', native => $native);
my @implementations = ('portable C');
push @implementations, 'NEON' if $backend eq 'NEON+SHA3';
push @implementations, $backend if $native;
my @runners;
for my $impl (@implementations) {
    my $pid = open2(my $out, my $in, $exe, $impl);
    binmode $_ for $in, $out;
    push @runners, [$impl, $in, $out, $pid];
}
my %sets = (
    'ML-DSA-44' => [0, 1312, 2560, 2420],
    'ML-DSA-65' => [1, 1952, 4032, 3309],
    'ML-DSA-87' => [2, 2592, 4896, 4627],
);

sub interface ($mode, $g) {
    return 0 if $mode eq 'keyGen';
    if ($g->{signatureInterface} eq 'internal') {
        die 'Missing externalMu' unless JSON::PP::is_bool($g->{externalMu});
        return $g->{externalMu} ? 3 : 2;
    }
    die 'Unknown interface' unless $g->{signatureInterface} eq 'external';
    return 1 if $g->{preHash} eq 'pure';
    return 4 if $g->{preHash} eq 'preHash';
    die 'Unknown preHash';
}

for my $suite (qw(keyGen-FIPS204 sigVer-FIPS204 sigGen-FIPS204 sigGen-FIPS204-tr1)) {
    my ($mode, $revision) = split /-/, $suite, 2;
    my ($prompt, $results) = map {
        vector('nist', "ML-DSA-$suite/$_.json")
    } qw(prompt expectedResults);
    for ($prompt, $results) {
        die $suite unless $_->{algorithm} eq 'ML-DSA' && $_->{mode} eq $mode
            && $_->{revision} eq $revision && $_->{vsId} == $prompt->{vsId};
    }
    my (%groups, %cases);
    my ($executed, $rejected, $unsupported) = (0, 0, 0);
    for my $g ($prompt->{testGroups}->@*) {
        my $group = shift $results->{testGroups}->@*;
        my $set = $g->{parameterSet};
        my $gid = $g->{tgId};
        die $suite unless exists $sets{$set} && $gid == $group->{tgId}
            && !$groups{$gid}++ && $g->{testType} eq 'AFT';
        my $interface = interface($mode, $g);
        my ($index, $pklen, $sklen, $siglen) = $sets{$set}->@*;
        my $verify = $mode eq 'sigVer';
        my $format = $mode eq 'sigGen' ? ($g->{keyFormat} // 'expanded') : 'seed';
        die $suite unless $format eq 'seed' || $format eq 'expanded';
        die $suite if $mode eq 'sigGen' && !JSON::PP::is_bool($g->{deterministic});
        my $keytype = $verify ? 2 : $format eq 'expanded' ? 1 : 0;
        my $field = (qw(seed sk pk))[$keytype];
        my $keylen = (32, $sklen, $pklen)[$keytype];
        for my $t ($g->{tests}->@*) {
            my $r = shift $group->{tests}->@*;
            my $id = "$suite $set tgId $gid tcId $t->{tcId}";
            die $id unless $t->{tcId} == $r->{tcId} && !$cases{$t->{tcId}}++;
            if ($interface == 4) {
                ++$unsupported;
                next;
            }
            ++$executed;
            my $key = octets($t->{$field}, $keylen);
            my $message = !$interface ? ''
                : $interface == 3 ? octets($t->{mu}, 64) : octets($t->{message});
            my $ctx = $interface == 1 ? octets($t->{context}) : '';
            my $payload;
            if (!$interface) {
                my $sk = Crypt::MLDSA::PrivateKey->from_seed($set, $key);
                my $pk = octets($r->{pk}, $pklen);
                ok $sk->public_key->export_raw eq $pk, "$id XS public key";
                $payload = $pk . octets($r->{sk}, $sklen);
            } elsif ($verify) {
                my $sig = octets($t->{signature}, $siglen);
                die $id unless JSON::PP::is_bool($r->{testPassed});
                ++$rejected unless $r->{testPassed};
                if ($interface == 1) {
                    my $pk = Crypt::MLDSA::PublicKey->from_raw($set, $key);
                    is !!$pk->verify($sig, $message, $ctx), !!$r->{testPassed}, "$id XS";
                }
                $payload = $sig . pack('C', $r->{testPassed});
            } else {
                my $rnd = $g->{deterministic} ? "\0" x 32 : octets($t->{rnd}, 32);
                my $sig = octets($r->{signature}, $siglen);
                if (!$keytype && $interface == 1) {
                    my $sk = Crypt::MLDSA::PrivateKey->from_seed($set, $key);
                    ok fixed_sign($sk, $rnd, $message, $ctx) eq $sig, "$id XS signature";
                }
                $payload = $sig . $rnd;
            }
            for my $runner (@runners) {
                my ($impl, $in, $out) = @$runner;
                say $in join ' ', $index, $interface, $keytype, length($message), length($ctx);
                print $in $key, $message, $ctx, $payload;
                is scalar <$out>, "ok\n", "$id $impl" or BAIL_OUT("$id $impl");
            }
        }
        die $suite if $group->{tests}->@*;
    }
    die $suite if $results->{testGroups}->@*;
    note "$suite $executed executed, $rejected rejected, $unsupported prehash unsupported, 0 skipped";
}
for my $runner (@runners) {
    my ($impl, $in, $out, $pid) = @$runner;
    close $in;
    waitpid $pid, 0;
    is $?, 0, "$impl harness";
}
done_testing;
