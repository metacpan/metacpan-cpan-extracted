use v5.44;
use utf8;
use experimental qw(class);

# The image of a girl, from the URL in Acme::PrettyCure::Data: fetched over HTTP(S) once, and kept in
# the cache directory (XDG_CACHE_HOME, ~/.cache by default) after that. The images are not part of the
# distribution.
class Acme::PrettyCure::Image;

use File::Spec;
use File::Path  qw(make_path);
use File::Temp  ();
use Digest::MD5 qw(md5_hex);

field $url :param :reader;

# An HTTP::Tiny, or anything with its `get` (the tests give one of their own).
field $http :param = undef;

field $cache_dir :param :reader = default_cache_dir();

# The part of the image to keep (left, top, width, height of Imager's `crop`; left and top are 0 when
# left out, the others the rest of the image), or the whole image.
field $crop :param :reader = undef;

# $XDG_CACHE_HOME/acme-prettycure, or on Windows %LOCALAPPDATA%\acme-prettycure, or else
# ~/.cache/acme-prettycure.
sub default_cache_dir () {
    my $base =
           $ENV{XDG_CACHE_HOME}
        || ($^O eq 'MSWin32' && $ENV{LOCALAPPDATA})
        || File::Spec->catdir($ENV{HOME} // File::Spec->tmpdir, '.cache');
    return File::Spec->catdir($base, 'acme-prettycure');
}

# The file of the image in the cache: named by the URL, with its extension.
method cache_file {
    my ($ext) = $url =~ m{(\.[A-Za-z0-9]+)(?:\?.*)?\z};
    return File::Spec->catfile($cache_dir, md5_hex($url) . lc($ext // ''));
}

# The bytes of the image, from the cache or else fetched (and then kept in the cache).
method bytes {
    my $file = $self->cache_file;
    return slurp($file) if -s $file;

    require HTTP::Tiny;
    $http //= HTTP::Tiny->new(agent => 'Acme-PrettyCure/' . ($Acme::PrettyCure::VERSION // 'dev'));
    my $res = $http->get($url);
    die "can't get $url: $res->{status} $res->{reason}\n" unless $res->{success};

    # Written to a file of its own first: a fetch cut off halfway is never taken from the cache.
    make_path($cache_dir);
    my $tmp = File::Temp->new(DIR => $cache_dir, UNLINK => 0);
    binmode $tmp;
    print {$tmp} $res->{content};
    close $tmp or die "$tmp: $!";
    rename "$tmp", $file or die "$file: $!";
    return $res->{content};
}

# The image, as an Imager object, cut to `crop`. The format is told from the bytes; JPEG and GIF need
# the Imager::File::JPEG and Imager::File::GIF plugins (and libjpeg and giflib).
method imager {
    require Imager;
    my $img = Imager->new;
    $img->read(data => $self->bytes) or die "can't read the image of $url: " . $img->errstr . "\n";
    return $img unless $crop;

    # From the top left: Imager's `crop` takes the middle when left and top are left out.
    return $img->crop(left => 0, top => 0, %$crop)
        // die "can't crop the image of $url: " . $img->errstr . "\n";
}

sub slurp ($file) {
    open my $fh, '<:raw', $file or die "$file: $!";
    local $/;
    return scalar <$fh>;
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Image - キャラクターの画像の取得とキャッシュ

=head1 SYNOPSIS

  my $image  = Acme::PrettyCure::Image->new(url => $girl->image_url);
  my $imager = $image->imager;    # Imager のオブジェクト

=head1 DESCRIPTION

画像を HTTP::Tiny で取り（HTTPS には IO::Socket::SSL）、C<$XDG_CACHE_HOME/acme-prettycure>（C<~/.cache/acme-prettycure>）に置く。2 回目からはそこから読む。C<http>（HTTP::Tiny と同じ C<get> を持つもの）と C<cache_dir> を渡せる。C<crop>（Imager の C<crop> に渡す C<left>、C<top>、C<width>、C<height>。C<left> と C<top> は省くと 0）を渡すと、C<imager> はその範囲を切り出して返す。キャッシュには元の画像を置く。端末に出すのは L<Acme::PrettyCure::Image::Terminal>。

=cut
