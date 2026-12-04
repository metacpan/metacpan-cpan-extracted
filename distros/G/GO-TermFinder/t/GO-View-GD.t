use strict;
use warnings;
use Test::More;
use GO::View::GD;

subtest 'Canvas and frame' => sub {
    for my $args ({ height => 60 }, { width => 160 }) {
        eval { GO::View::GD->new(%{$args}) };
        like($@, qr/image width and height must be passed/, 'Both dimensions are required');
    }

    for my $args ({}, { text => 'Example', date => 'Dec 2, 2026' }) {
        my $gd = GO::View::GD->new(width => 160, height => 60);
        is_deeply([$gd->im->getBounds], [160, 60], 'Canvas has the requested dimensions');
        $gd->drawFrameWithLabelAndDate(%{$args});
        is($gd->im->getPixel(159, 59), $gd->blue, 'Frame reaches the lower-right corner');
        my @date_pixels = map {
            my $y = $_;
            map { $gd->im->getPixel($_, $y) } 65 .. 150;
        } 45 .. 55;
        ok(grep($_ == $gd->red, @date_pixels), 'The date appears in red');
        my @label_pixels = map {
            my $y = $_;
            map { $gd->im->getPixel($_, $y) } 5 .. 45;
        } 45 .. 55;
        is(!!grep($_ == $gd->red, @label_pixels), !!$args->{text}, 'Label appears only when supplied');
    }
};

subtest 'Bars, labels, and image map areas' => sub {
    my $gd = GO::View::GD->new(width => 100, height => 80);
    my %bar = (barColor => $gd->blue, numX1 => 10, numX2 => 30, numY => 10);
    my %name = (name => 'Term', nameColor => $gd->black, numX1 => 10, numY => 35);
    for my $drawing (['drawBar', \%bar], ['drawName', \%name]) {
        my ($method, $args) = @{$drawing};
        for my $missing (sort keys %{$args}) {
            my %incomplete = %{$args};
            delete $incomplete{$missing};
            eval { $gd->$method(%incomplete) };
            like($@, qr/argument '\Q$missing\E' must be passed/, "$method diagnoses missing $missing");
        }
    }

    is($gd->drawBar(%bar), 35, 'Bar returns the position for the next glyph');
    is($gd->im->getPixel(20, 14), $gd->blue, 'Default bar height is four pixels');
    ok(!defined $gd->imageMap, 'The unlinked bar creates no map entry');

    $gd->drawBar(%bar, numY => 20, barHeight => 8, outlineColor => $gd->black,
        linkUrl => '/bar', onInfoText => 'Annotation');
    is($gd->im->getPixel(10, 20), $gd->black, 'Outlined bar has a black border');
    is($gd->im->getPixel(20, 24), $gd->blue, 'Outlined bar retains its blue fill');
    is($gd->drawName(%name, linkUrl => '/term'), 34, 'Label returns its right edge');
    is($gd->imageMap, <<'MAP', 'Map areas include bounds, links, and the bar tooltip');
<AREA SHAPE='RECT' COORDS='10,20,30,28' HREF='/bar' title="Annotation">
<AREA SHAPE="RECT" COORDS="10,35,34,43" HREF="/term">
MAP
};

subtest 'Arrowheads point and fill in all directions' => sub {
    for my $example (
        ['up',    undef, [36, 18], [36, 24]],
        ['down',  8,     [36, 46], [36, 42]],
        ['left',  undef, [22, 34], [26, 34]],
        ['right', 10,    [52, 34], [47, 34]],
    ) {
        my ($direction, $height, $tip, $inside) = @{$example};
        my $gd = GO::View::GD->new(width => 80, height => 70);
        $gd->drawBar(barColor => $gd->blue, numX1 => 30, numX2 => 42,
            numY => 30, barHeight => 8, arrow => $direction, arrowHeight => $height);
        is($gd->im->getPixel(@{$tip}), $gd->blue, "$direction tip reaches the expected pixel");
        is($gd->im->getPixel(@{$inside}), $gd->blue, "$direction arrowhead is filled");
        is($gd->im->getPixel(0, 0), $gd->white, "$direction leaves the background clear");
    }
};

subtest 'Strand bars orient their tips and enforce minimum width' => sub {
    for my $example (
        ['W',  22, 0, [26, 24], [26, 20]],
        [1,    40, 1, [40, 24], [40, 20]],
        [-1,   40, 1, [20, 24], [20, 20]],
    ) {
        my ($strand, $end, $outlined, $tip, $outside) = @{$example};
        my $gd = GO::View::GD->new(width => 60, height => 50);
        $gd->drawBar(barColor => $gd->blue, numX1 => 20, numX2 => $end,
            numY => 20, barHeight => 8, strand => $strand,
            outlineColor => $outlined ? $gd->black : undef);
        is($gd->im->getPixel(@{$tip}), $outlined ? $gd->black : $gd->blue,
            "Strand $strand draws its tip at the expected edge");
        is($gd->im->getPixel(@{$outside}), $gd->white,
            "Strand $strand leaves space above the tip");
    }
};

subtest 'Public color palette' => sub {
    my $gd = GO::View::GD->new(width => 20, height => 20);
    my %palette = (
        white        => [255, 255, 255],
        white1       => [254, 254, 254],
        black        => [0, 0, 0],
        blue         => [0, 0, 255],
        blue1        => [0, 0, 125],
        blue2        => [0, 255, 255],
        blue3        => [0, 204, 204],
        blue4        => [80, 153, 255],
        blue5        => [128, 156, 201],
        lightBlue    => [127, 255, 255],
        darkBlue     => [10, 80, 161],
        darkGreen    => [47, 79, 47],
        green        => [0, 255, 0],
        green1       => [51, 160, 44],
        green2       => [102, 255, 102],
        green3       => [153, 212, 127],
        green4       => [0, 255, 51],
        green5       => [102, 153, 102],
        grey         => [180, 180, 180],
        darkGrey     => [102, 102, 102],
        lightGrey    => [215, 215, 215],
        magenta      => [255, 0, 255],
        magenta1     => [255, 153, 255],
        magenta2     => [127, 0, 255],
        magenta3     => [204, 50, 153],
        magenta4     => [188, 128, 189],
        magenta5     => [129, 23, 136],
        maroon       => [142, 35, 107],
        orange       => [255, 175, 0],
        orange1      => [255, 125, 0],
        red          => [255, 0, 0],
        red1         => [255, 152, 153],
        red2         => [204, 0, 102],
        red3         => [153, 0, 0],
        red4         => [251, 128, 95],
        tan1         => [252, 192, 167],
        tan          => [235, 199, 158],
        yellow       => [255, 255, 0],
        yellow1      => [255, 204, 51],
        yellow2      => [255, 204, 102],
        yellow3      => [255, 204, 153],
        chartreuse   => [204, 236, 244],
        cenColor     => [0, 10, 10],
        sagecolor1   => [255, 127, 0],
        sagecolor2   => [127, 0, 255],
        sagecolor3   => [207, 181, 59],
        sagecolor4   => [204, 50, 153],
    );
    for my $color (sort keys %palette) {
        is_deeply([$gd->im->rgb($gd->$color)], $palette{$color}, "$color has the expected RGB value");
    }
};

subtest 'An undefined optional map fragment is ignored' => sub {
    my $gd = GO::View::GD->new(width => 60, height => 40);
    $gd->drawName(name => 'Term', nameColor => $gd->black, numX1 => 5, numY => 5, linkUrl => '/term');
    my $map = $gd->imageMap;
    $gd->_appendToMap(undef);
    is($gd->imageMap, $map, 'An absent fragment preserves the existing map');
};

done_testing();
