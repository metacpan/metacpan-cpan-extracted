package Net::SSH::Perl::Key::Certificate;
use strict;
use warnings;

use Carp qw( croak );
use Crypt::Misc qw( encode_b64 );
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Key;

use base qw( Net::SSH::Perl::Key );

use constant USER_CERT => 1;    # SSH2_CERT_TYPE_USER
use constant HOST_CERT => 2;    # SSH2_CERT_TYPE_HOST

my $SUFFIX = '-cert-v01@openssh.com';

# The plain key types that a certificate can have, and how many strings
# hold the public parts of each. They come after the nonce, in the same
# order as in the plain key's blob.
my %PUBLIC_FIELDS = (
    'ssh-rsa'             => 2,    # e, n
    'ssh-ed25519'         => 1,    # the public key
    'ecdsa-sha2-nistp256' => 2,    # the curve, the point
    'ecdsa-sha2-nistp384' => 2,
    'ecdsa-sha2-nistp521' => 2,
    );

sub init {
    my $cert = shift;
    my($blob, $datafellows, $sig_algs) = @_;
    croak __PACKAGE__, "->init: needs the certificate's blob"
        unless defined $blob && length $blob;

    my $read = _reader($blob);
    my $type = $read->('str');
    my($plain_type) = $type =~ /\A(.+)\Q$SUFFIX\E\z/s;
    croak __PACKAGE__, "->init: cannot handle type '$type'"
        unless $plain_type && $PUBLIC_FIELDS{$plain_type};

    $read->('str');    # the nonce
    my @public = map { $read->('str') } 1 .. $PUBLIC_FIELDS{$plain_type};
    $cert->{serial}       = $read->('int64');
    $cert->{cert_type}    = $read->('int32');
    $cert->{key_id}       = $read->('str');
    my $principals        = $read->('str');
    $cert->{valid_after}  = $read->('int64');
    $cert->{valid_before} = $read->('int64');
    $read->('str') for 1 .. 3;    # critical options, extensions, reserved
    $cert->{signature_key} = $read->('str');
    $read->('str');               # the CA's signature, which the server checks
    croak __PACKAGE__, "->init: extra data after the certificate"
        if $read->('left');

    my $read_principal = _reader($principals);
    my @principals;
    push @principals, $read_principal->('str') while $read_principal->('left');
    $cert->{principals} = \@principals;

    my $plain = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
    $plain->put_str($_) for $plain_type, @public;
    $cert->{key} = Net::SSH::Perl::Key->new_from_blob( $plain->bytes,
        $datafellows, _plain_algs($sig_algs) )
        or croak __PACKAGE__, "->init: cannot make a key of type '$plain_type'";

    $cert->{type} = $type;
    $cert->{blob} = $blob;
    $cert;
}

# Read the parts of a blob, and die if it's too short
sub _reader {
    my($blob) = @_;
    my $offset = 0;
    sub {
        my($what) = @_;
        return length($blob) - $offset if $what eq 'left';

        my $size = $what eq 'int64' ? 8 : 4;
        croak __PACKAGE__, ": the certificate is truncated"
            if $offset + $size > length $blob;
        my $bytes = substr $blob, $offset, $size;
        $offset += $size;

        return unpack 'N', $bytes if $what eq 'int32';
        if ($what eq 'int64') {
            my($high, $low) = unpack 'NN', $bytes;
            return $high * 4294967296 + $low;
        }

        my $length = unpack 'N', $bytes;
        croak __PACKAGE__, ": the certificate is truncated"
            if $offset + $length > length $blob;
        my $string = substr $blob, $offset, $length;
        $offset += $length;
        $string;
    };
}

# The server might list the certificate algorithms in server-sig-algs,
# instead of the plain ones. The plain key only knows the plain names.
sub _plain_algs {
    my($algs) = @_;
    return $algs unless defined $algs;
    join ',', map { ( my $alg = $_ ) =~ s/\Q$SUFFIX\E\z//s; $alg } split /,/s, $algs;
}

sub key {
    my $cert = shift;
    $cert->{key} = shift if @_;
    $cert->{key};
}

sub key_id        { $_[0]->{key_id} }
sub principals    { @{ $_[0]->{principals} } }
sub serial        { $_[0]->{serial} }
sub cert_type     { $_[0]->{cert_type} }
sub signature_key { $_[0]->{signature_key} }
sub valid_after   { $_[0]->{valid_after} }
sub valid_before  { $_[0]->{valid_before} }

sub is_valid {
    my($cert, $time) = @_;
    $time = time unless defined $time;
    $time >= $cert->valid_after && $time < $cert->valid_before;
}

# An RSA key can sign with SHA-1, SHA-256 or SHA-512, and the name of
# the certificate's algorithm follows that. The blob keeps its type.
sub ssh_name { $_[0]->{key}->ssh_name . $SUFFIX }

sub as_blob { $_[0]->{blob} }

# Like ssh-keygen, use the fingerprint of the key in the certificate
sub fingerprint_raw { $_[0]->{key}->as_blob }

sub size { my $key = $_[0]->{key}; eval { $key->size } }

sub sign   { my $cert = shift; $cert->{key}->sign(@_) }
sub verify { my $cert = shift; $cert->{key}->verify(@_) }

sub equal {
    my($cert, $other) = @_;
    return unless ref $other && $other->isa(__PACKAGE__);
    $cert->as_blob eq $other->as_blob;
}

sub dump_public {
    my $cert = shift;
    join ' ', grep { defined } $cert->{type}, encode_b64( $cert->as_blob ),
        $cert->comment;
}

sub keygen       { croak __PACKAGE__, " can't generate a certificate" }
sub read_private { croak __PACKAGE__, " doesn't have a private key file" }

1;
__END__

=head1 NAME

Net::SSH::Perl::Key::Certificate - an OpenSSH certificate for a user's key

=head1 DEPRECATED

B<This module is part of Net::SSH::Perl, which is deprecated.> Use
L<Net::OpenSSH> instead.

=head1 SYNOPSIS

    use Net::SSH::Perl::Key;
    my $cert = Net::SSH::Perl::Key->new_identity_from_blob(
        $blob, undef, $server_sig_algs );
    print $cert->key_id, "\n";

=head1 DESCRIPTION

I<Net::SSH::Perl::Key::Certificate> is an OpenSSH certificate, which a
certificate authority made by signing a user's public key. The server
trusts the authority, so it accepts the key without an entry in
F<authorized_keys>. See the CERTIFICATES section of L<ssh-keygen(1)>.

This module can log in with a certificate in B<ssh-agent>, or from a
file such as F<id_ed25519-cert.pub> next to a key file. It sends the
certificate instead of the public key, and signs with the key in the
certificate, as it does for a plain key. The client doesn't check the
certificate. That's the server's job.

These are the types of certificates it supports:

=over 4

=item * C<ssh-ed25519-cert-v01@openssh.com>

=item * C<ecdsa-sha2-nistp256-cert-v01@openssh.com>,
C<ecdsa-sha2-nistp384-cert-v01@openssh.com> and
C<ecdsa-sha2-nistp521-cert-v01@openssh.com>

=item * C<ssh-rsa-cert-v01@openssh.com>, which signs as
C<rsa-sha2-512-cert-v01@openssh.com> or
C<rsa-sha2-256-cert-v01@openssh.com> if the server supports it

=back

It doesn't support DSA certificates, since OpenSSH no longer has DSA,
or certificates for security keys (C<sk-*>). It skips those.

=head1 USAGE

Make a certificate with the I<new_identity_from_blob> or
I<read_certificate> methods in L<Net::SSH::Perl::Key>. It returns a I<Net::SSH::Perl::Key::Certificate>
for a user certificate. Then you can use the methods in
L<Net::SSH::Perl::Key>, as well as these:

=head2 $cert->key([ $key ])

The plain key in the certificate. I<sign>, I<verify>, I<size> and
I<fingerprint> use this key. It only has the public parts, so to sign
with it, give it the private key for the same key, such as one from
I<read_private_pem>.

=head2 $cert->key_id

The key ID that the certificate authority gave the certificate.

=head2 $cert->principals

The list of user names that the certificate is for. An empty list means
any user.

=head2 $cert->serial

The serial number.

=head2 $cert->cert_type

C<1> for a user certificate, or C<2> for a host certificate.

=head2 $cert->signature_key

The blob of the certificate authority's public key.

=head2 $cert->valid_after, $cert->valid_before

The times, in seconds since the epoch, when the certificate is valid. A
certificate that's always valid has C<0> and C<2**64 - 1>.

=head2 $cert->is_valid([ $time ])

True if the certificate is valid at I<$time>, or now if you don't give
one.

=head2 $cert->ssh_name

The name of the algorithm to use with the certificate. For an RSA key,
it depends on what the server supports.

=head2 $cert->as_blob

The certificate, as the agent and the server know it.

=head1 AUTHOR & COPYRIGHTS

Please see the Net::SSH::Perl manpage for author, copyright,
and license information.

=cut
