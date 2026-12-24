package PDL::ML::Vision::Transforms;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use Scalar::Util qw(blessed);
use PDL::LiteF;
use PDL::Transform;

our $VERSION = '0.002';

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

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
