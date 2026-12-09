package Crypt::OpenPGP::KeyBlock;
use strict;
use warnings;

our $VERSION = '1.23'; # VERSION

use Crypt::OpenPGP::PacketFactory;
use Scalar::Util qw( refaddr );

sub primary_uid {
    my $kb = shift;
    my($uid) = $kb->valid_uids;
    $uid ? $uid->id : undef;
}

## The user IDs that the primary key has certified as its own.
sub valid_uids {
    my $kb = shift;
    grep { $kb->is_valid_uid($_) }
        @{ $kb->get('Crypt::OpenPGP::UserID') || [] };
}

## A user ID packet is a string, and anyone who can change a keyring or
## a key server's answer can put one into a key block. What makes it the
## key's own is a certification signature (type 0x10 to 0x13) made by
## the primary key over the key and the user ID, so a user ID is only
## used if it is followed by one that verifies. Otherwise a genuine
## signature could be reported as made by whoever the attacker named.
sub is_valid_uid {
    my $kb = shift;
    my($uid) = @_;
    my $primary = $kb->key or return 0;
    return 0 if $primary->is_subkey;
    return 0 unless ref($uid) eq 'Crypt::OpenPGP::UserID';
    $kb->_is_signed_by_primary($primary, $uid, 0x10, 0x11, 0x12, 0x13);
}

sub key { $_[0]->get('Crypt::OpenPGP::Certificate')->[0] }

sub subkey {
    my $kb = shift;
    my( undef, @subkeys ) = $kb->valid_keys;
    $subkeys[0];
}

sub encrypting_key {
    my $kb = shift;
    for my $key ($kb->valid_keys) {
        return $key if $key->can_encrypt;
    }
    return;
}

sub signing_key {
    my $kb = shift;
    for my $key ($kb->valid_keys) {
        return $key if $key->can_sign;
    }
    return;
}

sub key_by_id {
    my $kb = shift;
    $kb->_first_valid( $kb->{keys_by_id}{ $_[0] } );
}

sub _first_valid {
    my $kb = shift;
    my($certs) = @_;
    for my $cert (@{ $certs || [] }) {
        return $cert if $kb->is_valid_key($cert);
    }
    undef;
}

## The keys in this key block that belong to it: the primary key, and
## each subkey that the primary key has bound to itself.
sub valid_keys {
    my $kb = shift;
    grep { $kb->is_valid_key($_) }
        @{ $kb->get('Crypt::OpenPGP::Certificate') || [] };
}

## A key block is read from a keyring file or a key server, and anyone
## who can change that data can add a subkey packet of their own to it.
## What ties a subkey to the primary key is a subkey binding signature
## (type 0x18) made by the primary key over both keys, so a subkey is
## only used if it is followed by one that verifies.
sub is_valid_key {
    my $kb = shift;
    my($cert) = @_;
    my $primary = $kb->key or return 0;
    return 0 if $primary->is_subkey;
    return 1 if refaddr($cert) == refaddr($primary);
    return 0 unless $cert->is_subkey;
    $kb->_is_signed_by_primary($primary, $cert, 0x18);
}

## True if one of the signatures that follow $subject (a subkey or a
## user ID) in the key block is of one of @types and verifies against
## the primary key, over the primary key and $subject. The result is
## kept, and forgotten when another signature is added for $subject.
sub _is_signed_by_primary {
    my $kb = shift;
    my($primary, $subject, @types) = @_;
    my $id = refaddr($subject);
    return $kb->{verified}{$id} if exists $kb->{verified}{$id};
    my %type = map { $_ => 1 } @types;
    my $ok = 0;
    for my $sig (@{ $kb->{sigs_over}{$id} || [] }) {
        next unless defined $sig->{type} && $type{ $sig->{type} };
        ## Invalid by RFC 9580, section 5.2.3.7, whatever the key says.
        next if $sig->unknown_critical_subpackets;
        $ok = eval {
            my $dgst = $sig->hash_data($primary, $subject) or return 0;
            return 0 unless substr($dgst, 0, 2) eq $sig->{chk};
            $primary->key->public_key->verify($sig, $dgst) ? 1 : 0;
        } || 0;
        last if $ok;
    }
    $kb->{verified}{$id} = $ok;
}

sub new {
    my $class = shift;
    my $kb = bless { }, $class;
    $kb->init(@_);
}

sub init {
    my $kb = shift;
    $kb->{pkt} = { };
    $kb->{order} = [ ];
    $kb->{keys_by_id}          = { };
    $kb->{sigs_over}           = { };
    $kb->{verified}            = { };
    $kb;
}

sub add {
    my $kb = shift;
    my($pkt) = @_;
    push @{ $kb->{pkt}->{ ref($pkt) } }, $pkt;
    push @{ $kb->{order} }, $pkt;
    if (ref($pkt) eq 'Crypt::OpenPGP::Certificate') {
        push @{ $kb->{keys_by_id}{ $pkt->key_id } }, $pkt;
        ## The signatures that follow a subkey are the ones made over it;
        ## those after the primary key are not over any one subject here.
        $kb->{subject} = $pkt->is_subkey ? $pkt : undef;
    }
    elsif (ref($pkt) eq 'Crypt::OpenPGP::UserID') {
        $kb->{subject} = $pkt;
    }
    elsif (ref($pkt) eq 'Crypt::OpenPGP::UserAttribute') {
        $kb->{subject} = undef;
    }
    elsif (ref($pkt) eq 'Crypt::OpenPGP::Signature') {
        if (my $subject = $kb->{subject}) {
            push @{ $kb->{sigs_over}{ refaddr($subject) } }, $pkt;
            delete $kb->{verified}{ refaddr($subject) };
        }
    }
}

sub get { $_[0]->{pkt}->{ $_[1] } }

sub save {
    my $kb = shift;
    Crypt::OpenPGP::PacketFactory->save( @{ $kb->{order} } );
}

sub save_armoured {
    my $kb = shift;
    require Crypt::OpenPGP::Armour;
    Crypt::OpenPGP::Armour->armour(
                Data => $kb->save,
                Object => 'PUBLIC KEY BLOCK'
        );
}

1;
__END__

=head1 NAME

Crypt::OpenPGP::KeyBlock - Key block object

=head1 SYNOPSIS

    use Crypt::OpenPGP::KeyBlock;

    my $packet = Crypt::OpenPGP::UserID->new( Identity => 'foo' );
    my $kb = Crypt::OpenPGP::KeyBlock->new;
    $kb->add($packet);

    my $serialized = $kb->save;

=head1 DESCRIPTION

I<Crypt::OpenPGP::KeyBlock> represents a single keyblock in a keyring.
A key block is essentially just a set of associated keys containing
exactly one master key, zero or more subkeys, some user ID packets, some
signatures, etc. The key is that there is only one master key
associated with each keyblock.

=head1 USAGE

=head2 Crypt::OpenPGP::KeyBlock->new

Constructs a new key block object and returns that object.

=head2 $kb->valid_keys

Returns the keys (I<Crypt::OpenPGP::Certificate> objects) that belong to
this key block: the master key, followed by each subkey that the master
key has bound to itself.

A key block is read from a keyring file or from a key server, and
anyone able to change that data can add a subkey packet of their own to
it. What ties a subkey to the master key is a subkey binding signature
made by the master key, so a subkey is valid only if it is followed by
a subkey binding signature that verifies against the master key. A
subkey without one stays in the key block, and is written out again by
I<save>, but none of the methods below will return it.

Revocation and expiry of keys are not checked.


=head2 $kb->is_valid_key($cert)

Returns true if I<$cert>, a certificate in this key block, is one of
the keys returned by I<valid_keys>.

=head2 $kb->primary_uid

Returns the primary user ID of this key block as a string: the first
user ID that the master key has certified as its own (see
I<valid_uids>), or C<undef> if there is none.

=head2 $kb->valid_uids

Returns the user IDs (I<Crypt::OpenPGP::UserID> objects) that belong to
this key block: those that are followed by a certification signature
(type 0x10 to 0x13) made by the master key over the key and the user ID,
and that verifies.

A user ID packet is only a string, and anyone able to change a keyring
or a key server's answer can put one into a key block. Were it taken at
its word, a genuine signature could be reported as made by whoever that
string named. A user ID without a valid self-certification stays in the
key block, and is written out again by I<save>, but I<primary_uid> does
not return it.

Revocation of user IDs is not checked.

=head2 $kb->is_valid_uid($uid)

Returns true if I<$uid>, a user ID packet in this key block, is one of
those returned by I<valid_uids>.

=head2 $kb->encrypting_key

Returns the key that performs encryption in this key block. For example,
if a DSA key is the master key in a key block with an ElGamal subkey,
I<encrypting_key> returns the ElGamal subkey certificate, because DSA
keys do not perform encryption/decryption. Only valid keys (see
I<valid_keys>) are considered.

=head2 $kb->signing_key

Returns the key that performs signing in this key block. For example,
if a DSA key is the master key in a key block with an ElGamal subkey,
I<encrypting_key> returns the DSA master key certificate, because DSA
supports signing/verification. Only valid keys (see I<valid_keys>) are
considered.

=head2 $kb->subkey

Returns the first valid subkey in this key block, or C<undef> if there
is none.

=head2 $kb->key_by_id($key_id)

Returns the certificate (a I<Crypt::OpenPGP::Certificate> object) in
this key block--master key or subkey--whose key ID is exactly
I<$key_id>, or C<undef> if there is none. I<$key_id> should be the
8-octet binary key ID, I<not> a string of hexadecimal digits.

Short 4-octet key IDs are no longer matched, because they are trivial
to collide. A subkey that is not valid (see I<valid_keys>) is not
returned.

=head2 $kb->add($packet)

Adds the packet I<$packet> to the key block. If the packet is a PGP
certificate (a I<Crypt::OpenPGP::Certificate> object), the certificate
is also added to the internal key-management mechanism.

=head2 $kb->save

Serializes each of the packets contained in the I<KeyBlock> object,
in order, and returns the serialized data. This output can then be
fed to I<Crypt::OpenPGP::Armour> for ASCII-armouring, for example,
or can be written out to a keyring file.

=head2 $kb->save_armoured

Saves an armoured version of the keyblock (this is useful for exporting
public keys).

=head1 AUTHOR & COPYRIGHTS

Please see the Crypt::OpenPGP manpage for author, copyright, and
license information.

=cut
