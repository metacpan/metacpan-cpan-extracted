use v5.24;
use warnings;
use Config;
use Test::More;
use IPC::Open2;
use Crypt::MLDSA;
require './xt/harness.pl';

my $exe = harness('openssl', ldflags => $Config{cc} eq 'cl' ? 'libcrypto.lib' : '-lcrypto');
my $msg = "a\0b\xff";

for my $set (qw(ML-DSA-44 ML-DSA-65 ML-DSA-87)) {
    my $key = Crypt::MLDSA::PrivateKey->generate($set);
    my $pk = $key->public_key;
    my $raw = $pk->export_raw;
    for my $ctx ('', "\0\xff" . 'a' x 253) {
        my $case = "$set context " . length($ctx);
        my $pid = open2(my $out, my $in, $exe, $set);
        binmode $_ for $in, $out;
        print $in $key->export_seed, pack('CC', length($msg), length($ctx)),
            $msg, $ctx, $key->sign($msg, $ctx);
        close $in or die $!;
        local $/;
        my $reply = <$out>;
        waitpid $pid, 0;
        is $?, 0, "$case OpenSSL verifies" or next;
        ok substr($reply, 0, length($raw), '') eq $raw, "$case public key";
        ok $pk->verify($reply, $msg, $ctx), "$case Perl verifies";
    }
}
done_testing;
