use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

# All the girls of the TV series, up to StarDetective.
my @girls = Acme::PrettyCure->girls('AllStar');

is scalar(@girls), 91, 'pretty cure allstar';

# The teams of the movies across the series: as many as the girls in the table of the movies in
# ja.wikipedia.org/wiki/プリキュアシリーズ, and the girls only of the movies the count is without.
my %count = (
    AllStarDX1            => 14,
    AllStarDX2            => 17,
    AllStarDX3            => 21,
    AllStarNewStage       => 29,
    AllStarNewStage2      => 32,
    AllStarNewStage3      => 36 + 1,    # CureEcho
    AllStarSpringCarnival => 40,
    AllStarMiracleMagic   => 44,
    DreamStars            => 12,
    SuperStars            => 12,
    AllStarMemories       => 55,
    MiracleUniverse       => 15,
    MiracleLeap           => 13,
    AllStarF              => 79 + 1,    # CurePuka
);
for my $team (sort keys %count) {
    is scalar(my @g = Acme::PrettyCure->girls($team)), $count{$team}, "pretty cure $team";
}

# The girls only of the movies are in the teams of the movies, but not in AllStar.
my %allstar = map { ref($_) =~ s/.*:://r => 1 } @girls;
for my $name (qw(CureEcho CureMofurun CureSupreme CurePuka)) {
    ok(!$allstar{$name}, "$name is not in AllStar");
}
my %ns3 = map { ref($_) =~ s/.*:://r => 1 } Acme::PrettyCure->girls('AllStarNewStage3');
ok($ns3{CureEcho}, 'CureEcho is in AllStarNewStage3');

done_testing;
