use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

# The data of Acme::PrettyCure::Data holds together, and each girl has her class file
# (author/generate-girls.pl makes the missing ones). A pull request that adds a series is checked here.

use Acme::PrettyCure::Data;

my $data = 'Acme::PrettyCure::Data';

# The images are on an official site, over HTTPS: of Toei Animation, or of ABC TV, which has the
# characters of the series too (#30).
my $official_image = qr{\Ahttps://www\.(?:toei-anim|asahi)\.co\.jp/\S+\.(?:jpe?g|gif|png)\z};
my %girl           = map { $_ => 1 } $data->girl_names;

# The girl at the root of `isa`: the one a form is of.
sub root ($name) {
    while (my $isa = $data->girl($name)->{isa}) { $name = $isa }
    return $name;
}

# The names of each hash of Data.pm (SERIES, TEAMS, MOVIES, GIRLS), in the order they are written,
# read from the source: as written, with a name written twice twice.
sub names_in_source () {
    open my $fh, '<:encoding(UTF-8)', 'lib/Acme/PrettyCure/Data.pm' or die $!;
    my ($hash, %names);
    while (<$fh>) {
        $hash = $1    if /^my %(SERIES|TEAMS|MOVIES|GIRLS) = \(/;
        $hash = undef if /^\);/;

        # `Name => {`, or `Name =>` with the `{` on the next line, as perltidy wraps a long one.
        push $names{$hash}->@*, $1 if $hash && /^    (\w+) =>(?: \{|\s*$)/;
    }
    return \%names;
}

subtest 'girls' => sub {
    for my $name (sort keys %girl) {
        my $g = $data->girl($name);
        ok(length $g->{$_}, "$name has $_") for qw(human_name precure_name);

        ok(ref $g->{challenge} eq 'ARRAY', "$name has a challenge");

        # A line is hers (a string), her fairy's (`fairy`) or of both (`together`): a girl with a
        # line of her fairy has a fairy.
        for my $key (qw(challenge powerup)) {
            for my $line (($g->{$key} // [])->@*) {
                my ($by) = ref $line eq 'HASH' ? keys %$line : ();
                ok(
                    !ref $line || (ref $line eq 'HASH'
                        && keys %$line == 1
                        && $by =~ /\A(?:fairy|together)\z/
                        && length $line->{$by}),
                    "$name: a line of $key is a string, or fairy or together"
                );
                ok(length $g->{fairy}, "$name: she has a fairy to say a line of $key with")
                    if defined $by;
            }
        }
        ok(ref $g->{powerup} eq 'ARRAY' && $g->{isa}, "$name: powerup is of another form")
            if exists $g->{powerup};

        # Empty only for a girl whose words are not known, written so in the data.
        ok(
            (grep { !ref || !exists $_->{fairy} } $g->{challenge}->@*),
            "$name says something when she transforms, not only her fairy"
        ) unless $name =~ /\ACure(?:Supreme|Puka|Tender|Mirage|Tomorrow|Infini)\z/;
        if (my $isa = $g->{isa}) {
            ok($girl{$isa}, "$name is another form of $isa, who is a girl");
        }
        if (defined $g->{series}) {
            ok($data->series($g->{series}), "$name: her series $g->{series} is a series");
        }
        if (my $needs = $g->{needs}) {
            ok($girl{ $needs->{buddy} }, "$name needs $needs->{buddy}, who is a girl");
            ok(length $needs->{message}, "$name says something without her buddy");
        }
        like($g->{birthday}, qr/\A\d{4}-\d\d-\d\d\z/, "$name: birthday is YYYY-MM-DD")
            if defined $g->{birthday};
        like($g->{color}, qr/\A\d+\z/, "$name: color is one of the 256 colors")
            if defined $g->{color};
        ok(!defined $g->{transform} || $g->{transform} eq 'alone',
            "$name: transform is 'alone' or none");

        # Her forms are girls who are other forms of the girl she is from (`isa`, to its root).
        for my $form (($g->{forms} // [])->@*) {
            ok(
                $girl{$form} && root($form) eq root($name) && $form ne root($name),
                "$name: her form $form is another form of " . root($name)
            );
        }
        ok(length $g->{fairy}, "$name: her fairy has a name") if exists $g->{fairy};

        # Whether the images are still there is checked by hand in the pull requests that update
        # the data (AGENTS.md).
        like($g->{image_url}, $official_image, "$name: image_url is an image of the official site")
            if length $g->{image_url};
        if (my $crop = $g->{image_crop}) {
            ok(length $g->{image_url}, "$name: image_crop is of her image_url");
            my %pattern = (left => qr/\A\d+\z/, top => qr/\A\d+\z/);
            $pattern{$_} = qr/\A[1-9]\d*\z/ for qw(width height);    # never empty
            ok(
                ref $crop eq 'HASH'
                    && %$crop
                    && !(grep { !$pattern{$_} || $crop->{$_} !~ $pattern{$_} } keys %$crop),
                "$name: image_crop is left, top, width and height, in pixels"
            );
        }
    }
};

subtest 'the official sites of the images' => sub {
    like($_, $official_image, "$_ is of an official site") for qw(
        https://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara01.jpg
        https://www.asahi.co.jp/precure/happiness/img/character/img_lovely.png
    );
    unlike($_, $official_image, "$_ is not") for qw(
        http://www.toei-anim.co.jp/tv/hc_precure/images/chara/chara01.jpg
        https://upload.wikimedia.org/wikipedia/ja/a/ab/precure.png
        https://www.asahi.co.jp.example.com/precure/a.png
        https://www.asahi.co.jp/precure/happiness/
    );
};

subtest 'series' => sub {
    my %number;
    my ($last) = reverse $data->series_names;
    for my $name ($data->series_names) {
        my $s = $data->series($name);
        ok(length $s->{title}, "$name has a title");

        # The title of an article, not a URL: Work->wikipedia_url makes the URL. Checked by hand
        # in ja.wikipedia.org, as the images are (AGENTS.md).
        ok(length $s->{wikipedia} && $s->{wikipedia} !~ m{\A\w+://|[_#%\[\]{}|<>]},
            "$name: wikipedia is the title of an article");
        ok(!$number{ $s->{number} }++, "$name: number $s->{number} is its own");
        ok($girl{$_},                  "$name: $_ is a girl") for $s->{members}->@*;
        like($s->{transform}{style}, qr/\A(?:futari|each|chain)\z/, "$name: transform style");
        like($s->{on_air}[0],        qr/\A\d{4}-\d\d-\d\d\z/,       "$name: on_air is YYYY-MM-DD");

        # The last series may be on air still, with neither the last day nor the episodes yet.
        if ($name eq $last && $s->{on_air}->@* == 1) {
            ok(!defined $s->{episodes}, "$name is on air: no episodes yet");
            next;
        }
        like($s->{on_air}[1], qr/\A\d{4}-\d\d-\d\d\z/, "$name: the last day is YYYY-MM-DD");
        ok($s->{on_air}[0] lt $s->{on_air}[1], "$name: on air from the first day to the last");
        ok($s->{episodes} > 0,                 "$name has episodes");
    }
    my @on_air = map { $data->series($_)->{on_air} } $data->series_names;
    for my $i (1 .. $#on_air) {
        ok($on_air[ $i - 1 ][1] lt $on_air[$i][0],
            "the series $i starts after the series before it ended");
    }
    my @names = $data->series_names;
    is(
        [ map { $data->series($_)->{number} } @names ],
        [ 1 .. @names ],
        'the series are numbered from 1, in order'
    );
};

subtest 'teams' => sub {
    for my $name ($data->team_names) {
        ok(!$data->series($name), "$name is not also a series");
        for my $member ($data->team($name)->{members}->@*) {
            ok($girl{$member} || $data->series($member), "$name: $member is a girl or a series");
        }
    }
};

subtest 'movies' => sub {
    my @names = $data->movie_names;
    ok(scalar @names > 30, 'the movies are there');
    my %day;
    for my $name (@names) {
        my $m = $data->movie($name);
        ok(!$data->series($name) && !$girl{$name}, "$name is not also a series or a girl");
        ok(length $m->{title},                     "$name has a title");
        like($m->{released}, qr/\A\d{4}-\d\d-\d\d\z/, "$name: released is YYYY-MM-DD");
        ok(!$day{ $m->{released} }++,     "$name: no other movie was released on the day");
        ok($m->{series} || $m->{members}, "$name is a movie of a series, or has members");
        ok($data->series($m->{series}),   "$name: its series $m->{series} is a series")
            if defined $m->{series};
        ok(!($m->{guests} && $m->{members}), "$name: either guests or members");

        # The members of a movie across the series are checked as a team, above.
        for my $guest (($m->{guests} // [])->@*) {
            ok($girl{$guest} || $data->series($guest), "$name: $guest is a girl or a series");
        }
        ok(scalar(my @m = $data->members($name)), "$name has girls");
    }

    # The movies are in the data in the order they were released, as in the table of the movies.
    is(names_in_source()->{MOVIES},
        \@names, 'the movies are written in the order they were released');
};

# AllStar has the girls of every series, and `allstar` transforms them: each girl, or another form
# of her (CureBlackMH of MaxHeart for CureBlack of First), so that a new series is not forgotten.
subtest 'AllStar has every series' => sub {
    my %in_team = map { root($_) => 1 } $data->members('AllStar');
    my %transformed =
        map { root($_) => 1 }
        map { ref $_ ? @$_ : $data->members($_) } $data->team('AllStar')->{allstar}->@*;
    for my $series ($data->series_names) {
        my @roots = map { root($_) } $data->members($series);
        is([ grep { !$in_team{$_} } @roots ],     [], "AllStar has the girls of $series");
        is([ grep { !$transformed{$_} } @roots ], [], "allstar transforms the girls of $series");
    }
};

subtest 'more about the girls' => sub {
    for my $name (sort keys %girl) {
        my $g = $data->girl($name);
        ok($g->{color} >= 0 && $g->{color} <= 255, "$name: color is 0 to 255")
            if defined $g->{color};

        # Her buddy is a girl of the same series (or another form of one).
        if (my $needs = $g->{needs}) {
            is(
                $data->girl(root($needs->{buddy}))->{series} // '',
                $data->girl(root($name))->{series} // '',
                "$name: her buddy $needs->{buddy} is of her series"
            );
        }

        # A girl who transforms with her series is one of its members (another form of a girl and
        # a girl who transforms alone, as CureFlower, need not be).
        next if $g->{isa} || ($g->{transform} // '') eq 'alone' || !defined $g->{series};
        ok(
            (grep { $_ eq $name } $data->members($g->{series})),
            "$name is a member of her series $g->{series}"
        );
    }

    my $allstar = $data->team('AllStar')->{allstar};
    for my $group (@$allstar) {
        my @names = ref $group ? @$group : $data->members($group);
        ok(@names && !(grep { !$girl{$_} } @names),
            'AllStar transforms ' . (ref $group ? "@$group" : $group));
    }
};

# Perl keeps the last of two pairs with the same key, without a word: a girl or a series written twice
# in Data.pm (by a copy and paste in a pull request) would be lost. The names are read from the source.
subtest 'no name twice in Data.pm' => sub {
    my $names = names_in_source();
    my %count;
    for my $hash (keys %$names) {
        $count{"$hash $_"}++ for $names->{$hash}->@*;
    }
    ok(scalar(keys %count) > 50, 'the names are read');
    my @twice = grep { $count{$_} > 1 } sort keys %count;
    is(\@twice, [], 'each series, team and girl once');
};

# Whether a line of a finishing move or a style (Acme::PrettyCure::Ensemble) is [ who, words ], who
# being one of the members, an array ref of some of them, `together`, or `{ fairy => name }`.
sub is_line ($line, $member) {
    my $by = ref $line eq 'ARRAY' && @$line == 2 ? $line->[0] : return false;
    my $who_is_known =
          ref $by eq 'ARRAY' ? ($by->@* > 1 && !grep { !$member->{$_} } $by->@*)
        : ref $by eq 'HASH'  ? (keys %$by == 1 && length $by->{fairy})
        :                      ($member->{$by} || $by eq 'together');
    return $who_is_known && length $line->[1] ? true : false;
}

# The finishing moves (#52): of a series, by girls of it, each line said by one of them or all, and a
# method of their own.
subtest 'super moves' => sub {
    my %method;
    for my $name ($data->super_move_names) {
        my $m = $data->super_move($name);
        ok(!$data->series($name) && !$girl{$name}, "$name is not also a series or a girl");
        ok(length $m->{title},                     "$name has a title");
        ok($data->series($m->{series}),            "$name: its series is a series");
        like($m->{method}, qr/\A[a-z][a-z0-9_]*\z/, "$name: method is a name in ASCII");
        ok(!$method{ $m->{method} }++, "$name: method $m->{method} is its own");
        ok(scalar $m->{members}->@*,   "$name has members");
        my %member = map { $_ => 1 } $m->{members}->@*;

        for my $member ($m->{members}->@*) {
            ok($girl{$member}, "$name: $member is a girl");
            ok((grep { root($_) eq root($member) } $data->members($m->{series})),
                "$name: $member is of $m->{series}");
        }
        ok(is_line($_, \%member),
            "$name: a line is said by a member, by some of them, together, or by a fairy")
            for ($m->{lines} // [])->@*;
    }
};

# The styles without a name of their own (#85): of a series, by girls of it (but not of another form
# with a name of her own), each line said by one of them, some or all of them, or a fairy.
subtest 'styles' => sub {
    my @names = $data->style_names;
    ok(scalar @names, 'the styles are read');
    my %seen;
    is([ grep { $seen{$_}++ } @names ], [], 'each style once');

    for my $name (@names) {
        my $s = $data->style($name);
        ok(
            !$data->series($name) && !$girl{$name} && !$data->super_move($name),
            "$name is not also a series, a girl or a finishing move"
        );
        ok(length $s->{title},          "$name has a title");
        ok($data->series($s->{series}), "$name: its series is a series");
        ok(scalar $s->{members}->@*,    "$name has members");
        my %member = map { $_ => 1 } $s->{members}->@*;

        for my $member ($s->{members}->@*) {
            ok(
                $girl{$member} && !$data->girl($member)->{isa},
                "$name: $member is a girl as first made"
            );
            ok((grep { root($_) eq $member } $data->members($s->{series})),
                "$name: $member is of $s->{series}");
        }
        ok(is_line($_, \%member),
            "$name: a line is said by a member, by some of them, together, or by a fairy")
            for ($s->{lines} // [])->@*;
    }
};

# A name of a call is of one call: the same words in each series and girl that has it (#51).
subtest 'calls' => sub {
    my %words;
    for my $name ($data->series_names) {
        my $calls = $data->series($name)->{transform}{calls} // next;
        push $words{$_}->@*, $calls->{$_} for keys %$calls;
    }
    for my $name (keys %girl) {
        my $calls = $data->girl($name)->{calls} // next;
        push $words{$_}->@*, $calls->{$_} for keys %$calls;
    }
    ok(scalar(keys %words) > 20, 'the calls are read');
    for my $call (sort keys %words) {
        my %same = map { $_ => 1 } $words{$call}->@*;
        is(scalar(keys %same), 1, "$call is of one call");
    }
};

subtest 'class files' => sub {
    my @files =
        map { s{\Alib/Acme/PrettyCure/Girl/(\w+)\.pm\z}{$1}r } glob 'lib/Acme/PrettyCure/Girl/*.pm';
    is(
        [ sort @files ],
        [ sort keys %girl ],
        'a file for each girl, and a girl for each file (perl -Ilib author/generate-girls.pl)'
    );
    for my $name (sort keys %girl) {
        my $file = "lib/Acme/PrettyCure/Girl/$name.pm";
        next unless -e $file;
        open my $fh, '<:encoding(UTF-8)', $file or die "$file: $!";
        my ($class) = grep { /^class / } <$fh>;
        my $isa     = $data->girl($name)->{isa};
        my $parent  = $isa ? "Acme::PrettyCure::Girl::$isa" : 'Acme::PrettyCure::Girl';
        like(
            $class,
            qr/\Aclass Acme::PrettyCure::Girl::$name :isa\(\Q$parent\E\)/,
            "$file is her class"
        );
    }
};

done_testing;
