use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $dir = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'));
my $bad = "int main(void) { return euc_no_such_name; }\n";

{
    my ($exit, $said) = Fixture::child($dir, sub {
        ExtUtils::Configure::WriteMakefile(
            NAME   => 'Some::Dist',
            probes => [
                { name => 'libcrypto', code => $bad, required => 1,
                  no => 'libcrypto 1.1.0 or later was not found', hint => 'install libssl-dev' },
            ],
        );
    });
    is($exit, 0, 'a required probe that answers no exits 0');
    like($said, qr/^OS unsupported: libcrypto 1\.1\.0 or later was not found$/m, 'and prints OS unsupported with its sentence');
    like($said, qr/^install libssl-dev$/m, 'and its hint');
    ok(!-e "$dir/Makefile", 'and no Makefile is written');
}

{
    my ($exit, $said) = Fixture::child($dir, sub {
        ExtUtils::Configure::arguments(
            NAME   => 'Some::Dist',
            probes => [ { name => 'thing', code => $bad, required => 1 } ],
        );
    });
    is($exit, 0, 'with no sentence of its own it still exits 0');
    like($said, qr/^OS unsupported: thing was not found$/m, 'and names the probe');
}

{
    my ($exit, $said) = Fixture::child($dir, sub {
        ExtUtils::Configure::arguments(
            NAME   => 'Some::Dist',
            probes => [ { name => 'thing', code => "int main(void) { return 0; }\n", required => 1 } ],
        );
    });
    is($exit, 7, 'a required probe that answers yes carries on');
}

done_testing;
