use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

# `girls` with a team that does not exist dies with the name of that team. The message used to be
# in single quotes, so it said "$team" itself (#7).

use Acme::PrettyCure;

like(
    dies { Acme::PrettyCure->girls('NoSuchTeam') },
    qr/\Acan't find NoSuchTeam at pretty cure\n\z/,
    'the message names the team, without the place in the code',
);

is(Acme::PrettyCure->girl('CureBlack')->name, '美墨なぎさ', 'a girl by the name of her class');
like(
    dies { Acme::PrettyCure->girl('NoSuchGirl') },
    qr/\Acan't find NoSuchGirl at pretty cure\n\z/,
    'a girl who is not there'
);

ok(lives { Acme::PrettyCure->girls }, 'no team is First');
is(
    [ map { ref } Acme::PrettyCure->girls(undef) ],
    [ map { ref } Acme::PrettyCure->girls('First') ],
    'undef is First too'
);
for my $false (0, '') {
    like(
        dies { Acme::PrettyCure->girls($false) },
        qr/\Acan't find \Q$false\E at pretty cure\n\z/,
        "'$false' is a team that is not there, not First"
    );
}

done_testing;
