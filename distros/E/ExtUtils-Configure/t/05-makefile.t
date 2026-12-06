use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure 0.01;

my $dir = Fixture::dist(
    'lib/Game/Poker.pm' => Fixture::module('Game::Poker', '0.07'),
    'lib/Game/Poker/Hand.pm' => Fixture::module('Game::Poker::Hand', '0.07'),
    'MANIFEST' => "MANIFEST\nlib/Game/Poker.pm\nlib/Game/Poker/Hand.pm\n",
);

Fixture::in_dir($dir, sub {
    Fixture::quietly(sub {
        WriteMakefile(
            NAME          => 'Game::Poker',
            AUTHOR        => 'A. Author <author@example.com>',
            VERSION_FROM  => 'lib/Game/Poker.pm',
            LICENSE       => 'artistic_2',
            TEST_REQUIRES => { 'Test::More' => '0' },
            clean         => { FILES => 'scratch.out' },
        );
    });
});

ok(-f "$dir/Makefile", 'a Makefile is written');
my $makefile = Fixture::read_file("$dir/Makefile");

my @tarflags = Fixture::macro($makefile, 'TARFLAGS');
ok(@tarflags >= 1, 'TARFLAGS is in the Makefile');
is($tarflags[-1], '--format=ustar -c -v -f', 'and the last line of it is the ustar one');

is((Fixture::macro($makefile, 'NAME'))[0], 'Game::Poker', 'the name');
is((Fixture::macro($makefile, 'VERSION'))[0], '0.07', 'the version');
is((Fixture::macro($makefile, 'COMPRESS'))[0], 'gzip -9f', 'gzip');

like($makefile, qr/scratch\.out/, 'the clean list holds what the file gave');
unlike($makefile, qr/Game-Poker-\*/, 'and no glob of the dist name');
like($makefile, qr/Game\/Poker\/Hand\.pm/, "MakeMaker's own scan found the second module");

SKIP: {
    my $meta = Fixture::mymeta($dir);
    skip "MakeMaker $ExtUtils::MakeMaker::VERSION writes no MYMETA.json", 1 unless defined $meta;
    like($meta, qr/"ExtUtils::Configure"\s*:\s*"0\.01"/, 'MYMETA asks for the module at configure');
}

done_testing;
