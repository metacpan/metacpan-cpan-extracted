use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use File::Temp   qw(tempdir);
use MIME::Base64 qw(decode_base64);

# Imager is not loaded where it can't be: on the Windows runners of CI, it is built by a gcc with another
# C runtime (UCRT) than the one of the perl (msvcrt), and dies when it is loaded (#21).
BEGIN {
    skip_all 'Imager is not loaded here (ACME_PRETTYCURE_SKIP_IMAGER)' if $ENV{ACME_PRETTYCURE_SKIP_IMAGER};
}
use Imager;
use Encode ();

# How an image is drawn in the terminal, by each protocol (Acme::PrettyCure::Image::Terminal) (#8). The
# expected output is worked out by hand for a picture of 2×3 pixels:
#
#   red    green
#   blue   white
#   black  red

use Acme::PrettyCure;
use Acme::PrettyCure::Image::Terminal;
use Acme::PrettyCure::Image::PNG;

my %rgb = (
    R => [ 255, 0,   0 ],
    G => [ 0,   255, 0 ],
    B => [ 0,   0,   255 ],
    W => [ 255, 255, 255 ],
    K => [ 0,   0,   0 ]
);
my @picture = ([qw(R G)], [qw(B W)], [qw(K R)]);

my $img = Imager->new(xsize => 2, ysize => 3, channels => 3);
for my ($y, $row) (builtin::indexed @picture) {
    for my ($x, $c) (builtin::indexed @$row) {
        $img->setpixel(x => $x, y => $y, color => Imager::Color->new($rgb{$c}->@*));
    }
}
my $bytes = join '', map {
    pack 'C*', map { $rgb{$_}->@* } @$_
} @picture;

sub draw ($protocol, $width = 2) {
    Acme::PrettyCure::Image::Terminal->render($img, protocol => $protocol, width => $width);
}

subtest pixels => sub {
    my ($w, $h, $rows) = Acme::PrettyCure::Image::Terminal::pixels($img, 10);
    is([ $w, $h ],       [ 2, 3 ], 'never wider than the image');
    is(join('', @$rows), $bytes,   'the RGB bytes, row by row');
    my ($w2, $h2) =
        Acme::PrettyCure::Image::Terminal::pixels(Imager->new(xsize => 40, ysize => 20), 10);
    is([ $w2, $h2 ], [ 10, 5 ], 'scaled down, keeping the shape');
};

is(
    draw('halfblock'),
    join('',
        "\e[38;2;255;0;0m\e[48;2;0;0;255m▀", "\e[38;2;0;255;0m\e[48;2;255;255;255m▀",
        "\e[0m\n",                           "\e[38;2;0;0;0m\e[49m▀",
        "\e[38;2;255;0;0m\e[49m▀",           "\e[0m\n",
    ),
    'halfblock: upper pixel as the text, lower as the background; the last odd row on no background'
);

is(
    draw('kitty'),
    "\e_Ga=T,f=24,s=2,v=3,c=2,m=0;" . MIME::Base64::encode_base64($bytes, '') . "\e\\\n",
    'kitty: the RGB pixels in one chunk, 2 cells wide'
);

subtest 'kitty: chunks of 4096' => sub {
    my $big    = Imager->new(xsize => 100, ysize => 100, channels => 3);
    my $out    = Acme::PrettyCure::Image::Terminal->render($big, protocol => 'kitty', width => 10);
    my @chunks = $out =~ /\e_G([^;]*);([^\e]*)\e\\/g;
    my %chunk  = @chunks;
    is(scalar(@chunks) / 2, 10, '100×100×3 bytes in base64 is 10 chunks');
    like($chunks[0], qr/\Aa=T,f=24,s=100,v=100,c=10,m=1\z/, 'the first has the keys');
    is($chunks[-2], 'm=0', 'the last ends it');
    is(
        decode_base64(join '', @chunks[ map { $_ * 2 + 1 } 0 .. 9 ]),
        "\0" x 30000,
        'and they join into the pixels'
    );
};

subtest iterm2 => sub {
    my ($size, $data) =
        draw('iterm2') =~
        /\A\e\]1337;File=inline=1;size=(\d+);width=2;preserveAspectRatio=1:(.*)\a\n\z/
        or return fail('iterm2: the OSC 1337 inline image');
    my $png = decode_base64($data);
    is(length $png,                          $size,               'size is the length of the PNG');
    is(substr($png, 0, 8),                   "\x89PNG\r\n\x1a\n", 'a PNG');
    is([ unpack 'NN', substr($png, 16, 8) ], [ 2, 3 ],            'of 2×3 pixels');
    skip_all 'Imager reads no PNG here' unless grep { $_ eq 'png' } Imager->read_types;
    my $read = Imager->new;
    $read->read(data => $png, type => 'png') or die $read->errstr;
    my (undef, undef, $rows) = Acme::PrettyCure::Image::Terminal::pixels($read, 2);
    is(join('', @$rows), $bytes, 'whose pixels are the picture');
};

is(
    draw('sixel'),
    join('',
        "\eP0;1;0q\"1;1;2;3",
        '#0;2;0;0;0#5;2;0;0;100#30;2;0;100;0#180;2;100;0;0#215;2;100;100;100',
        '#0C?$#5A?$#30?@$#180@C$#215?A-', "\e\\\n",),
    'sixel: the colors of the cube used, and a band of three rows, color by color'
);

subtest 'sixel: runs' => sub {
    my $row = Imager->new(xsize => 5, ysize => 1, channels => 3);
    $row->box(filled => 1, color => Imager::Color->new(255, 0, 0));
    my $out = Acme::PrettyCure::Image::Terminal->render($row, protocol => 'sixel', width => 5);
    like($out, qr/#180!5@-/, 'five of the same sixel are !5');
};

like(dies { draw('aview') }, qr/\Aunknown protocol aview/, 'an unknown protocol');

subtest detect => sub {
    my $no_query = sub { undef };
    my %cases    = (
        kitty => [
            { KITTY_WINDOW_ID => 1 },
            { TERM            => 'xterm-kitty' },
            { TERM_PROGRAM    => 'WezTerm' },
            { TERM_PROGRAM    => 'ghostty' },
            { TERM            => 'xterm-ghostty' }
        ],
        iterm2    => [ { TERM_PROGRAM => 'iTerm.app' }, { LC_TERMINAL => 'iTerm2' } ],
        sixel     => [ { TERM => 'foot' }, { TERM => 'mlterm' }, { TERM => 'xterm-sixel' } ],
        halfblock => [ { TERM => 'xterm-256color' }, {} ],
    );
    for my ($want, $envs) (%cases) {
        for my $env (@$envs) {
            is(Acme::PrettyCure::Image::Terminal->detect(env => $env, query => $no_query),
                $want, "$want: " . join(' ', %$env));
        }
    }
    is(
        Acme::PrettyCure::Image::Terminal->detect(
            env   => { TERM => 'xterm-kitty', ACME_PRETTYCURE_IMAGE_PROTOCOL => 'halfblock' },
            query => $no_query
        ),
        'halfblock',
        'ACME_PRETTYCURE_IMAGE_PROTOCOL comes first'
    );
    is(
        Acme::PrettyCure::Image::Terminal->detect(
            env   => { TERM => 'xterm' },
            query => sub { "\e[?62;4;22c" }
        ),
        'sixel',
        'an answer to DA1 with 4 is sixel'
    );
    is(
        Acme::PrettyCure::Image::Terminal->detect(
            env   => { TERM => 'xterm' },
            query => sub { "\e[?62;22c" }
        ),
        'halfblock',
        'without 4, not'
    );
};

subtest 'a girl draws her image' => sub {
    skip_all 'Imager reads no PNG here' unless grep { $_ eq 'png' } Imager->read_types;
    my $png = Acme::PrettyCure::Image::PNG->encode(
        2, 3,
        [
            map {
                pack 'C*', map { $rgb{$_}->@* } @$_
            } @picture
        ]
    );
    my $http = bless { png => $png }, 'OnePNG';
    no strict 'refs';
    *{'OnePNG::get'} = sub ($self, $url) {
        { success => 1, status => 200, reason => 'OK', content => $self->{png} }
    };
    my ($tsubomi) = Acme::PrettyCure->girls('HeartCatch');
    open my $fh, '>', \my $out or die $!;
    $tsubomi->image(
        protocol  => 'halfblock',
        width     => 2,
        fh        => $fh,
        http      => $http,
        cache_dir => tempdir(CLEANUP => 1)
    );
    close $fh;
    is(Encode::decode_utf8($out), draw('halfblock'), 'her image, fetched and drawn');

    # The image of CureHeart is a sprite of her poses, 357 pixels each (image_crop): here, a red one
    # and a blue one. Only the first is drawn.
    my $row = (pack 'C*', (255, 0, 0) x 357) . (pack 'C*', (0, 0, 255) x 357);
    $http->{png} = Acme::PrettyCure::Image::PNG->encode(714, 357, [ ($row) x 357 ]);
    my ($mana) = Acme::PrettyCure->girls('DokiDoki');
    open $fh, '>', \$out or die $!;
    $mana->image(
        protocol  => 'halfblock',
        width     => 4,
        fh        => $fh,
        http      => $http,
        cache_dir => tempdir(CLEANUP => 1)
    );
    close $fh;
    my @colors = $out =~ /\e\[[34]8;2;(\d+;\d+;\d+)m/g;
    is(scalar @colors, 16, 'her pose alone, as tall as it is wide: 4×4 pixels');
    is([ grep { $_ ne '255;0;0' } @colors ], [], 'and all red: the first pose');

    # CureSpicy and CureYumYum are on one image, one above the other (image_crop with top and
    # height): here, red above and blue below. Each draws her own part.
    my $red  = pack 'C*', (255, 0, 0) x 264;
    my $blue = pack 'C*', (0, 0, 255) x 264;
    $http->{png} = Acme::PrettyCure::Image::PNG->encode(264, 922, [ ($red) x 380, ($blue) x 542 ]);
    my (undef, $kokone, $ran) = Acme::PrettyCure->girls('Delicious');
    for ([ $kokone, '255;0;0', 'red: the upper' ], [ $ran, '0;0;255', 'blue: the lower' ]) {
        my ($girl, $color, $part) = @$_;
        open $fh, '>', \$out or die $!;
        $girl->image(
            protocol  => 'halfblock',
            width     => 4,
            fh        => $fh,
            http      => $http,
            cache_dir => tempdir(CLEANUP => 1)
        );
        close $fh;
        @colors = $out =~ /\e\[[34]8;2;(\d+;\d+;\d+)m/g;
        ok(scalar @colors, $girl->human_name . ' draws her image');
        is([ grep { $_ ne $color } @colors ], [], $girl->human_name . " is all $part part");
    }
};

done_testing;
