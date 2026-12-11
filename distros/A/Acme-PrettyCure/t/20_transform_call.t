use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use experimental qw(class builtin);

# A girl transforms by the name of the call of her series (#51): `dual_aurora_wave`, or the words in
# Japanese without the marks, `デュアルオーロラウェイブ`.

use Acme::PrettyCure;
use Acme::PrettyCure::Data;

sub transformed_by ($method, $team, $buddies = undef) {
    my ($girl, @rest) = Acme::PrettyCure->girls($team);
    my @buddies = defined $buddies ? @rest[ 0 .. $buddies - 1 ] : @rest;
    my $output  = '';
    {
        open my $out, '>', \$output or die $!;
        local *STDOUT = $out;
        $girl->$method(@buddies);
    }
    return ($girl, $output);
}

sub transformed ($team, $buddies = undef) {
    my ($girl, @rest) = Acme::PrettyCure->girls($team);
    my @buddies = defined $buddies ? @rest[ 0 .. $buddies - 1 ] : @rest;
    my $output  = '';
    {
        open my $out, '>', \$output or die $!;
        local *STDOUT = $out;
        $girl->transform(@buddies);
    }
    return $output;
}

my ($nagisa, $output) = transformed_by('dual_aurora_wave', 'First');
ok($nagisa->is_precure, 'dual_aurora_wave transforms her');
is($output, transformed('First'), 'as transform does');

($nagisa) = transformed_by('デュアルオーロラウェイブ', 'First');
ok($nagisa->is_precure, 'and so does the name in Japanese');

is(Acme::PrettyCure::Girl::japanese_method_name('デュアル・オーロラ・ウェイブ!'),
    'デュアルオーロラウェイブ', 'the name in Japanese is the words without the marks');

# Each series with a call, by each name of it: the girls of the series transform as with transform.
my %calls = Acme::PrettyCure::Data->transform_calls;
for my $series (Acme::PrettyCure::Data->series_names) {
    my $series_calls = Acme::PrettyCure::Data->series($series)->{transform}{calls} or next;
    for my ($name, $words) (%$series_calls) {
        my ($girl, $output) = transformed_by($name, $series);
        ok($girl->is_precure, "$series: $name transforms her");
        is($output, transformed($series), "$series: $name says what transform says");
        my $japanese = Acme::PrettyCure::Girl::japanese_method_name($words);
        ok($girl->can($japanese), "$series: and $japanese is a method");
    }
}

# A girl with calls of her own: hers, not those of her series.
my ($sora, @sky) = Acme::PrettyCure->girls('HirogaruSky');
is([ values $sora->transform_calls->%* ], ['ひろがるチェンジ・スカイ!'], 'CureSky has a call of her own');
like(
    dies { $sora->hirogaru_change_prism(@sky) },
    qr/\Aソラ・ハレワタール transforms with ひろがるチェンジ・スカイ!, not ひろがるチェンジ・プリズム!/,
    'not the call of CurePrism'
);
is(
    (transformed_by('ひろがるチェンジスカイ', 'HirogaruSky'))[1],
    transformed('HirogaruSky'),
    'her call transforms her team'
);
my ($hikari) = Acme::PrettyCure->_get('ShinyLuminous');
is_output sub { $hikari->luminous_shining_stream },
    join('', map { "$_\n" } $hikari->challenge), 'ShinyLuminous says what she says';
ok($hikari->is_precure, 'ShinyLuminous transforms alone by her call');
my ($bright) = Acme::PrettyCure->_get('CureBright');
is([ values $bright->transform_calls->%* ],
    ['デュアル・スピリチュアル・パワー!'], 'another form has the calls of her series');

# A girl who transforms on her own does not take the calls of her series: CureFlower has none.
my ($flower) = Acme::PrettyCure->_get('CureFlower');
is($flower->transform_calls, {}, 'CureFlower has no call');
like(
    dies { $flower->open_my_heart },
    qr/\A花咲薫子 has no call to transform with\n\z/,
    'not the call of HeartCatch'
);
ok(!$flower->is_precure, 'and is not transformed');

# Another series, or no call: she dies, and says the call she transforms with.
my ($nozomi) = Acme::PrettyCure->girls('Five');
like(
    dies { $nozomi->dual_aurora_wave },
    qr/\A夢原のぞみ transforms with .+, not デュアル・オーロラ・ウェイブ!\n\z/,
    'a girl of another series dies'
);
ok(!$nozomi->is_precure, 'and is not transformed');

class My::NoCall :isa(Acme::PrettyCure::Girl::CureBlack) {
    method transform_calls { {} }
}
like(
    dies { My::NoCall->new->dual_aurora_wave },
    qr/\A美墨なぎさ has no call to transform with\n\z/,
    'a girl with no call dies'
);

# Each name of the methods is a name of Perl, and a name in Japanese is of one call: two calls are
# not one method.
my %japanese;
for my ($name, $words) (%calls) {
    like($name, qr/\A[a-z][a-z0-9_]*\z/, "$name is a name in ASCII");
    my $japanese = Acme::PrettyCure::Girl::japanese_method_name($words);
    like($japanese, qr/\A(?!\d)\w+\z/, "$japanese is a name of Perl");
    push $japanese{$japanese}->@*, $words;
}
is([ grep { $japanese{$_}->@* > 1 } sort keys %japanese ],
    [], 'each name in Japanese is of one call');

# No method of a call is a method of a girl of her own (cure_up_rapapa of CureMiracle, say), which
# would hide it.
for my $girl (Acme::PrettyCure::Data->girl_names) {
    my $class = "Acme::PrettyCure::Girl::$girl";
    builtin::load_module($class);
    no strict 'refs';
    my @own = grep { defined &{"${class}::$_"} }
        map { ($_, Acme::PrettyCure::Girl::japanese_method_name($calls{$_})) } keys %calls;
    is(\@own, [], "$girl has no method of her own by the name of a call");
}

done_testing;
