package Monitoring::Sneck::DangerNoodle::RepoKeys;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English      qw(-no_match_vars);
use Digest::SHA  qw(sha1_hex sha256_hex);
use File::Slurp  qw(read_file);
use MIME::Base64 qw(decode_base64 encode_base64);

=head1 NAME

Monitoring::Sneck::DangerNoodle::RepoKeys - keys for repo jobs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The longest key taken, in bytes, the same as agents take.
our $MAX_KEY_LENGTH = 65536;

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::RepoKeys;

    my $key = Monitoring::Sneck::DangerNoodle::RepoKeys::load(
        url         => 'https://download.docker.com/linux/debian/gpg',
        fingerprint => '9DC8 5822 9FC7 DD38 854A  E2D8 8D81 803C 0EBF CD88',
    );

=head1 DESCRIPTION

Repo jobs carry the key a repo is checked with as text, so signing the
job signs the key itself, and agents never fetch anything. This reads
that key from a file or a URL when the job is made, checking it against
a fingerprint.

Two kinds of key are taken:

- pgp :: An OpenPGP public key, for apt, dnf, and zypper. Binary keys,
such as a C<.gpg> keyring of one key, are ASCII armored. The
fingerprint is the key's own, as C<gpg --show-keys> prints, for v4, v5,
and v6 keys.

- pem :: A PEM public key, for pkg and apk. The fingerprint is the
SHA256 of the file as fetched, as C<sha256> or C<sha256sum> prints, and
as pkg uses for its fingerprints.

Fingerprints may have spaces or colons, and any case.

=head1 FUNCTIONS

=head2 load

Reads a key and returns it as text. Dies saying why if it cannot be
read, is not a key, or does not match the fingerprint.

- file :: Path to read it from.

- url :: http or https URL to fetch it from. Needs C<fingerprint>.

- fingerprint :: The fingerprint it must have. Optional for a file.

    my $key = load( file => 'docker.asc' );

=cut

sub load {
	my (%opts) = @_;

	my $bytes;
	if ( defined( $opts{url} ) ) {
		die("a key URL needs a fingerprint to check it against\n") if !defined( $opts{fingerprint} );
		$bytes = fetch( $opts{url} );
	} elsif ( defined( $opts{file} ) ) {
		$bytes = read_file( $opts{file}, binmode => ':raw', err_mode => 'quiet' );
		if ( !defined($bytes) ) {
			die( 'could not read ' . $opts{file} . ': ' . $OS_ERROR . "\n" );
		}
		die( $opts{file} . " is too big to be a key\n" ) if length($bytes) > $MAX_KEY_LENGTH;
	} else {
		die("no key file or URL given\n");
	}

	my $key = to_text($bytes);
	if ( defined( $opts{fingerprint} ) ) {
		my $wanted = normalize_fingerprint( $opts{fingerprint} );
		my $got    = fingerprint( $key, $bytes );
		die( 'the key\'s fingerprint is ' . $got . ', not ' . $wanted . "\n" ) if $got ne $wanted;
	}

	return $key;
} ## end sub load

=head2 fetch

Fetches a URL, http or https, checking the TLS certificate, and returns
the body. Dies if it fails or is too big to be a key.

    my $bytes = fetch('https://download.docker.com/linux/debian/gpg');

=cut

sub fetch {
	my ($url) = @_;

	my $url_text = $url // '';
	if ( $url_text !~ m{\Ahttps?://\S+\z} ) {
		die( 'key URL "' . $url_text . "\" is not http or https\n" );
	}
	require HTTP::Tiny;
	my $response = HTTP::Tiny->new(
		verify_SSL => 1,
		timeout    => 30,
		max_size   => $MAX_KEY_LENGTH,
		agent      => 'dangernoodle/' . $VERSION,
	)->get($url);
	if ( !$response->{success} ) {
		# 599 is HTTP::Tiny's own error, such as a TLS failure, with why as the content.
		my $why = $response->{status} . ' ' . $response->{reason};
		if ( $response->{status} == 599 ) {
			$why = $response->{content};
		}
		$why =~ s/\s+\z//;
		die( 'could not fetch ' . $url . ': ' . $why . "\n" );
	}

	return $response->{content};
} ## end sub fetch

=head2 key_kind

Returns C<pgp> for a ASCII armored OpenPGP public key, C<pem> for a PEM
public key, or undef for anything else, including more than one key or
anything around it.

    key_kind($text);    # 'pgp'

=cut

sub key_kind {
	my ($text) = @_;

	if ( !defined($text) ) {
		return undef;
	}
	if ( ref($text) ) {
		return undef;
	}
	if ( length($text) > $MAX_KEY_LENGTH ) {
		return undef;
	}

	# One armored key, header and data lines, nothing but space around it.
	my $pgp_block = qr{
		\A\s*
		-----BEGIN\ PGP\ PUBLIC\ KEY\ BLOCK-----\n
		(?:[^\n-][^\n]*\n|\n)+
		-----END\ PGP\ PUBLIC\ KEY\ BLOCK-----
		\s*\z
	}x;
	if ( $text =~ $pgp_block ) {
		return 'pgp';
	}
	return 'pem' if $text =~ /\A\s*-----BEGIN PUBLIC KEY-----\n[A-Za-z0-9+\/=\n]+-----END PUBLIC KEY-----\s*\z/;

	return undef;
} ## end sub key_kind

=head2 to_text

Returns a key as text, armoring a binary OpenPGP key. Line endings are
made C<\n>. Dies if it is not a key.

    my $text = to_text($bytes);

=cut

sub to_text {
	my ($bytes) = @_;

	my $text = $bytes;
	$text =~ s/\r\n/\n/g;
	return $text if defined( key_kind($text) );

	# A binary OpenPGP packet starts with a byte with the high bit set.
	if ( !length($bytes) ) {
		die("not a OpenPGP or PEM public key\n");
	}
	my $first_byte = ord( substr( $bytes, 0, 1 ) );
	if ( ( $first_byte & 0x80 ) == 0 ) {
		die("not a OpenPGP or PEM public key\n");
	}
	_first_packet($bytes);

	my $text_key = armor($bytes);
	die("not a OpenPGP or PEM public key\n") if !defined( key_kind($text_key) );

	return $text_key;
} ## end sub to_text

=head2 armor

Returns a binary OpenPGP public key ASCII armored.

    my $text = armor($bytes);

=cut

sub armor {
	my ($bytes) = @_;

	my $crc = 0xB704CE;
	foreach my $byte ( unpack( 'C*', $bytes ) ) {
		$crc ^= $byte << 16;
		foreach ( 1 .. 8 ) {
			$crc <<= 1;
			$crc ^= 0x1864CFB if $crc & 0x1000000;
		}
	}
	$crc &= 0xFFFFFF;

	# The data, base64 in lines of 64 characters.
	my $body = encode_base64( $bytes, '' );
	$body =~ s/(.{1,64})/$1\n/g;

	# The checksum is the low three bytes of the CRC, base64 after a =.
	my $crc_bytes = pack( 'N', $crc );
	$crc_bytes = substr( $crc_bytes, 1 );
	my $checksum = '=' . encode_base64( $crc_bytes, '' ) . "\n";

	my $armored
		= "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\n" . $body . $checksum . "-----END PGP PUBLIC KEY BLOCK-----\n";

	return $armored;
} ## end sub armor

=head2 fingerprint

Returns the fingerprint of a key, in upper case hex without spaces.
Dies if it cannot be worked out.

- key :: The key as text.

- bytes :: For a PEM key, the bytes as fetched, before L</to_text>
changed its line endings, as a PEM fingerprint is of the file itself.
Only needed if not the same as the text.

    fingerprint($text);    # '9DC858229FC7DD38854AE2D88D81803C0EBFCD88'

=cut

sub fingerprint {
	my ( $key, $bytes ) = @_;

	my $kind = key_kind($key);
	if ( !defined($kind) ) {
		die("not a OpenPGP or PEM public key\n");
	}
	if ( $kind eq 'pem' ) {
		my $pem_bytes = $bytes // $key;
		return uc( sha256_hex($pem_bytes) );
	}

	my @packet  = _first_packet( dearmor($key) );
	my $version = $packet[0];
	my $body    = $packet[1];
	return uc( sha1_hex( "\x99" . pack( 'n', length($body) ) . $body ) ) if $version == 4;
	return uc( sha256_hex( "\x9A" . pack( 'N', length($body) ) . $body ) ) if $version == 5;
	return uc( sha256_hex( "\x9B" . pack( 'N', length($body) ) . $body ) ) if $version == 6;

	die( 'OpenPGP key version ' . $version . " is not known\n" );
} ## end sub fingerprint

=head2 dearmor

Returns the bytes of a ASCII armored OpenPGP key.

    my $bytes = dearmor($text);

=cut

sub dearmor {
	my ($text) = @_;

	my @lines = split( /\n/, $text );
	# Skip to past the BEGIN line.
	while ( defined( $lines[0] ) ) {
		last if $lines[0] =~ /\A-----BEGIN /;
		shift(@lines);
	}
	shift(@lines);

	# Header lines, then a blank line, then the data.
	while ( defined( $lines[0] ) ) {
		last if $lines[0] !~ /\S/;
		last if $lines[0] !~ /:/;
		shift(@lines);
	}
	my $data = '';
	foreach my $line (@lines) {
		last if $line =~ /\A(?:=|-----END )/;
		$data .= $line;
	}

	return decode_base64($data);
} ## end sub dearmor

=head2 normalize_fingerprint

Returns a fingerprint in upper case without spaces or colons.

    normalize_fingerprint('9dc8:5822 9fc7');    # '9DC858229FC7'

=cut

sub normalize_fingerprint {
	my ($fingerprint) = @_;

	my $normalized = $fingerprint // '';
	$normalized =~ s/[\s:]//g;

	return uc($normalized);
}

# _first_packet
#
# Reads the first OpenPGP packet, which must be a public key.
#
# Args...
#   - bytes :: The binary key.
#
# Returns a list of the key version and the packet body. Dies if the
# first packet is not a public key or is cut short.
#
# Example...
#   my ( $version, $body ) = _first_packet($bytes);    # ( 4, "\x04..." )
sub _first_packet {
	my ($bytes) = @_;

	my @header = unpack( 'C*', substr( $bytes, 0, 6 ) );
	if ( !defined( $header[0] ) ) {
		die("not a OpenPGP public key\n");
	}
	if ( !( $header[0] & 0x80 ) ) {
		die("not a OpenPGP public key\n");
	}
	my $tag;
	my $length;
	my $offset;
	if ( $header[0] & 0x40 ) {
		$tag = $header[0] & 0x3F;
		my $first = $header[1] // 0;
		if ( $first < 192 ) {
			$length = $first;
			$offset = 2;
		} elsif ( $first < 224 ) {
			$length = ( ( $first - 192 ) << 8 ) + ( $header[2] // 0 ) + 192;
			$offset = 3;
		} elsif ( $first == 255 ) {
			$length = unpack( 'N', substr( $bytes, 2, 4 ) );
			$offset = 6;
		} else {
			die("not a OpenPGP public key\n");
		}
	} else {
		$tag = ( $header[0] >> 2 ) & 0x0F;
		my $type = $header[0] & 0x03;
		die("not a OpenPGP public key\n") if $type == 3;
		# The length type says how many bytes the length takes, 1, 2, or 4,
		# read as a byte, a 16 bit, or a 32 bit big endian number.
		my @sizes     = ( 1,   2,   4 );
		my @templates = ( 'C', 'n', 'N' );
		my $size      = $sizes[$type];
		$length = unpack( $templates[$type], substr( $bytes, 1, $size ) );
		$offset = 1 + $size;
	} ## end else [ if ( $header[0] & 0x40 ) ]
	if ( $tag != 6 || !defined($length) ) {
		die("not a OpenPGP public key\n");
	}
	if ( length($bytes) < $offset + $length ) {
		die("not a OpenPGP public key\n");
	}
	my $body = substr( $bytes, $offset, $length );

	# The first byte of a public key packet's body is the key version.
	my $key_version = ord( substr( $body, 0, 1 ) );

	return ( $key_version, $body );
} ## end sub _first_packet

1;
