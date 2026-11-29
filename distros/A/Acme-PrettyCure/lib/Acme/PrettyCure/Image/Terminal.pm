use v5.44;
use utf8;
use experimental qw(class defer signature_named_parameters);

# Draws an image in the terminal, by the best way the terminal has:
#
#   kitty      the Kitty graphics protocol (Kitty, WezTerm, Ghostty)
#   iterm2     the inline images of iTerm2 (iTerm2, WezTerm)
#   sixel      Sixel (foot, mlterm, xterm with sixel, ...)
#   halfblock  24-bit colors and the upper half block (▀): two pixels a cell, in any terminal
#
#   print Acme::PrettyCure::Image::Terminal->render($imager, width => 40);
package Acme::PrettyCure::Image::Terminal;

use MIME::Base64 qw(encode_base64);
use Acme::PrettyCure::Image::PNG;

our @PROTOCOLS = qw(kitty iterm2 sixel halfblock);

# The picture of an Imager image as `width` cells: drawn by `protocol` (`auto`: by `detect`).
sub render (
    $class, $imager,
    :$protocol = 'auto',
    :$width    = 40,
    :$env      = \%ENV,
    :$query    = \&query_da1
    )
{
    $protocol = $class->detect(env => $env, query => $query) if $protocol eq 'auto';
    my $drawer = {
        kitty     => 'Acme::PrettyCure::Image::Terminal::Kitty',
        iterm2    => 'Acme::PrettyCure::Image::Terminal::ITerm2',
        sixel     => 'Acme::PrettyCure::Image::Terminal::Sixel',
        halfblock => 'Acme::PrettyCure::Image::Terminal::HalfBlock',
    }->{$protocol} // die "unknown protocol $protocol (@PROTOCOLS or auto)\n";
    return $drawer->new(columns => $width)->draw($imager);
}

# The protocol of the terminal, from the environment (ACME_PRETTYCURE_IMAGE_PROTOCOL first), or else
# from its answer to DA1 (`query`, a code that returns it), or else halfblock.
sub detect ($class, :$env = \%ENV, :$query = \&query_da1) {
    my %e    = %$env;
    my $want = $e{ACME_PRETTYCURE_IMAGE_PROTOCOL} // '';
    return $want if grep { $_ eq $want } @PROTOCOLS;

    my $term    = $e{TERM}         // '';
    my $program = $e{TERM_PROGRAM} // '';
    return 'kitty'
        if defined $e{KITTY_WINDOW_ID}
        || $term eq 'xterm-kitty'
        || $term eq 'xterm-ghostty'
        || $program eq 'ghostty'
        || $program eq 'WezTerm';
    return 'iterm2' if $program eq 'iTerm.app' || ($e{LC_TERMINAL} // '') eq 'iTerm2';
    return 'sixel'  if $term =~ /sixel|\Amlterm|\Afoot|\Ayaft|\Acontour/;
    return 'sixel'  if $query && has_sixel($query->() // '');
    return 'halfblock';
}

# Whether the answer to DA1 (CSI ? Ps ; ... c) lists 4, Sixel graphics.
sub has_sixel ($answer) {
    my ($attrs) = $answer =~ /\e\[\?([\d;]*)c/ or return false;
    return !!grep { $_ eq '4' } split /;/, $attrs;
}

# Asks the terminal its attributes (DA1), when both STDIN and STDOUT are the terminal, and returns its
# answer, or none. It waits 0.1 seconds for each byte.
sub query_da1 () {

  # Both are the terminal itself (not "interactive"): the question goes out and the answer comes in.
    return unless -t STDIN && -t STDOUT;    ## no critic (ProhibitInteractiveTest)
    require POSIX;
    my $fd   = fileno STDIN;
    my $orig = POSIX::Termios->new;
    $orig->getattr($fd) or return;
    my $raw = POSIX::Termios->new;
    $raw->getattr($fd);
    $raw->setlflag($raw->getlflag & ~(POSIX::ECHO() | POSIX::ICANON()));
    $raw->setcc(POSIX::VMIN(),  0);
    $raw->setcc(POSIX::VTIME(), 1);
    $raw->setattr($fd, POSIX::TCSANOW()) or return;
    defer { $orig->setattr($fd, POSIX::TCSANOW()) }

    syswrite STDOUT, "\e[c";
    my $answer = '';
    while (sysread STDIN, my $byte, 1) {
        $answer .= $byte;
        last if $byte eq 'c' || length $answer > 64;
    }
    return $answer;
}

# The pixels of an Imager image, `width` pixels wide (never wider than it is) and as tall as keeps its
# shape: (width, height, rows), each row a string of R G B bytes.
sub pixels ($imager, $width) {
    my $img = $imager;
    $img = $img->to_rgb8                      if $img->type eq 'paletted';
    $img = $img->convert(preset => 'noalpha') if $img->getchannels == 2 || $img->getchannels == 4;
    $img = $img->convert(preset => 'rgb')     if $img->getchannels == 1;
    $img = $img->scale(xpixels => $width)     if $width < $img->getwidth;
    my @rows = map { scalar $img->getsamples(y => $_, type => '8bit') } 0 .. $img->getheight - 1;
    return ($img->getwidth, $img->getheight, \@rows);
}

# How a protocol draws a picture `columns` cells wide.
class Acme::PrettyCure::Image::Terminal::Drawer;

field $columns :param :reader;

# The pixels a cell is drawn with, across, for the protocols that the terminal scales (about the width of
# a cell).
method pixels_per_column { 10 }

method draw ($imager) {
    return $self->picture(
        Acme::PrettyCure::Image::Terminal::pixels($imager, $columns * $self->pixels_per_column));
}

# The Kitty graphics protocol: the RGB pixels (f=24), in chunks of 4096 bytes of base64, shown `columns`
# cells wide (c=).
class Acme::PrettyCure::Image::Terminal::Kitty :isa(Acme::PrettyCure::Image::Terminal::Drawer);

use MIME::Base64 qw(encode_base64);

method picture ($width, $height, $rows) {
    my $data   = encode_base64(join('', @$rows), '');
    my @chunks = unpack '(a4096)*', $data;
    my $out    = '';
    for my ($i, $chunk) (builtin::indexed @chunks) {
        my $more = $i < $#chunks ? 1 : 0;
        my $keys =
            $i == 0 ? sprintf('a=T,f=24,s=%d,v=%d,c=%d,', $width, $height, $self->columns) : '';
        $out .= "\e_G${keys}m=$more;$chunk\e\\";
    }
    return "$out\n";
}

# The inline images of iTerm2: a PNG, shown `columns` cells wide.
class Acme::PrettyCure::Image::Terminal::ITerm2 :isa(Acme::PrettyCure::Image::Terminal::Drawer);

use MIME::Base64 qw(encode_base64);

method picture ($width, $height, $rows) {
    my $png = Acme::PrettyCure::Image::PNG->encode($width, $height, $rows);
    return sprintf("\e]1337;File=inline=1;size=%d;width=%d;preserveAspectRatio=1:%s\a\n",
        length $png, $self->columns, encode_base64($png, ''));
}

# Sixel: the pixels in the colors of the 6×6×6 cube, six rows to a band, with runs of a sixel as "!n".
class Acme::PrettyCure::Image::Terminal::Sixel :isa(Acme::PrettyCure::Image::Terminal::Drawer);

method picture ($width, $height, $rows) {

    # The color of each pixel: its index in the cube.
    my @color = map {
        my @rgb = unpack 'C*', $_;
        [
            map {
                my ($r, $g, $b) = map { int($_ * 5 / 255 + 0.5) } @rgb[ $_ * 3 .. $_ * 3 + 2 ];
                $r * 36 + $g * 6 + $b
            } 0 .. $width - 1
        ]
    } @$rows;

    my %used = map { $_ => 1 } map { @$_ } @color;
    my $out  = sprintf("\eP0;1;0q\"1;1;%d;%d", $width, $height);
    for my $c (sort { $a <=> $b } keys %used) {
        my ($r, $g, $b) = (int($c / 36), int($c / 6) % 6, $c % 6);
        $out .= sprintf('#%d;2;%d;%d;%d', $c, map { int($_ * 100 / 5 + 0.5) } $r, $g, $b);
    }
    for (my $top = 0 ; $top < $height ; $top += 6) {
        my @band = grep { defined } @color[ $top .. $top + 5 ];
        my %in   = map  { $_ => 1 } map { @$_ } @band;
        my @lines;
        for my $c (sort { $a <=> $b } keys %in) {
            my $sixels = join '', map {
                my $x    = $_;
                my $bits = 0;
                $band[$_][$x] == $c and $bits |= 1 << $_ for 0 .. $#band;
                chr(63 + $bits);
            } 0 .. $width - 1;
            $sixels =~ s/((.)\2{3,})/'!' . length($1) . $2/ge;
            push @lines, "#$c$sixels";
        }
        $out .= join('$', @lines) . '-';
    }
    return "$out\e\\\n";
}

# Any terminal with 24-bit colors: a cell is the upper half block (▀), its upper pixel in the color of
# the text and its lower pixel in the color of the background. A pixel a column.
class Acme::PrettyCure::Image::Terminal::HalfBlock :isa(Acme::PrettyCure::Image::Terminal::Drawer);

method pixels_per_column { 1 }

method picture ($width, $height, $rows) {
    my $out = '';
    for (my $y = 0 ; $y < $height ; $y += 2) {
        my @upper = unpack 'C*', $rows->[$y];
        my @lower = $y + 1 < $height ? unpack('C*', $rows->[ $y + 1 ]) : ();
        for my $x (0 .. $width - 1) {
            my @u = @upper[ $x * 3 .. $x * 3 + 2 ];
            my $bg =
                @lower ? sprintf("\e[48;2;%d;%d;%dm", @lower[ $x * 3 .. $x * 3 + 2 ]) : "\e[49m";
            $out .= sprintf("\e[38;2;%d;%d;%dm", @u) . $bg . '▀';
        }
        $out .= "\e[0m\n";
    }
    return $out;
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Image::Terminal - 端末に画像を出す

=head1 SYNOPSIS

  print Acme::PrettyCure::Image::Terminal->render($imager, protocol => 'auto', width => 40);

=head1 DESCRIPTION

Kitty graphics protocol（C<kitty>）、iTerm2 の inline images（C<iterm2>）、Sixel（C<sixel>）、24 ビットカラーと上半分のブロック（C<halfblock>）で、Imager の画像を C<width> セルの幅に描いた文字列を返す。C<auto> は C<detect> で選ぶ: C<ACME_PRETTYCURE_IMAGE_PROTOCOL>、C<KITTY_WINDOW_ID> / C<TERM> / C<TERM_PROGRAM> / C<LC_TERMINAL>、端末の DA1 の答え、の順で、どれでもなければ C<halfblock>。

=cut
