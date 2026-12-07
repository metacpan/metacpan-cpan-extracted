package PXDE::X11::IPC;
use v5.36;
use parent 'Linux::Event::IO::Sock::Stream';
use Linux::Event::Framer 'LengthPrefix',
    bytes => 4, endian => 'big', max_frame => 8 * 1024 * 1024;
use JSON::PP ();
my $json = JSON::PP->new->utf8->max_depth(32);

sub stream_tuning ($class) {
    return (max_buffer => 9 * 1024 * 1024, max_pending_bytes => 16 * 1024 * 1024);
}
sub send_message ($self, $message) {
    return $self->send($json->encode($message));
}
sub decode_message ($class, $bytes) {
    my $message = $json->decode($bytes);
    die "Invalid IPC message\n" unless ref($message) eq 'HASH';
    return $message;
}
1;
