package PXDE::Service::IPC;
use v5.36;
use Linux::Event 0.120;
use parent 'Linux::Event::IO::Sock::Stream';
use Linux::Event::Framer 'U32BE', max_frame => 2 * 1024 * 1024;
use PXDE::Service::Protocol qw(encode_message decode_message MAX_FRAME);

sub stream_tuning ($class) {
    return (max_buffer => MAX_FRAME + 65536,
        high_watermark => 3 * 1024 * 1024,
        low_watermark => 512 * 1024,
        max_pending_bytes => 4 * 1024 * 1024,
        write_timeout => 10);
}

sub send_message ($self, $m) { $self->send(encode_message($m)) }

1;
__END__

=head1 NAME

PXDE::Service::IPC - Framed Linux::Event socket stream

=head1 DESCRIPTION

Internal stream class for the service. Linux::Event reads and writes
length-prefixed messages. Output queues are bounded. A stalled writer
times out after ten seconds. See L<PXDE::Service::Protocol>.

=cut
