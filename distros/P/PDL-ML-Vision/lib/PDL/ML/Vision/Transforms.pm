package PDL::ML::Vision::Transforms;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use Scalar::Util qw(blessed);
use PDL::LiteF;
use PDL::Transform;

our $VERSION = '0.003';

our @EXPORT_OK = qw(
    compose
    to_float_unit
    normalize
    center_crop
    resize
    imagenet_normalize
    clip_normalize
    siglip_normalize
    t_channel_affine
    t_to_float_unit
    t_normalize
    t_imagenet_normalize
    t_clip_normalize
    t_siglip_normalize
);

sub compose {
    my (@steps) = @_;
    return sub {
        my ($img) = @_;
        for my $fn (@steps) {
            $img = $fn->($img);
        }
        return $img;
    };
}

# Converts uint8 [0..255] or numeric (C, W, H) ndarray to float32 [0.0..1.0]
sub to_float_unit {
    my ($img) = @_;
    croak 'PDL ndarray required' unless defined $img && blessed($img) && $img->isa('PDL');
    my $f = $img->float;
    return ($img->type == byte || $f->max->sclr > 1.0) ? ($f / 255.0) : $f;
}

# Expects (C, W, H) ndarray; mean/std may be arrayref or PDL ndarray
sub normalize {
    my ($img, %opts) = @_;
    croak '3D (C, W, H) ndarray required' unless defined $img && blessed($img) && $img->isa('PDL') && $img->ndims == 3;
    my $mean = $opts{mean};
    my $std  = $opts{std};
    croak 'mean (arrayref or PDL) required' unless defined $mean;
    croak 'std (arrayref or PDL) required'  unless defined $std;
    croak 'mean must be an arrayref or PDL' unless ref($mean) eq 'ARRAY' || (blessed($mean) && $mean->isa('PDL'));
    croak 'std must be an arrayref or PDL'  unless ref($std) eq 'ARRAY'  || (blessed($std)  && $std->isa('PDL'));

    my $f = $img->float;
    my $m = PDL->topdl(float, $mean);
    my $s = PDL->topdl(float, $std);
    return (($f - $m) / $s)->sever;
}

sub imagenet_normalize {
    my ($img) = @_;
    return normalize(
        $img,
        mean => [ 0.485, 0.456, 0.406 ],
        std  => [ 0.229, 0.224, 0.225 ],
    );
}

sub clip_normalize {
    my ($img) = @_;
    return normalize(
        $img,
        mean => [ 0.48145466, 0.4578275, 0.40821073 ],
        std  => [ 0.26862954, 0.26130258, 0.27577711 ],
    );
}

sub siglip_normalize {
    my ($img) = @_;
    return normalize(
        $img,
        mean => [ 0.5, 0.5, 0.5 ],
        std  => [ 0.5, 0.5, 0.5 ],
    );
}

# Expects (C, W, H) ndarray
sub center_crop {
    my ($img, $crop_w, $crop_h) = @_;
    $crop_h //= $crop_w;
    croak '3D (C, W, H) ndarray required' unless $img->ndims == 3;
    croak 'positive crop dimensions required' unless $crop_w > 0 && $crop_h > 0;
    my ($c, $w, $h) = $img->dims;
    croak 'crop dimensions exceed image size' if $crop_w > $w || $crop_h > $h;
    my $x0 = int(($w - $crop_w) / 2);
    my $y0 = int(($h - $crop_h) / 2);
    return $img->slice(':', [$x0, $x0 + $crop_w - 1], [$y0, $y0 + $crop_h - 1])->sever;
}

# Resize (C, W, H) ndarray using PDL::Transform
sub resize {
    my ($img, $new_w, $new_h, %opts) = @_;
    $new_h //= $new_w;
    croak '3D (C, W, H) ndarray required' unless $img->ndims == 3;
    croak 'positive resize dimensions required' unless $new_w > 0 && $new_h > 0;
    my ($c, $w, $h) = $img->dims;
    my $method = $opts{method} // 's';
    my $tx = t_scale([$new_w / $w, $new_h / $h]);
    my $whc = $img->float->mv(0, 2);
    my $res = $whc->map($tx, [$new_w, $new_h, $c], { method => $method });
    return $res->mv(2, 0)->sever;
}

sub t_channel_affine {
    my (%opts) = @_;
    return PDL::ML::Vision::Transforms::ChannelAffine->new(%opts);
}

sub t_to_float_unit {
    return t_channel_affine(
        scale  => 1.0 / 255.0,
        offset => 0.0,
        name   => 'to_float_unit',
    );
}

sub t_normalize {
    my (%opts) = @_;
    my $mean = $opts{mean};
    my $std  = $opts{std};
    croak 'mean (arrayref or PDL) required' unless defined $mean;
    croak 'std (arrayref or PDL) required'  unless defined $std;
    my $m = PDL->topdl(float, $mean);
    my $s = PDL->topdl(float, $std);
    return t_channel_affine(
        scale  => (1.0 / $s)->sever,
        offset => (-$m / $s)->sever,
        name   => ($opts{name} // 'normalize'),
    );
}

sub t_imagenet_normalize {
    return t_normalize(
        mean => [ 0.485, 0.456, 0.406 ],
        std  => [ 0.229, 0.224, 0.225 ],
        name => 'imagenet_normalize',
    );
}

sub t_clip_normalize {
    return t_normalize(
        mean => [ 0.48145466, 0.4578275, 0.40821073 ],
        std  => [ 0.26862954, 0.26130258, 0.27577711 ],
        name => 'clip_normalize',
    );
}

sub t_siglip_normalize {
    return t_normalize(
        mean => [ 0.5, 0.5, 0.5 ],
        std  => [ 0.5, 0.5, 0.5 ],
        name => 'siglip_normalize',
    );
}

package PDL::ML::Vision::Transforms::ChannelAffine;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::LiteF;
use PDL::Transform;

our @ISA = ('PDL::Transform');

sub new {
    my ($class, %opts) = @_;
    my $scale  = defined $opts{scale}  ? PDL->topdl(float, $opts{scale})  : PDL->topdl(float, 1.0);
    my $offset = defined $opts{offset} ? PDL->topdl(float, $opts{offset}) : PDL->topdl(float, 0.0);
    my $me = $class->SUPER::new;
    $me->{name}   = $opts{name} // 'channel_affine';
    $me->{params} = { scale => $scale, offset => $offset };
    $me->{func}   = sub {
        my ($data, $p) = @_;
        return ($data->float * $p->{scale} + $p->{offset})->sever;
    };
    $me->{inv}    = sub {
        my ($data, $p) = @_;
        return (($data->float - $p->{offset}) / $p->{scale})->sever;
    };
    return $me;
}

sub try_fuse {
    my ($self, $inner) = @_;
    return undef unless ref($inner) eq ref($self);
    my $a2 = $self->{params}{scale};
    my $b2 = $self->{params}{offset};
    my $a1 = $inner->{params}{scale};
    my $b1 = $inner->{params}{offset};
    return ref($self)->new(
        scale  => ($a2 * $a1)->sever,
        offset => ($a2 * $b1 + $b2)->sever,
        name   => $self->{name} . ' o ' . $inner->{name},
    );
}

1;

__END__

=head1 NAME

PDL::ML::Vision::Transforms - Composable CWH image preprocessing transforms built on PDL::Transform

<<<<<<< HEAD
=head1 FUNCTIONS

=======
=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Vision::Transforms qw(
        compose to_float_unit resize center_crop imagenet_normalize
    );

    my $prepare = compose(
        \&to_float_unit,
        sub { resize($_[0], 256, 256) },
        sub { center_crop($_[0], 224) },
        \&imagenet_normalize,
    );
    my $input = $prepare->($image);

=head1 DESCRIPTION

Prepares images for vision models. Images have the dimensions (channels, width,
height).

The functions whose names start with C<t_> return a L<PDL::Transform> object in
place of changing an image. Use its C<apply> and C<invert> methods, and join such
objects with C<t_compose>, which applies the last one first.

=head1 FUNCTIONS

Nothing is exported by default.

>>>>>>> upstream/main
=head2 compose

=for ref

<<<<<<< HEAD
C<compose> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Join several steps into one function.

=for usage

    my $prepare = compose(\&to_float_unit, sub { resize($_[0], 224, 224) });
    my $result  = $prepare->($image);

Each step is a code reference that takes an image and returns one. The first step
runs first. Without steps, the function returns its argument.
>>>>>>> upstream/main

=head2 to_float_unit

=for ref

<<<<<<< HEAD
C<to_float_unit> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Convert an image to floating-point values between 0 and 1.

=for usage

    my $unit = to_float_unit($image);

A C<byte> image is divided by 255. An image of another type is divided by 255
only if its largest value is above 1. Works for any dimensions, and dies if the
argument is not an ndarray.
>>>>>>> upstream/main

=head2 normalize

=for ref

<<<<<<< HEAD
C<normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Subtract a mean from each channel and divide by a standard deviation.

=for usage

    my $result = normalize($image,
        mean => [0.5, 0.5, 0.5], std => [0.25, 0.25, 0.25]);

C<mean> and C<std> are arrayrefs or ndarrays with a value for each channel, and
both are required. Returns a new C<float> ndarray. The image is not scaled first:
use L</to_float_unit> if the values are for images between 0 and 1. Dies if the
image does not have three dimensions.
>>>>>>> upstream/main

=head2 imagenet_normalize

=for ref

<<<<<<< HEAD
C<imagenet_normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Normalize an RGB image with the values for ImageNet models.

=for usage

    my $result = imagenet_normalize(to_float_unit($image));

The mean is (0.485, 0.456, 0.406) and the standard deviation is (0.229, 0.224,
0.225). See L</normalize>.
>>>>>>> upstream/main

=head2 clip_normalize

=for ref

<<<<<<< HEAD
C<clip_normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Normalize an RGB image with the values for CLIP models.

=for usage

    my $result = clip_normalize(to_float_unit($image));

The mean is (0.48145466, 0.4578275, 0.40821073) and the standard deviation is
(0.26862954, 0.26130258, 0.27577711). See L</normalize>.
>>>>>>> upstream/main

=head2 siglip_normalize

=for ref

<<<<<<< HEAD
C<siglip_normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Normalize an RGB image with the values for SigLIP models.

=for usage

    my $result = siglip_normalize(to_float_unit($image));

The mean and the standard deviation are 0.5 for each channel, so values from 0 to
1 become values from -1 to 1. See L</normalize>.
>>>>>>> upstream/main

=head2 center_crop

=for ref

<<<<<<< HEAD
C<center_crop> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Cut out the middle of an image.

=for usage

    my $square = center_crop($image, 224);
    my $result = center_crop($image, $width, $height);

The height is the same as the width by default. Returns a copy of the same type.
If the margin is odd, the smaller part is at the start. Dies if the image does
not have three dimensions, or if the size is not positive or is larger than the
image.
>>>>>>> upstream/main

=head2 resize

=for ref

<<<<<<< HEAD
C<resize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Change the width and height of an image.

=for usage

    my $square = resize($image, 224);
    my $result = resize($image, $width, $height, method => 'l');

The height is the same as the width by default, but is needed before options.
The proportions are not kept. The image is converted to C<float> first. C<method>
is a method of C<map> in L<PDL::Transform>, and is C<s> by default, which takes
the nearest pixel. Dies if the image does not have three dimensions, or if the
size is not positive.
>>>>>>> upstream/main

=head2 t_channel_affine

=for ref

<<<<<<< HEAD
C<t_channel_affine> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Make a transform that multiplies each channel and adds an offset.

=for usage

    my $t = t_channel_affine(scale => [2, 2, 2], offset => [-1, -1, -1]);
    my $result = $t->apply($image);

C<scale> and C<offset> are numbers, or arrayrefs or ndarrays with a value for
each channel. They are 1 and 0 by default. C<name> is the name of the transform,
C<channel_affine> by default. The result of C<apply> is C<float>.
>>>>>>> upstream/main

=head2 t_to_float_unit

=for ref

<<<<<<< HEAD
C<t_to_float_unit> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Make a transform that divides an image by 255.

=for usage

    my $unit = t_to_float_unit()->apply($image);

Unlike L</to_float_unit>, it always divides, whatever the type and values are.
>>>>>>> upstream/main

=head2 t_normalize

=for ref

<<<<<<< HEAD
C<t_normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Make a transform that does the same as L</normalize>.

=for usage

    my $t = t_normalize(mean => [0.5, 0.5, 0.5], std => [0.25, 0.25, 0.25]);

C<mean> and C<std> are required. C<name> is C<normalize> by default.
>>>>>>> upstream/main

=head2 t_imagenet_normalize

=for ref

<<<<<<< HEAD
C<t_imagenet_normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Make a transform with the values of L</imagenet_normalize>.

=for usage

    my $t = t_compose(t_imagenet_normalize(), t_to_float_unit());
    my $result = $t->apply($image);

This divides by 255 and then normalizes. C<t_compose> comes from
L<PDL::Transform>.
>>>>>>> upstream/main

=head2 t_clip_normalize

=for ref

<<<<<<< HEAD
C<t_clip_normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Make a transform with the values of L</clip_normalize>.

=for usage

    my $t = t_clip_normalize();
>>>>>>> upstream/main

=head2 t_siglip_normalize

=for ref

<<<<<<< HEAD
C<t_siglip_normalize> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Make a transform with the values of L</siglip_normalize>.

=for usage

    my $t = t_siglip_normalize();

=head1 METHODS

These belong to C<PDL::ML::Vision::Transforms::ChannelAffine>, the subclass of
L<PDL::Transform> that the C<t_> functions return.
>>>>>>> upstream/main

=head2 new

=for ref

<<<<<<< HEAD
C<new> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Make a ChannelAffine transform.

=for usage

    my $t = PDL::ML::Vision::Transforms::ChannelAffine->new(%options);

The options are those of L</t_channel_affine>, which calls this.
>>>>>>> upstream/main

=head2 try_fuse

=for ref

<<<<<<< HEAD
C<try_fuse> in L<PDL::ML::Vision::Transforms> (Composable CWH image preprocessing transforms built on PDL::Transform).
=======
Merge two ChannelAffine transforms into one.

=for usage

    my $both = $second->try_fuse($first);

The result does the same as C<$first> followed by C<$second>, in one step.
Returns C<undef> if C<$first> is of another class.
>>>>>>> upstream/main

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
