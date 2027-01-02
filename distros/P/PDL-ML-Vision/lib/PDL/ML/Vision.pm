package PDL::ML::Vision;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::ML;
use PDL::ML::Vision::Transforms;

our $VERSION = '0.003';

my %BACKENDS = (
    pdl    => 'PDL::ML::Vision::Transforms',
    opencv => 'PDL::Transform::OpenCV',
);

sub _try_require {
    my ($pkg) = @_;
    (my $file = "$pkg.pm") =~ s{::}{/}g;
    return 1 if $INC{$file};
    return eval "require $pkg; 1";
}

sub register_backend {
    my ($class, $name, $pkg) = @_;
    croak 'backend name and package required'
        unless defined $name && length $name && defined $pkg && length $pkg;
    $BACKENDS{$name} = $pkg;
    return 1;
}

sub backends {
    my ($class) = @_;
    my @found;
    for my $name (sort keys %BACKENDS) {
        push @found, $name if _try_require($BACKENDS{$name});
    }
    return @found;
}

sub backend {
    my ($class, $name) = @_;
    if (defined $name && length $name) {
        my $pkg = $BACKENDS{$name} // croak "Unknown vision backend '$name'";
        _try_require($pkg) or croak "Vision backend '$name' ($pkg) is not installed";
        return $pkg;
    }
    return $BACKENDS{opencv} if _try_require($BACKENDS{opencv});
    return $BACKENDS{pdl};
}

sub load_model {
    my ($class, $target, %opts) = @_;
    croak 'model path or URI is required' unless defined $target && length $target;
    return PDL::ML->load($target, %opts);
}

sub transforms {
    return 'PDL::ML::Vision::Transforms';
}

sub imread {
    my ($class, $path) = @_;
    if (!defined $path && defined $class && -f $class) {
        $path = $class;
    }
    croak 'imread requires an existing file path'
        unless defined $path && length $path && -f $path;

    # 1. Pure-Perl PNM (P6 RGB / P5 grayscale) fast path
    if ($path =~ /\.(?:ppm|pgm|pnm)\z/i) {
        return _read_pnm($path);
    }

    # 2. OpenCV Imgcodecs if installed
    if (_try_require('PDL::OpenCV::Imgcodecs')) {
        return PDL::OpenCV::Imgcodecs::imread($path, PDL::OpenCV::Imgcodecs::IMREAD_COLOR());
    }

    # 3. Core PDL::IO::Pic (rpic)
    if (_try_require('PDL::IO::Pic')) {
        my $img = PDL::IO::Pic::rpic($path);
        return $img;
    }

    croak "Cannot decode '$path': install PDL::OpenCV or netpbm (for PDL::IO::Pic), or use PPM/PGM";
}

sub imwrite {
    my ($class, $path, $img) = @_;
    if (ref($path) && eval { $path->isa('PDL') }) {
        $img  = $path;
        $path = $class;
    }
    croak 'imwrite requires a file path and PDL ndarray'
        unless defined $path && length $path && ref($img) && eval { $img->isa('PDL') };

    if ($path =~ /\.(?:ppm|pgm|pnm)\z/i) {
        return _write_pnm($path, $img);
    }
    if (_try_require('PDL::OpenCV::Imgcodecs')) {
        return PDL::OpenCV::Imgcodecs::imwrite($path, $img);
    }
    if (_try_require('PDL::IO::Pic')) {
        PDL::IO::Pic::wpic($img, $path);
        return 1;
    }
    croak "Cannot encode '$path': install PDL::OpenCV or netpbm (for PDL::IO::Pic), or use PPM/PGM";
}

sub _read_pnm {
    my ($path) = @_;
    open my $fh, '<:raw', $path or croak "Cannot open '$path': $!";
    local $/;
    my $raw = <$fh>;
    close $fh;

    my ($magic, $w, $h, $maxval, $rest) =
        $raw =~ /\A(P[56])\s+(?:#[^\n]*\n\s*)*(\d+)\s+(?:#[^\n]*\n\s*)*(\d+)\s+(?:#[^\n]*\n\s*)*(\d+)\s(.*)\z/s;
    croak "Invalid PNM header in '$path'" unless defined $magic && $maxval == 255;

    my $c = ($magic eq 'P6') ? 3 : 1;
    my $expected = $c * $w * $h;
    croak "Truncated PNM payload in '$path'" unless length($rest) >= $expected;
    my $p = PDL->zeroes(PDL::byte(), $c, $w, $h);
    ${ $p->get_dataref } = substr($rest, 0, $expected);
    $p->upd_data;
    return ($c == 1) ? $p->slice('(0),:,:')->sever : $p;
}

sub _write_pnm {
    my ($path, $img) = @_;
    my $b = $img->byte->sever;
    my ($magic, $w, $h);
    if ($b->ndims == 3 && $b->dim(0) == 3) {
        ($magic, $w, $h) = ('P6', $b->dim(1), $b->dim(2));
    } elsif ($b->ndims == 2) {
        ($magic, $w, $h) = ('P5', $b->dim(0), $b->dim(1));
    } else {
        croak 'PNM imwrite requires a 2D (W, H) or 3D (3, W, H) ndarray';
    }
    open my $fh, '>:raw', $path or croak "Cannot write '$path': $!";
    print {$fh} "$magic\n$w $h\n255\n", ${ $b->get_dataref };
    close $fh;
    return 1;
}

1;

__END__

=head1 NAME

PDL::ML::Vision - Vision transforms, pluggable CV backends (OpenCV/PDL), and model loading for PDL::ML

=head1 DESCRIPTION

Reads and writes images, loads models with L<PDL::ML>, and keeps a list of
backend packages for image processing. The transforms that prepare an image for a
model are in L<PDL::ML::Vision::Transforms>.

=head1 SYNOPSIS

  use strict;
  use warnings;
  use PDL;
  use PDL::ML::Vision;
  use PDL::ML::Vision::Transforms qw(compose resize normalize);

  my $img_cwh = sequence(byte, 3, 256, 256);
  my $pipe = compose(
      sub { resize($_[0], 224, 224) },
      sub { normalize($_[0], mean => [0.485, 0.456, 0.406], std => [0.229, 0.224, 0.225]) },
  );
  my $out = $pipe->($img_cwh);

=head1 METHODS

=head2 backends

=for ref
<<<<<<< HEAD

my @available = PDL::ML::Vision->backends;

  my @available = PDL::ML::Vision->backends;
=======
>>>>>>> upstream/main

List the backends that are installed.

=for usage

    my @names = PDL::ML::Vision->backends;

Returns the names in alphabetical order. C<pdl> is
L<PDL::ML::Vision::Transforms>, and C<opencv> is C<PDL::Transform::OpenCV>. This
loads the package of every backend that it finds.

=head2 backend

=for ref
<<<<<<< HEAD

my $pkg = PDL::ML::Vision->backend; # prefers 'opencv', falls back to 'pdl' my $pdl = PDL::ML::Vision->backend('pdl'); # explicit pure-PDL backend

  my $pkg = PDL::ML::Vision->backend;           # prefers 'opencv', falls back to 'pdl'
  my $pdl = PDL::ML::Vision->backend('pdl');    # explicit pure-PDL backend
=======
>>>>>>> upstream/main

Load a backend and return the name of its package.

=for usage

    my $package = PDL::ML::Vision->backend;
    my $package = PDL::ML::Vision->backend('pdl');

Without a name, this is C<opencv> if it is installed, and C<pdl> otherwise. Dies
if the named backend is unknown or cannot be loaded.

=head2 register_backend

=for ref
<<<<<<< HEAD

PDL::ML::Vision->register_backend(custom => 'My::Vision::Backend');

  PDL::ML::Vision->register_backend(custom => 'My::Vision::Backend');
=======
>>>>>>> upstream/main

Add a backend.

=for usage

    PDL::ML::Vision->register_backend(custom => 'My::Vision::Backend');

The arguments are a name and a package. The package is not loaded until it is
needed. A backend with the same name is replaced. Returns 1, and dies if the name
or the package is missing.

=head2 load_model

=for ref
<<<<<<< HEAD

my $model = PDL::ML::Vision->load_model('resnet50.onnx', device => 'cuda');

  my $model = PDL::ML::Vision->load_model('resnet50.onnx', device => 'cuda');
=======
>>>>>>> upstream/main

Load a model with L<PDL::ML>.

=for usage

    my $model = PDL::ML::Vision->load_model('resnet50.onnx', device => 'cuda');

The options are passed to the C<load> method of L<PDL::ML>, and its result is
returned. Dies if the path or URI is missing.

=head2 transforms

=for ref
<<<<<<< HEAD

my $t_pkg = PDL::ML::Vision->transforms; # 'PDL::ML::Vision::Transforms'

  my $t_pkg = PDL::ML::Vision->transforms;  # 'PDL::ML::Vision::Transforms'
=======
>>>>>>> upstream/main

Return the name of the package with the transforms.

=for usage

    my $package = PDL::ML::Vision->transforms;

This is always C<PDL::ML::Vision::Transforms>, whatever backends there are.

=head2 imread

=for ref

Read an image file.

=for usage

    my $image = PDL::ML::Vision->imread('photo.ppm');

The ending of the name decides how the file is read:

=over 4

=item C<.ppm>, C<.pgm>, and C<.pnm>

Read in Perl. The result is a C<byte> ndarray of dimensions (3, width, height)
for colour, with red first, or (width, height) for grey. The first row of the
image is at height 0. Only the binary formats P6 and P5 with a largest value of
255 are supported.

=item Others

Read by C<PDL::OpenCV::Imgcodecs> if it is installed, as a colour image with the
channels in the order of OpenCV: blue, green, red. Otherwise read by C<rpic> of
L<PDL::IO::Pic>, and returned as it comes from there.

=back

Dies if the file does not exist or cannot be decoded.

=head2 imwrite

=for ref

Write an image file.

=for usage

    PDL::ML::Vision->imwrite('photo.ppm', $image);

For names that end in C<.ppm>, C<.pgm>, or C<.pnm>, the image has the dimensions
(3, width, height) or (width, height), and it dies otherwise. Colour images are
written as P6 and grey ones as P5, whatever the ending is. The values are
converted to C<byte> without scaling, so multiply an image between 0 and 1 by 255
first. Returns 1.

Other files are written by C<PDL::OpenCV::Imgcodecs> if it is installed, which
expects blue first, and its result is returned. Otherwise C<wpic> of
L<PDL::IO::Pic> writes them. Dies if neither is installed, or if the path or the
ndarray is missing.

=head1 STATUS

This module is experimental; its API may change as it aligns with L<PDL::Transform> and L<PDL::OpenCV>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
