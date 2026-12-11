use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use Encode qw(decode_utf8);

# The movies (Acme::PrettyCure::Movie), and the girls only of the movies (#45).

use Acme::PrettyCure;

my $hc = Acme::PrettyCure->movie('HappinessChargeMovie');
isa_ok($hc, ['Acme::PrettyCure::Movie'], 'movie');
is($hc->title,         '映画 ハピネスチャージプリキュア! 人形の国のバレリーナ', 'title');
is($hc->released->ymd, '2014-10-11',                   'released');
is($hc->work->name,    'HappinessCharge',              'the movie of a series');
ok(!$hc->is_crossover, 'not across the series');
is(
    [ map { ref =~ s/.*:://r } $hc->girls ],
    [qw(CureLovely CurePrincess CureHoney CureFortune)],
    'the girls of its series'
);

# A movie of a series with guests: the girls of the series, then the guests.
is(
    [ Acme::PrettyCure->movie('MahoGirlsMovie')->member_names ],
    [qw(CureMiracle CureMagical CureFelice CureMofurun)],
    'MahoGirlsMovie has CureMofurun'
);
is(
    [ Acme::PrettyCure->movie('TropicalMovie')->member_names ],
    [
        qw(CureSummer CureCoral CurePapaya CureFlamingo CureLaMer),
        qw(CureBlossom CureMarine CureSunshine CureMoonlight),
    ],
    'TropicalMovie has the girls of HeartCatch'
);

my $f = Acme::PrettyCure->movie('AllStarF');
ok($f->is_crossover, 'AllStarF is across the series');
is($f->work,                  undef, 'and is the movie of no series');
is([ map { ref } $f->girls ], [ map { ref } Acme::PrettyCure->girls('AllStarF') ], 'its team');

# AllStarMemories is across the series, and a movie of Hugtto as well.
my $memories = Acme::PrettyCure->movie('AllStarMemories');
ok($memories->is_crossover, 'AllStarMemories is across the series');
is($memories->work->name, 'Hugtto', 'and a movie of Hugtto');

my @movies = Acme::PrettyCure->movies;
is(scalar @movies,    35,                   'all the movies');
is($movies[0]->name,  'MaxHeartMovie',      'the first movie');
is($movies[-1]->name, 'StarDetectiveMovie', 'the last movie');
is(
    [ map { $_->released->ymd } @movies ],
    [ sort map { $_->released->ymd } @movies ],
    'in the order they were released'
);

is(
    [ map { $_->name } Acme::PrettyCure->work('MaxHeart')->movies ],
    [qw(MaxHeartMovie MaxHeartMovie2)],
    'the movies of a series'
);
is([ map { $_->name } Acme::PrettyCure->work('Hugtto')->movies ],
    ['AllStarMemories'], 'the movie of Hugtto');
is([ Acme::PrettyCure->work('HirogaruSky')->movies ], [], 'HirogaruSky has no movie of its own');

like(
    dies { Acme::PrettyCure->movie('NoSuchMovie') },
    qr/\Acan't find NoSuchMovie at pretty cure/,
    'unknown movie'
);

# The girls only of the movies transform on their own.
my $mofurun = (Acme::PrettyCure->girls('MahoGirlsMovie'))[-1];
is $mofurun->name, 'モフルン', 'モフルン';
is_output sub { $mofurun->transform }, <<EOS, 'what CureMofurun says';
モフモフモフルン!キュアモフルン!
EOS
is $mofurun->name, 'キュアモフルン', 'transformed';

# What CureSupreme and CurePuka say is not known: they transform without a word.
for my $name (qw(CureSupreme CurePuka)) {
    my ($girl) = Acme::PrettyCure->_get($name);
    is_output sub { $girl->transform }, '', "$name says nothing";
    ok($girl->is_precure, "$name is transformed");
    is([ $girl->challenge ],    [], "$name has no challenge");
    is(scalar $girl->challenge, '', "$name: an empty string in scalar context");
}

# The girls of a movie of more than one series transform, each series with its own girls (#68).
subtest 'the girls of a movie transform' => sub {
    for my $name (map { $_->name } Acme::PrettyCure->movies) {
        my ($leader, @buddies) = Acme::PrettyCure->girls($name);
        ok(
            lives {
                quietly { $leader->transform(@buddies) }
            },
            $name
        ) or note $@;
    }

    my ($flora, @buddies) = Acme::PrettyCure->girls('DreamStars');
    my $output = '';
    {
        open my $out, '>', \$output or die $!;
        local *STDOUT = $out;
        $flora->transform(@buddies);
    }
    $output = decode_utf8($output) =~ s/\e\[[0-9;]*m//gr;
    like(
        $output,
        qr/^Go! プリンセスプリキュア!\n.*^魔法つかいプリキュア!\n.*^キラキラ☆プリキュアアラモード!\n\z/ms,
        'DreamStars: each series after the other, with its finale'
    );

  # Every girl but CureFelice: the third girl of a pair does not transform with it, in the TV series
  # either (MaxHeart and ShinyLuminous, as t/data/golden.json records).
    for my $girl ($flora, @buddies) {
        my $name = ref($girl) =~ s/.*:://r;
        next if $name eq 'CureFelice';
        ok($girl->is_precure, "$name is transformed");
    }

    # A girl of another series who has transformed already is passed over.
    my ($miracle, $magical) = Acme::PrettyCure->girls('MahoGirls');
    quietly { $miracle->transform($magical) };
    my ($princess, @princesses) = Acme::PrettyCure->girls('GoPrincess');
    ok(
        lives {
            quietly { $princess->transform(@princesses, $miracle, $magical) }
        },
        'with buddies of another series transformed already'
    ) or note $@;
};

done_testing;
