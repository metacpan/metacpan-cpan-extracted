use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use experimental qw(class);

# The finishing moves (Acme::PrettyCure::SuperMove) (#52).

use Acme::PrettyCure;
use Acme::PrettyCure::SuperMove;
use Acme::PrettyCure::Girl::CureFlower;

my $move = Acme::PrettyCure::SuperMove->new(name => 'MarbleScrew');
isa_ok($move, ['Acme::PrettyCure::SuperMove'], 'new');
is($move->title,            'プリキュア・マーブル・スクリュー',        'title');
is($move->series_name,      'First',                   'series_name');
is($move->method_name,      'marble_screw',            'method_name');
is([ $move->member_names ], [qw(CureBlack CureWhite)], 'member_names');
ok($move->is_combined, 'a move of two');
is(
    [ $move->lines ],
    [
        { by => 'CureBlack', words => 'ブラックサンダー!' },
        { by => 'CureWhite', words => 'ホワイトサンダー!' },
        { by => 'CureWhite', words => 'プリキュアの美しき魂が!' },
        { by => 'CureBlack', words => '邪悪な心を打ち砕く!' },
    ],
    'lines: who says what'
);
is([ $move->words ], [qw(ブラックサンダー! ホワイトサンダー! プリキュアの美しき魂が! 邪悪な心を打ち砕く!)], 'words');
like(
    dies { Acme::PrettyCure::SuperMove->new(name => 'NoSuchMove') },
    qr/\Acan't find NoSuchMove at pretty cure/,
    'unknown move'
);
is(
    [ map { $_->name } Acme::PrettyCure::SuperMove->all ],
    [ Acme::PrettyCure::Data->super_move_names ],
    'all, in the order of the data'
);
is(
    [ map { $_->name } (Acme::PrettyCure::SuperMove->all)[ 0, 1 ] ],
    [qw(MarbleScrew RainbowStorm)],
    'from the first series'
);

my ($nagisa, $honoka) = Acme::PrettyCure->girls('First');
is([ map { $_->name } $nagisa->super_moves ], [qw(MarbleScrew RainbowStorm)], 'her moves');
is([ map { $_->name } $honoka->super_moves ], [qw(MarbleScrew RainbowStorm)], 'and her buddy\'s');
ok($move->is_member($nagisa), 'she does it');

like(dies { $nagisa->marble_screw($honoka) }, qr/\A美墨なぎさ is not transformed/, 'not transformed');
quietly { $nagisa->transform($honoka) };
like(dies { $nagisa->marble_screw }, qr/\Aプリキュア・マーブル・スクリュー needs CureWhite/, 'without her buddy');

my $words = "ブラックサンダー!\nホワイトサンダー!\nプリキュアの美しき魂が!\n邪悪な心を打ち砕く!\n";
is_output sub { $nagisa->marble_screw($honoka) }, $words, 'marble_screw';
is_output sub { $honoka->marble_screw($nagisa) }, $words, 'whoever leads, each says her lines';
is_output sub { $nagisa->super_move($honoka) },   $words, 'super_move: her first move';
is_output sub { $nagisa->rainbow_storm($honoka) },
    "希望の力よ! 光の意志よ!\n未来へ向かって、突き進め!\n", 'rainbow_storm';
is_output sub { $move->fire($nagisa, $honoka) }, $words, 'fire';
is(quietly { $nagisa->marble_screw($honoka) }, exact_ref($nagisa), 'returns the leader');

# Who says each line, by her color (is_output strips the colors): CureWhite in hers (255), CureBlack in
# none; a line said together, by the leader, whoever she is.
sub raw_output ($code) {
    open my $out, '>', \my $output or die $!;
    {
        local *STDOUT = $out;
        $code->();
    }
    close $out;
    utf8::decode($output);
    return $output;
}
my $white = sub ($words) { "\e[38;5;255m$words\n\e[0m" };
is(
    raw_output(sub { $nagisa->marble_screw($honoka) }),
    "ブラックサンダー!\n" . $white->('ホワイトサンダー!') . $white->('プリキュアの美しき魂が!') . "邪悪な心を打ち砕く!\n",
    'each says her lines, in her color'
);

class My::Together :isa(Acme::PrettyCure::SuperMove) {
    method lines { $self->SUPER::lines, { by => 'together', words => 'みんなで!' } }
}
my $together = My::Together->new(name => 'MarbleScrew');
like(
    raw_output(sub { $together->fire($honoka, $nagisa) }),
    qr/\Q${\ $white->('みんなで!')}\E\z/,
    'a line said together: by the leader (CureWhite)'
);
like(raw_output(sub { $together->fire($nagisa, $honoka) }),
    qr/\nみんなで!\n\z/, 'by the leader (CureBlack)');

# Another form of her, and a class of a user's own, do her moves.
my ($nagisa_mh, $honoka_mh) = Acme::PrettyCure->girls('MaxHeart');
ok($move->is_member($nagisa_mh), 'CureBlackMH is CureBlack');

class My::Nagisa :isa(Acme::PrettyCure::Girl::CureBlack) { }
ok($move->is_member(My::Nagisa->new), 'a class of a user\'s own is her');

# A girl who does not do it, or has no move.
my ($nozomi) = Acme::PrettyCure->girls('Five');
like(dies { $nozomi->marble_screw }, qr/\A夢原のぞみ does not do プリキュア・マーブル・スクリュー/, 'not her move');
like(
    dies { $move->fire($nozomi, $nagisa, $honoka) },
    qr/\A夢原のぞみ does not do プリキュア・マーブル・スクリュー/,
    'fire: the leader must be one of them, even with them as her buddies'
);
my $kaoruko = Acme::PrettyCure::Girl::CureFlower->new;
is([ $kaoruko->super_moves ], [], 'no moves in the data');
like(dies { $kaoruko->super_move }, qr/\A花咲薫子 has no finishing move/, 'no super_move');

# Her own moves, and the moves of her team, in the order of the data; her first move is her own.
is(
    [ map { $_->name } $nozomi->super_moves ],
    [qw(DreamAttack FiveExplosion ShootingStar RainbowRoseExplosion MilkyRoseFloralExplosion)],
    'the moves of Yes! 5 and of GoGo!'
);
my @five = Acme::PrettyCure->girls('Five');
quietly { $nozomi->transform(@five[ 1 .. 4 ]) };
is_output sub { $nozomi->super_move },    "夢見る乙女の底力、受けてみなさい!\n", 'super_move: alone';
is_output sub { $nozomi->shooting_star }, '', 'a move whose words are not known says nothing';
like(
    dies { $nozomi->five_explosion(@five[ 1 .. 3 ]) },
    qr/needs CureAqua/,
    'the move of five needs all five'
);

# A line some of them say at once: by the first of them, in her color.
my ($rin, $urara, $komachi, $karen) = @five[ 1 .. 4 ];
my $in = sub ($girl, $words) {
    my $color = $girl->color;
    return defined $color ? "\e[38;5;${color}m$words\n\e[0m" : "$words\n";
};
is(
    raw_output(sub { $nozomi->five_explosion($rin, $urara, $komachi, $karen) }),
    $in->($nozomi, '夢と希望の力とともに!') . $in->($karen, '5つの光よ!') . $in->($rin, '今ここに!'),
    'five_explosion: the lines of two, by the first of the two'
);
is(
    [
        map { ref $_->{by} ? [ $_->{by}->@* ] : $_->{by} }
            Acme::PrettyCure::SuperMove->new(name => 'FiveExplosion')->lines
    ],
    [ 'CureDream', [qw(CureAqua CureMint)], [qw(CureRouge CureLemonade)] ],
    'lines: who says each'
);
my $explosion = Acme::PrettyCure::SuperMove->new(name => 'FiveExplosion');
($explosion->lines)[1]{by}[0] = 'CureDream';
is((Acme::PrettyCure::SuperMove->new(name => 'FiveExplosion')->lines)[1]{by},
    [qw(CureAqua CureMint)], 'lines: a copy; changing it changes no other move');

# Two moves of the same name.
my ($hibiki, $kanade) = Acme::PrettyCure->girls('Suite');
my ($melody_rondo) = $hibiki->super_moves;
my ($rhythm_rondo) = $kanade->super_moves;
is([ map { $_->title } $melody_rondo, $rhythm_rondo ], [ ('プリキュア・ミュージックロンド') x 2 ],
    'the same name');
is(
    [ map { $_->method_name } $melody_rondo, $rhythm_rondo ],
    [qw(music_rondo_melody music_rondo_rhythm)],
    'a method each'
);

# A line four of them say at once.
is([ Acme::PrettyCure::SuperMove->new(name => 'RainbowBurst')->words ],
    [ '届け! 希望の光!', 'はばたけ! 未来へ!', '輝け! ハッピースマイル!' ], 'words');
my @smile = Acme::PrettyCure->girls('Smile');
quietly { $smile[0]->transform(@smile[ 1 .. 4 ]) };
like(
    raw_output(sub { $smile[0]->rainbow_burst(@smile[ 1 .. 4 ]) }),
    qr/\Q${\ $in->($smile[1], 'はばたけ! 未来へ!')}\E/,
    'rainbow_burst: the line of four, by the first of them'
);

# Every girl of the TV series has a move.
for my $series (Acme::PrettyCure::Data->series_names) {
    for my $girl (Acme::PrettyCure->girls($series)) {
        ok(scalar $girl->super_moves, $girl->precure_name . ' has a move');
    }
}

done_testing;
