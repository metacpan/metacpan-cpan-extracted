package Crypt::OpenPGP::Message;
use strict;
use warnings;

our $VERSION = '1.22'; # VERSION

use Crypt::OpenPGP::Buffer;
use Crypt::OpenPGP::PacketFactory;
use parent qw( Crypt::OpenPGP::ErrorHandler );

## Upper bound on the number of packets in a message; 0 disables it.
## A message is a handful of packets, plus one for each recipient. Without
## a limit, a small compressed packet can hold millions of tiny packets,
## each of which takes far more time and memory to read than it is long.
our $MAX_PACKETS = 10_000;

sub new {
    my $class = shift;
    my $msg = bless { }, $class;
    $msg->init(@_);
}

sub init {
    my $msg = shift;
    my %param = @_;
    $msg->{is_packet_stream} = delete $param{IsPacketStream};
    $msg->{pieces} = [];
    $msg->{_data} = $param{Data} || '';
    if (!$msg->{_data} && (my $file = $param{Filename})) {
        open ( my $fh, "<", $file ) or
            return (ref $msg)->error("Can't open message $file: $!");
        binmode $fh;
        { local $/; $msg->{_data} = <$fh> }
        close $fh;
    }
    $msg->read or return;
    $msg;
}

sub read {
    my $msg = shift;
    my $data = $msg->{_data} or
        return $msg->error("Message contains no data");
    ## Binary packets start with an octet that has its high bit set and
    ## names a packet type, which ASCII armour and cleartext never do. Do
    ## not go looking for armour inside binary data: text that sits inside
    ## a packet, such as an armoured message someone else signed, is
    ## content and must not be read in place of the packets around it.
    ## An octet with the high bit set that names no known packet type is
    ## taken to be text, a UTF-8 byte order mark for one. GnuPG draws the
    ## line in the same place.
    my $ctb = ord $data;
    if ($ctb & 0x80) {
        my $type = $ctb & 0x40 ? $ctb & 0x3f : ($ctb >> 2) & 0xf;
        $msg->{is_packet_stream} = 1
            if $Crypt::OpenPGP::PacketFactory::PACKET_TYPES{$type};
    }
    my $pt;
    if (!$msg->{is_packet_stream} &&
        $data =~ /^(?:\xEF\xBB\xBF)?-----BEGIN PGP SIGNED MESSAGE-----[ \t]*\r?\n/mg) {
        require Crypt::OpenPGP::Armour;
        require Crypt::OpenPGP::Util;
        require Crypt::OpenPGP::Plaintext;
        ## A clear-signed message is read line by line: its headers, the
        ## signed text, and the armoured signature. Everything between
        ## the first line and the end of the signature has to be one of
        ## those, as anything else there would be shown to the reader
        ## along with the signed text without being signed.
        my $bad = sub { (ref $msg)->error("Malformed clear-signed message") };

        ## Headers, up to an empty line. Only Hash headers are allowed.
        while (1) {
            $data =~ /\G([^\r\n]*)\r?\n/gc or return $bad->();
            my $line = $1;
            last if $line eq '';
            return (ref $msg)->error("Clear-signed message has an invalid " .
                               "header; only Hash headers are allowed")
                unless $line =~ /^Hash:[ \t]*[A-Za-z0-9-]+(?:[ \t]*,[ \t]*[A-Za-z0-9-]+)*[ \t]*$/;
        }

        ## The signed text runs up to the line that starts the signature.
        ## That has to be a whole line: in the text, every line that
        ## starts with a dash is escaped with a dash and a space.
        my $start = pos $data;
        $data =~ /^-----BEGIN PGP SIGNATURE-----[ \t]*\r?\n/mg
            or return $bad->();
        my $text = substr $data, $start, $-[0] - $start;
        my $sig_start = $-[0];
        return (ref $msg)->error("Clear-signed message has a line that " .
                           "starts with a dash and is not dash-escaped")
            if $text =~ /^-(?! )/m;

        ## The signature: armour headers, an empty line, base64 data and
        ## the line that ends it.
        my $in_headers = 1;
        my $sig_end;
        while ($data =~ /\G([^\r\n]*)(?:\r?\n|\z)/gc) {
            my $line = $1;
            if ($line =~ /^-----END PGP SIGNATURE-----[ \t]*$/) {
                $sig_end = pos $data;
                last;
            }
            if ($in_headers && $line =~ /^[A-Za-z][A-Za-z0-9-]*: /) {
                next;
            }
            $in_headers = 0;
            return $bad->() unless $line =~ m{^[A-Za-z0-9+/=]*[ \t]*$};
            last if pos($data) >= length $data;
        }
        return $bad->() unless defined $sig_end;
        my $sig = substr $data, $sig_start, $sig_end - $sig_start;

        ## In clear-signed messages, the line ending before the signature
        ## is not considered part of the signed text.
        $text =~ s!\r?\n$!!;
        $pt = Crypt::OpenPGP::Plaintext->new(
                              Data => Crypt::OpenPGP::Util::dash_unescape($text),
                              Mode => 't',
                    );
        $pt->{is_cleartext} = 1;
        $data = $sig;
    }

    if (!$msg->{is_packet_stream} && $data =~ /^-----BEGIN PGP/m) {
        require Crypt::OpenPGP::Armour;
        my $rec = Crypt::OpenPGP::Armour->unarmour($data) or
            return $msg->error("Unarmour failed: " .
                Crypt::OpenPGP::Armour->errstr);
        $data = $rec->{Data};
    }
    my $buf = Crypt::OpenPGP::Buffer->new;
    $buf->append($data);
    $msg->restore($buf) or return;
    push @{ $msg->{pieces} }, $pt if $pt;
    1;
}

sub restore {
    my $msg = shift;
    my($buf) = @_;
    ## Count every packet read, also those of unknown types, which are
    ## skipped: they take time to read as well.
    my $max = $MAX_PACKETS;
    my %count = ( seen => 0, max => $max );
    while (my $packet = Crypt::OpenPGP::PacketFactory->parse(
                            $buf, undef, undef, $max ? \%count : undef )) {
        push @{ $msg->{pieces} }, $packet;
    }
    return (ref $msg)->error("Message has more than $max packets")
        if $max && $count{seen} > $max;
    1;
}

sub pieces { @{ $_[0]->{pieces} } }

1;
__END__

=head1 NAME

Crypt::OpenPGP::Message - Sequence of PGP packets

=head1 SYNOPSIS

    use Crypt::OpenPGP::Message;

    my $data; $data .= $_ while <STDIN>;
    my $msg = Crypt::OpenPGP::Message->new( Data => $data );
    my @pieces = $msg->pieces;

=head1 DESCRIPTION

I<Crypt::OpenPGP::Message> provides a container for a sequence of PGP
packets. It transparently handles ASCII-armoured messages, as well as
cleartext signatures.

=head1 USAGE

=head2 Crypt::OpenPGP::Message->new( %arg )

Constructs a new I<Crypt::OpenPGP::Message> object, presumably to be
filled with some data, where the data is a serialized stream of PGP
packets.

Reads the packets into in-memory packet objects.

Returns the new I<Message> object on success, C<undef> on failure.

I<%arg> can contain:

=over 4

=item * Data

A scalar string containing the serialized packets.

This argument is optional, but either this argument or I<Filename> must
be provided.

=item * Filename

The path to a file that contains a serialized stream of packets.

This argument is optional, but either this argument or I<Data> must be
provided.

=item * IsPacketStream

By default I<Crypt::OpenPGP::Message> will attempt to unarmour ASCII-armoured
text. Since the armoured text can actually appear anywhere in a string, as
long as it starts at the beginning of a line, this can cause problems when a
stream of packets happens to include armoured text. At those times you want
the packets to be treated as a stream, not as a string that happens to contain
armoured text.

In this case, set I<IsPacketStream> to a true value, and the ASCII armour
detection will be skipped.

Data that starts with the header of a packet of a known type is always
treated as a stream of packets, whether or not I<IsPacketStream> is set.
Data that starts with any other octet is taken to be text, and is searched
for armour. This is the same rule that GnuPG uses.

=back

The number of packets in a message is limited, because a small
compressed packet can hold millions of tiny packets, each of which takes
far more time and memory to read than it is long. I<new> fails with an
error for data that holds more than
I<$Crypt::OpenPGP::Message::MAX_PACKETS> packets (10,000 by default),
counting packets of unknown types, which are skipped. The higher-level
I<Crypt::OpenPGP> methods (I<decrypt>, I<verify> and I<handle>) read
their input, and decompressed and decrypted data, in this way. To change
the limit set the package variable; a value of C<0> disables it:

    local $Crypt::OpenPGP::Message::MAX_PACKETS = 100_000;

See also I<$Crypt::OpenPGP::Compressed::MAX_SIZE>, which limits the size
of decompressed data.

=head2 $msg->pieces

Returns an array containing packet objects. For example, if the packet
stream contains a public key packet, a user ID packet, and a signature
packet, the array will contain three objects: a
I<Crypt::OpenPGP::Certificate> object; a I<Crypt::OpenPGP::UserID>
object; and a I<Crypt::OpenPGP::Signature> object, in that order.

=head1 AUTHOR & COPYRIGHTS

Please see the Crypt::OpenPGP manpage for author, copyright, and
license information.

=cut
