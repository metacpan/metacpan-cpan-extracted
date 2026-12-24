package PDL::ML::Vision;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::ML;
use PDL::ML::Vision::Transforms;

our $VERSION = '0.002';

my %BACKENDS = (
    pdl    => 'PDL::ML::Vision::Transforms',
    opencv => 'PDL::ML::Vision::OpenCV',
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

1;

__END__

=head1 NAME

PDL::ML::Vision - Vision transforms, pluggable CV backends (OpenCV/PDL), and model loading for PDL::ML

=head1 DESCRIPTION

Provides TorchVision-style ndarray transforms in L<PDL::ML::Vision::Transforms>,
model loading via L<PDL::ML>, and a pluggable backend registry designed so
optional native computer-vision backends such as C<PDL::ML::Vision::OpenCV>
(image/video I/O, color-space conversion, bicubic/affine warps, classical CV)
slot cleanly into the C<PDL::ML::Vision::*> namespace.

=head1 SYNOPSIS

  use PDL::ML::Vision;
  use PDL::ML::Vision::Transforms qw(compose resize normalize);

  my $pipe = compose(
      resize(224, 224),
      normalize([0.485, 0.456, 0.406], [0.229, 0.224, 0.225]),
  );
  my $out = $pipe->($img_cwh);

=head1 METHODS

=head2 backends

  my @available = PDL::ML::Vision->backends;

Returns the sorted list of installed backend names (for example C<'pdl'>, and
C<'opencv'> when L<PDL::ML::Vision::OpenCV> from L<PDL::OpenCV> is installed).

=head2 backend

  my $pkg = PDL::ML::Vision->backend;           # prefers 'opencv', falls back to 'pdl'
  my $pdl = PDL::ML::Vision->backend('pdl');    # explicit pure-PDL backend

Returns the package name of the requested vision backend, or auto-selects
C<opencv> if installed and falls back to C<pdl>. Croaks if an explicitly named
backend is unknown or not installed.

=head2 register_backend

  PDL::ML::Vision->register_backend(custom => 'My::Vision::Backend');

Registers an additional vision backend package under C<$name>.

=head2 load_model

  my $model = PDL::ML::Vision->load_model('resnet50.onnx', device => 'cuda');

Loads a vision model via L<PDL::ML/load>, forwarding any options.

=head2 transforms

  my $t_pkg = PDL::ML::Vision->transforms;  # 'PDL::ML::Vision::Transforms'

Returns the default transforms package name.

=head1 STATUS

This module is experimental; its API may change as it aligns with L<PDL::Transform> and L<PDL::OpenCV>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
