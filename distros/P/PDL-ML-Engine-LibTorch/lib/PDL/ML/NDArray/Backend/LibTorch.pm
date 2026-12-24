package PDL::ML::NDArray::Backend::LibTorch;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::ML::Engine::LibTorch ();
use PDL::ML::Engine::LibTorch::Tensor ();

our $VERSION = '0.017';

sub name         { 'libtorch' }
sub is_available { return 1 }

sub supports_device {
    my ($class, $device) = @_;
    return 1 if !defined $device || $device eq 'cpu';
    return $device =~ /^(?:cuda(?::\d+)?|mps|rocm(?::\d+)?)$/ ? 1 : 0;
}

sub from_pdl {
    my ($class, $pdl, %opts) = @_;
    return PDL::ML::Engine::LibTorch::Tensor->from_pdl(
        $pdl,
        device        => $opts{device} // 'cpu',
        requires_grad => $opts{requires_grad} ? 1 : 0,
    );
}

sub to_pdl   { my ($class, $h) = @_; return $h->to_pdl }
sub shape    { my ($class, $h) = @_; return $h->shape }
sub dtype    { my ($class, $h) = @_; return $h->dtype }
sub nelem    { my ($class, $h) = @_; return $h->nelem }
sub data_ptr { my ($class, $h) = @_; return $h->data_ptr }
sub clone    { my ($class, $h) = @_; return $h->detach }

1;

__END__

=head1 NAME

PDL::ML::NDArray::Backend::LibTorch - LibTorch backend adapter for PDL::ML::NDArray

=head1 DESCRIPTION

Registers the C<libtorch> backend slot for L<PDL::ML::NDArray>, delegating
ndarray storage and device placement to L<PDL::ML::Engine::LibTorch::Tensor>.
Requires C<LibTorch E<gt>= 2.1> for C<fp8_e4m3>.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE

Same terms as Perl itself.

=cut
