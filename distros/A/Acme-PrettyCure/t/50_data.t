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

subtest 'girls' => sub {
    for my $name (sort keys %girl) {
        my $g = $data->girl($name);
        ok(length $g->{$_}, "$name has $_") for qw(human_name precure_name);
        ok(ref $g->{challenge} eq 'ARRAY' && $g->{challenge}->@*, "$name has a challenge");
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
        ok(length $s->{title},         "$name has a title");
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

subtest 'teams of the movies' => sub {
    for my $name ($data->team_names) {
        ok(!$data->series($name), "$name is not also a series");
        for my $member ($data->team($name)->{members}->@*) {
            ok($girl{$member} || $data->series($member), "$name: $member is a girl or a series");
        }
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
    open my $fh, '<:encoding(UTF-8)', 'lib/Acme/PrettyCure/Data.pm' or die $!;
    my ($hash, %count);
    while (<$fh>) {
        $hash = $1    if /^my %(SERIES|TEAMS|GIRLS) = \(/;
        $hash = undef if /^\);/;
        $count{"$hash $1"}++ if $hash && /^    (\w+) => \{/;
    }
    ok(scalar(keys %count) > 50, 'the names are read');
    my @twice = grep { $count{$_} > 1 } sort keys %count;
    is(\@twice, [], 'each series, team and girl once');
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
