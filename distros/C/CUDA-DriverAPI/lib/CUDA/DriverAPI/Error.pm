package CUDA::DriverAPI::Error;
use v5.40;
use Carp ();

our $VERSION = "v0.1.0";

use overload
    '""'     => sub ($self, @) { return $self->{message} . $self->{location} },
    bool     => sub { return true },
    fallback => true;

# Called by the XS when a driver or NVRTC call fails.
sub _throw ($kind, $call, $code, $name, $description, $log) {
    my $message = "$kind error at $call: $name ($code)";
    $message .= ": $description"       if defined $description;
    $message .= "\n$log" =~ s/\n*\z//r if defined $log && length $log;

    die bless {
        kind        => $kind,
        call        => $call,
        code        => $code,
        name        => $name,
        description => $description,
        log         => $log,
        message     => $message,
        location    => Carp::shortmess(''),
        },
        __PACKAGE__;
}

sub kind        ($self) { return $self->{kind} }
sub call        ($self) { return $self->{call} }
sub code        ($self) { return $self->{code} }
sub name        ($self) { return $self->{name} }
sub description ($self) { return $self->{description} }
sub log         ($self) { return $self->{log} }
sub message     ($self) { return $self->{message} }

1;

__END__

=encoding utf-8

=for stopwords NVRTC CUresult nvrtcResult

=head1 NAME

CUDA::DriverAPI::Error - Exception thrown when a CUDA driver or NVRTC call fails

=head1 SYNOPSIS

    use v5.40;

    try {
        $buffer->read;
    }
    catch ($e) {
        die $e unless ref $e && $e->isa('CUDA::DriverAPI::Error');
        warn "out of memory\n" if $e->name eq 'CUDA_ERROR_OUT_OF_MEMORY';
        warn $e->message, "\n";
    }

=head1 DESCRIPTION

Every method of L<CUDA::DriverAPI> dies with an object of this class when the
driver or NVRTC reports an error. The object stringifies to the message
followed by the caller's file and line, like C<croak>:

    CUDA error at LibraryGetKernel: CUDA_ERROR_NOT_FOUND (500): named symbol not found at script.pl line 12.

Invalid arguments are reported with plain C<croak> messages before any driver
call is made, and so is a driver that cannot be loaded (see INSTALLATION in
L<CUDA::DriverAPI>).

=head1 METHODS

=over 4

=item C<< $e->kind >>

C<CUDA> for a driver error, C<NVRTC> for a compiler error.

=item C<< $e->call >>

The failing call without its C<cu> or C<nvrtc> prefix, e.g. C<LaunchKernel>.

=item C<< $e->code >>

The numeric C<CUresult> or C<nvrtcResult>.

=item C<< $e->name >>

The error name, e.g. C<CUDA_ERROR_OUT_OF_MEMORY> or
C<NVRTC_ERROR_COMPILATION>.

=item C<< $e->description >>

The driver's description of the error, or C<undef> for NVRTC errors and when
the driver cannot describe the code (then C<name> is C<CUresult>).

=item C<< $e->log >>

The compiler or linker log of a failed C<compile> or C<link_code>, or
C<undef>.

=item C<< $e->message >>

The message without the file and line.

=back

=cut
