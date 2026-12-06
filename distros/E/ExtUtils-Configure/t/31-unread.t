use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $good = "int main(void) { return 0; }\n";
my $dir = Fixture::dist(
    'lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'),
    'src/engine.c'     => "#ifdef SOME_HAVE_READ\nint x;\n#endif\n#ifdef SOME_HAVE_READ_TOO_LONG\n#endif\n",
    'blib/arch/old.h'  => "#define SOME_HAVE_UNREAD 1\n",
);

sub configure {
    my (@more) = @_;
    return Fixture::in_dir($dir, sub {
        my ($said) = Fixture::quietly(sub {
            ExtUtils::Configure::arguments(NAME => 'Some::Dist', @more);
        });
        return $said;
    });
}

my @probes = (
    { name => 'a', code => $good, define => 'SOME_HAVE_READ' },
    { name => 'b', code => $good, define => 'SOME_HAVE_UNREAD=3' },
);

{
    my $said = configure(probes => \@probes);
    like($said, qr/^ExtUtils::Configure: set by a probe and read by no source: SOME_HAVE_UNREAD$/m,
        'of two names set, the one no source holds is printed, and blib is not a source');
}

{
    my $said = configure(probes => \@probes, config_h => { file => 'src/config.h', prefix => '' });
    like($said, qr/read by no source: SOME_HAVE_UNREAD$/m, 'the written header is not a source that reads it');
}

{
    my $said = configure(probes => [ $probes[0] ]);
    unlike($said, qr/read by no source/, 'every name read, nothing printed');
}

{
    my $said = configure(probes => [ { name => 'a', code => $good, define => 'SOME_HAVE_REA' } ]);
    like($said, qr/read by no source: SOME_HAVE_REA$/m, 'a name that only begins a longer one is not read');
}

done_testing;
