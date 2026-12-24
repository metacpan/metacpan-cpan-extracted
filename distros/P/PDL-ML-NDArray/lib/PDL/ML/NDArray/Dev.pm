package PDL::ML::NDArray::Dev;

use 5.016;
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Spec;

our $VERSION = '0.002';

# Temporary PDL::Core::Dev-style helper; expected to move into core PDL.
sub _dist_share_inc {
    my $mod_path = __FILE__;
    my $dir = dirname(File::Spec->rel2abs($mod_path));
    # Check installed auto/share or repo include/ directory
    my @candidates = (
        File::Spec->catdir($dir, '..', '..', '..', '..', 'include'),
        File::Spec->catdir($dir, '..', '..', '..', '..', '..', 'include'),
        File::Spec->catdir($dir, 'include'),
    );
    for my $cand (@candidates) {
        return File::Spec->canonpath($cand)
            if -f File::Spec->catfile($cand, 'dlpack', 'dlpack.h');
    }
    return File::Spec->canonpath($candidates[0]);
}

sub include_dir {
    my ($class) = @_;
    die 'PDL::ML::NDArray::Dev->include_dir requires class invocant'
        unless defined $class && !ref($class);
    return _dist_share_inc();
}

sub dlpack_header {
    my ($class) = @_;
    die 'PDL::ML::NDArray::Dev->dlpack_header requires class invocant'
        unless defined $class && !ref($class);
    return File::Spec->catfile($class->include_dir, 'dlpack', 'dlpack.h');
}

sub cflags {
    my ($class) = @_;
    die 'PDL::ML::NDArray::Dev->cflags requires class invocant'
        unless defined $class && !ref($class);
    return '-I' . $class->include_dir;
}

1;

__END__

=head1 NAME

PDL::ML::NDArray::Dev - Build helper for DLPack C/XS integration (temporary)

=head1 SYNOPSIS

    use PDL::ML::NDArray::Dev;
    my $inc = PDL::ML::NDArray::Dev->include_dir;
    my $hdr = PDL::ML::NDArray::Dev->dlpack_header;
    my $cf  = PDL::ML::NDArray::Dev->cflags;

=head1 DESCRIPTION

Temporary C<PDL::Core::Dev>-style helper providing the bundled C<dlpack.h>
header path for XS modules (such as L<PDL::ML::Engine::LibTorch>,
L<PDL::ML::Engine::ONNX>, and L<PDL::ML::Engine::TensorRT>). Expected to be
absorbed into core L<PDL>.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE

Same terms as Perl itself.

=cut
