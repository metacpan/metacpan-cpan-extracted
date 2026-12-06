use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $good = "int main(void) { return 0; }\n";
my $bad  = "int main(void) { return euc_no_such_name; }\n";
my @probes = (
    { name => 'zed', code => $good, define => 'HAVE_ZED' },
    { name => 'not', code => $bad, define => 'HAVE_NOT', absent => 'NO_NOT' },
    { name => 'alpha', code => $good, define => 'HAVE_ALPHA=2' },
    { name => 'none', code => $bad, define => 'HAVE_NONE' },
);

my $dir = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'));

sub configure {
    my (@more) = @_;
    return Fixture::in_dir($dir, sub {
        my (undef, $args) = Fixture::quietly(sub {
            ExtUtils::Configure::arguments(NAME => 'Some::Dist', @more);
        });
        return $args;
    });
}

{
    my $args = configure(probes => \@probes, config_h => 'include/some/config.h');
    is(Fixture::read_file("$dir/include/some/config.h"), <<'H', 'three names in, in order, under a guard');
/* Written by ExtUtils::Configure when Makefile.PL ran. */
#ifndef SOME_CONFIG_H
#define SOME_CONFIG_H
#define HAVE_ZED 1
#define NO_NOT 1
#define HAVE_ALPHA 2
#endif
H
    ok(!exists $args->{DEFINE}, 'DEFINE is left alone');
    like($args->{clean}{FILES}, qr{\binclude/some/config\.h\b}, 'the header is in the clean list');
}

{
    configure(probes => \@probes, config_h => { file => 'cfg.h', prefix => 'SOME_', guard => 'MY_GUARD' });
    my $text = Fixture::read_file("$dir/cfg.h");
    like($text, qr/^#ifndef MY_GUARD$/m, 'a guard that is given is used');
    like($text, qr/^#define SOME_HAVE_ZED 1$/m, 'a prefix goes before each name');
    like($text, qr/^#define SOME_HAVE_ALPHA 2$/m, 'and before a name with a value');
}

{
    configure(config_h => 'empty.h');
    is(Fixture::read_file("$dir/empty.h"), <<'H', 'with no probe the header is still written, for the source that includes it');
/* Written by ExtUtils::Configure when Makefile.PL ran. */
#ifndef EMPTY_H
#define EMPTY_H
#endif
H
}

{
    my $args = configure(probes => \@probes);
    is($args->{DEFINE}, '-DHAVE_ZED -DNO_NOT -DHAVE_ALPHA=2', 'with no config_h the names are -D flags');
}

done_testing;
