package Test::PrettyCure::Golden;
use strict;
use warnings;
use utf8;

# What Acme::PrettyCure prints and returns: recorded in t/data/golden.json from 1.0.0
# (author/record-golden.pl), and checked against the code of now (t/40_golden.t). It runs on both: the
# booleans are 0 and 1, and the values a girl does not have are left out.
use Encode qw(decode_utf8);
use Exporter 'import';
use Acme::PrettyCure;

our @EXPORT_OK = qw(collect);

# The record is of the default, Japanese: not the language of the environment of the user (#53).
delete $ENV{ACME_PRETTYCURE_LANG};

sub bool { $_[0] ? 1 : 0 }

sub collect {
    my @girls = qw(
        CureBlack CureWhite CureBlackMH CureWhiteMH ShinyLuminous
        CureBloom CureEgret CureBright CureWindy
        CureDream CureRouge CureLemonade CureMint CureAqua MilkyRose
        CurePeach CureBerry CurePine CurePassion
        CureBlossom CureMarine CureSunshine CureMoonlight CureFlower
        CureMelody CureRhythm CureBeat CureMuse
        CureHappy CureSunny CurePeace CureMarch CureBeauty CureEcho
        CureHeart CureDiamond CureRosetta CureSword CureAce
    );

    sub girl { my ($name) = @_; my ($g) = Acme::PrettyCure->_get($name); $g }

    # What a piece of code prints, as characters, and how it ends (the message if it died).
    sub run {
        my ($code) = @_;
        my $output = '';
        open my $out, '>', \$output or die $!;
        my $error;
        {
            local *STDOUT = $out;
            local $SIG{__WARN__} = sub { $error .= "warn: $_[0]" };
            eval { $code->(); 1 }
                or $error .= 'die: ' . ($@ =~ s/ at \S+ line \d+\.?\n\z//r =~ s/\n\z//r);
        }
        close $out;

        # CureHeart calls out to the user by name: the name is the user's, not a part of the record.
        my $user = eval { scalar getpwuid $> } // $ENV{USER} // $ENV{LOGNAME} // $ENV{USERNAME}
            // 'だれか';
        my %r = (output => decode_utf8($output) =~ s/悲しい\Q$user\Eさん/悲しい{user}さん/gr);
        $r{error} = $error if defined $error;
        return \%r;
    }

    my %golden;

    for my $name (@girls) {
        my $g = girl($name);
        my %d = (class => ref $g);
        for my $m (
            qw(human_name precure_name name age blood_type color image_url fairy_name message))
        {
            next unless $g->can($m);
            my $v = $g->$m;
            $d{$m} = $v if defined $v;
        }
        $d{challenge} = [ $g->challenge ];
        if ($g->can('birthday') and my $day = $g->birthday) { $d{birthday} = $day->ymd }
        $d{is_precure} = bool($g->is_precure);
        $golden{girl}{$name} = \%d;

        # Alone. CureFlower depends on the day, so she is left out here.
        next if $name eq 'CureFlower';
        my $alone = girl($name);
        $golden{alone}{$name} = run(sub { $alone->transform });
        $golden{alone}{$name}{name} = $alone->name;
    }

# The teams, transformed by their first member with the others as buddies, and also by the first member
# with only the second one, and by the second member leading the first one.
    for my $team (sort Acme::PrettyCure->all_series) {
        $golden{team}{$team} = [ map { ref } Acme::PrettyCure->girls($team) ];
    }
    for my $team (sort Acme::PrettyCure->tv_series) {
        my ($leader, @buddies) = Acme::PrettyCure->girls($team);
        $golden{transform}{$team}{all} = run(sub { $leader->transform(@buddies) });
        $golden{transform}{$team}{all}{names} = [ map { $_->name } $leader, @buddies ];

        my ($first, $second) = Acme::PrettyCure->girls($team);
        $golden{transform}{$team}{pair} = run(sub { $first->transform($second) });
        $golden{transform}{$team}{pair}{names} = [ map { $_->name } $first, $second ];

        ($first, $second) = Acme::PrettyCure->girls($team);
        $golden{transform}{$team}{reversed} = run(sub { $second->transform($first) });
        $golden{transform}{$team}{reversed}{names} = [ map { $_->name } $first, $second ];
    }

    # The pairs of Splash Star in their other forms, and the MaxHeart pair.
    for my $pair (
        [qw(CureBright CureWindy)], [qw(CureWindy CureBright)],
        [qw(CureBloom CureWindy)],  [qw(CureBlackMH CureWhiteMH)]
        )
    {
        my ($a, $b) = map { girl($_) } @$pair;
        $golden{pair}{"@$pair"} = run(sub { $a->transform($b) });
        $golden{pair}{"@$pair"}{names} = [ $a->name, $b->name ];
    }

    # Transforming twice.
    {
        my $g = girl('CureHappy');
        run(sub { $g->transform });
        $golden{twice} = run(sub { $g->transform });
    }

    $golden{allstar} = run(sub { Acme::PrettyCure->allstar });

    # On the last day of DokiDoki, the latest series of 1.0.0, which takes no day and ignores it.
    $golden{now}           = [ map { ref } Acme::PrettyCure->now(on => '2014-01-26') ];
    $golden{tv_series}     = [ sort Acme::PrettyCure->tv_series ];
    $golden{all_series}    = [ sort Acme::PrettyCure->all_series ];
    $golden{members}       = [ map { ref } Acme::PrettyCure->members('Five') ];
    $golden{girls_default} = [ map { ref } Acme::PrettyCure->girls ];
    $golden{unknown_team}  = run(sub { Acme::PrettyCure->girls('NoSuchTeam') });

    # powerup of Splash Star keeps whether she is transformed.
    for my $name (qw(CureBloom CureEgret)) {
        for my $transformed (0, 1) {
            my $g = girl($name);
            $g->is_precure($transformed);
            my $p = $g->powerup;
            $golden{powerup}{$name}[$transformed] =
                { class => ref $p, is_precure => bool($p->is_precure), name => $p->name };
        }
    }

    # The janken of CurePeace for each episode.
    {
        my $g = girl('CurePeace');
        $golden{janken}{$_} = $g->challenge_with_jankenpon($_) for 1 .. 49;
    }

    # MilkyRose turns back into a fairy.
    {
        my $g     = girl('MilkyRose');
        my @names = ($g->name);
        run(sub { $g->transform });
        push @names, $g->name;
        $g->powerdown;
        push @names, $g->name, bool($g->is_fairy), bool($g->is_precure);
        run(sub { $g->transform });
        push @names, $g->name, bool($g->is_fairy);
        $golden{milkyrose} = \@names;
    }

    # is_precure only takes 0 and 1.
    $golden{is_precure_invalid} = run(sub { girl('CureHappy')->is_precure(2) });

    return \%golden;
}

1;
