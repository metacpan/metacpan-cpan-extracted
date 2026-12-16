package Crypt::OpenPGP::KeyServer;
use strict;
use warnings;

our $VERSION = '1.24'; # VERSION

use Crypt::OpenPGP;
use Crypt::OpenPGP::KeyRing;
use LWP::UserAgent;
use URI::Escape;

use parent qw( Crypt::OpenPGP::ErrorHandler );

sub new {
    my $class = shift;
    my $server = bless { }, $class;
    $server->init(@_)
        or return $class->error($server->errstr);
    $server;
}

sub init {
    my $server = shift;
    my %param = @_;
    $server->{keyserver} = $param{Server}
        or return $server->error("Need a keyserver ('Server')");
    $server->{keyserver} = 'http://' . $server->{keyserver} . ':11371' .
                           '/pks/lookup';
    $server->{include_revoked} = $param{IncludeRevoked} || 0;
    $server;
}

sub find_keyblock_by_uid {
    my $server = shift;
    my($address) = @_;
    my $ua = LWP::UserAgent->new;
    $ua->agent('Crypt::OpenPGP/' . (Crypt::OpenPGP->VERSION || 'dev'));
    my $url = $server->{keyserver} . '?op=index&search=' .
              uri_escape($address);
    my $req = HTTP::Request->new(GET => $url);
    my $res = $ua->request($req);
    return $server->error("HTTP error: " . $res->status_line)
        unless $res->is_success;
    my $page = $res->content;
    my @kb;
    while ($page =~ m!(pub.*?&gt;)!gs) {
        my $line = $1;
        next if index($line, "*** KEY REVOKED ***") != -1 &&
                !$server->{include_revoked};
        ## An index entry names its key in the link to it, both as the
        ## search term in the href and as the link text. SKS puts the
        ## 64-bit key ID in the href and the 32-bit one in the text;
        ## Hockeypuck puts the fingerprint in the href and the 64-bit key
        ## ID in the text. Use the 64-bit key ID. A 32-bit key ID alone is
        ## trivially collidable: skip it.
        my @ids = ( $line =~ m!search=(?:0x)?([0-9A-Fa-f]+)!g,
                    $line =~ m!<a[^>]*>(?:0x)?([0-9A-Fa-f]+)</a>!g );
        my($long) = grep { length($_) == 16 } @ids or next;
        my $kb = $server->find_keyblock_by_keyid(pack 'H*', $long);
        push @kb, $kb if $kb;
    }
    @kb;
}

sub find_keyblock_by_keyid {
    my $server = shift;
    my($key_id) = @_;
    return $server->error("KeyID must be 8 bytes")
        unless defined $key_id && length($key_id) == 8;
    my $hex_id = unpack 'H*', $key_id;
    my $ua = LWP::UserAgent->new;
    $ua->agent('Crypt::OpenPGP/' . (Crypt::OpenPGP->VERSION || 'dev'));
    my $url = $server->{keyserver} . '?op=get&search=0x' . $hex_id;
    my $req = HTTP::Request->new(GET => $url);
    my $res = $ua->request($req);
    return $server->error("HTTP error: " . $res->status_line)
        unless $res->is_success;
    my $page = $res->content;
    my($key) = $page =~ /(-----BEGIN PGP PUBLIC KEY BLOCK-----.*?-----END PGP PUBLIC KEY BLOCK-----)/s;
    return $server->error("No matching keys") unless $key;
    my $ring = Crypt::OpenPGP::KeyRing->new( Data => $key )
        or return $server->error(Crypt::OpenPGP::KeyRing->errstr);
    ## Do not trust the server to return the key that was asked for:
    ## only accept a keyblock that contains the requested key ID.
    my $kb = $ring->find_keyblock_by_keyid($key_id)
        or return $server->error(
            "Keyserver returned no key matching KeyID $hex_id");
    $kb;
}

1;
__END__

=head1 NAME

Crypt::OpenPGP::KeyServer - Interface to HKP keyservers

=head1 SYNOPSIS

    use Crypt::OpenPGP::KeyServer;

    my $key_id = '...';
    my $server = Crypt::OpenPGP::KeyServer->new(
        Server => 'keyserver.ubuntu.com'
    );
    my $kb = $server->find_keyblock_by_keyid($key_id);
    print $kb->primary_uid, "\n";
    my $cert = $kb->key;

    my @kbs = $server->find_keyblock_by_uid( 'foo@bar.com' );

=head1 DESCRIPTION

I<Crypt::OpenPGP::KeyServer> is an interface to HKP keyservers; it provides
lookup by UID and by key ID. At the moment only HKP keyservers are
supported; future releases will likely support the NAI LDAP servers and
the email keyservers.

=head1 USAGE

=head2 Crypt::OpenPGP::KeyServer->new( %arg )

Constructs a new I<Crypt::OpenPGP::KeyServer> object and returns that
object.

I<%arg> can contain:

=over 4

=item * Server

The hostname of the HKP keyserver. This is a required argument. There are a
number of keyservers including:

    keyserver.ubuntu.com
    keys.openpgp.org

=item * IncludeRevoked

By default, revoked keys will be skipped when calling I<find_keyblock_by_uid>.
If you set I<IncludeRevoked> to C<1>, I<find_keyblock_by_keyid> will include
any revoked keys in the list of keys returned.

=back

=head2 $ring->find_keyblock_by_keyid($key_id)

Looks up the key ID I<$key_id> in the keyring I<$ring>. For consistency
with the I<Crypt::OpenPGP::KeyRing::find_keyblock_by_keyid> interface,
I<$key_id> should be an 8-octet string--it should B<not> be a string of
hexadecimal digits. If you have the (16-digit) hex key ID, use I<pack>
to convert it to an octet string:

    pack 'H*', $hex_key_id

Short 4-octet key IDs are not accepted, because they are trivial to
collide. The full key ID is sent to the keyserver, and the response is
only accepted if it contains a key (master key or subkey) with exactly
the requested key ID; anything else the server returns is discarded.

Returns false on failure; the reason is available from
I<< $server->errstr >>.

=head2 $ring->find_keyblock_by_uid($uid)

Given a string I<$uid>, searches the keyserver for all keyblocks matching
the user ID I<$uid>, including partial matches. Returns all of the matching
keyblocks, the empty list on failure.

Each key in the index is fetched by the 64-bit key ID given in its
entry, and the key that comes back is checked against it as in
I<find_keyblock_by_keyid>. An entry that gives only a short (8 hex
digit) key ID is skipped.

=head1 AUTHOR & COPYRIGHTS

Please see the Crypt::OpenPGP manpage for author, copyright, and
license information.

=cut
