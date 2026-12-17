package System::InvAndConf::Users::Keys;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English      qw(-no_match_vars);
use Digest::SHA  qw(sha256);
use MIME::Base64 qw(encode_base64 decode_base64);

=head1 NAME

System::InvAndConf::Users::Keys - parsing, fingerprinting, and merging SSH authorized_keys lines

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The key types an authorized_keys line may have.
our %KEY_TYPES = (
	'ssh-rsa'                                     => 1,
	'ssh-dss'                                     => 1,
	'ssh-ed25519'                                 => 1,
	'ecdsa-sha2-nistp256'                         => 1,
	'ecdsa-sha2-nistp384'                         => 1,
	'ecdsa-sha2-nistp521'                         => 1,
	'sk-ssh-ed25519@openssh.com'                  => 1,
	'sk-ecdsa-sha2-nistp256@openssh.com'          => 1,
	'ssh-rsa-cert-v01@openssh.com'                => 1,
	'ssh-ed25519-cert-v01@openssh.com'            => 1,
	'ecdsa-sha2-nistp256-cert-v01@openssh.com'    => 1,
	'ecdsa-sha2-nistp384-cert-v01@openssh.com'    => 1,
	'ecdsa-sha2-nistp521-cert-v01@openssh.com'    => 1,
	'sk-ssh-ed25519-cert-v01@openssh.com'         => 1,
	'sk-ecdsa-sha2-nistp256-cert-v01@openssh.com' => 1,
);

=head1 SYNOPSIS

    use System::InvAndConf::Users::Keys;

    my $key   = System::InvAndConf::Users::Keys::parse('from="192.0.2.0/24" ssh-ed25519 AAAAC3... jdoe@laptop');
    my $print = System::InvAndConf::Users::Keys::fingerprint( $key->{blob} );    # 'SHA256:...'

    my @lines = System::InvAndConf::Users::Keys::merge( \@current, \@wanted, 0 );

=head1 DESCRIPTION

Works with lines as found in C<~/.ssh/authorized_keys>, C<[options]
type base64 [comment]>, without running C<ssh-keygen>. A key is told
apart from others by its type and base64 blob, so the same key with
other options or another comment is the same key.

=head1 FUNCTIONS

=head2 parse

Parses an authorized_keys line. Returns a hash ref of C<options>, the
options as written or undef, C<type>, C<blob>, the base64, and
C<comment>, or undef if it is not a key line, such as a comment, a
blank line, an unknown type, or a blob that does not decode to a key of
its type.

    my $key = parse('ssh-ed25519 AAAAC3... jdoe@laptop');
    # { options => undef, type => 'ssh-ed25519', blob => 'AAAAC3...', comment => 'jdoe@laptop' }

=cut

sub parse {
	my ($line) = @_;

	return undef if !defined($line);
	return undef if ref($line);
	return undef if $line =~ /[\r\n\0]/;
	$line =~ s/\A\s+//;
	$line =~ s/\s+\z//;
	return undef if $line eq '';
	return undef if $line =~ /\A#/;

	my $options;
	my $rest = $line;
	my $first_word;
	if ( $rest =~ /\A(\S+)\s/ ) {
		$first_word = $1;
	}
	# If the line does not start with a key type, it starts with options.
	if ( defined($first_word) && !$KEY_TYPES{$first_word} ) {
		my $options_regex = qr/
			\A
			(                           # the options, a run of...
				(?:
					[^\s"]              # anything but a space or quote
					|
					"(?:[^"\\]|\\.)*"   # or a double quoted string, with \ escapes
				)+
			)
			\s+
			(.*)                        # the rest, the key itself
			\z
		/x;
		if ( $rest =~ $options_regex ) {
			$options = $1;
			$rest    = $2;
		} else {
			return undef;
		}
	} ## end if ( defined($first_word) && !$KEY_TYPES{$first_word...})

	my $type;
	my $blob;
	my $comment;
	if ( $rest =~ /\A(\S+)\s+([A-Za-z0-9+\/]+={0,2})(?:\s+(.*))?\z/ ) {
		$type    = $1;
		$blob    = $2;
		$comment = $3;
	} else {
		return undef;
	}
	return undef if !$KEY_TYPES{$type};

	# The blob starts with its own type, length prefixed.
	my $decoded = decode_base64($blob);
	return undef if length($decoded) < 4;
	my $length = unpack( 'N', $decoded );
	return undef if $length > length($decoded) - 4;
	return undef if substr( $decoded, 4, $length ) ne $type;

	return { options => $options, type => $type, blob => $blob, comment => $comment };
} ## end sub parse

=head2 valid

Returns 1 if a line is a key line, as from L</parse>, else 0.

    valid('ssh-ed25519 AAAAC3...');    # 1

=cut

sub valid {
	my ($line) = @_;

	return 1 if defined( parse($line) );
	return 0;
}

=head2 fingerprint

Returns the SHA256 fingerprint of a key's base64 blob, as C<ssh-keygen
-l> shows it, such as C<SHA256:abc...>.

    my $print = fingerprint('AAAAC3...');

=cut

sub fingerprint {
	my ($blob) = @_;

	my $hash = encode_base64( sha256( decode_base64($blob) ), '' );
	$hash =~ s/=+\z//;

	return 'SHA256:' . $hash;
}

=head2 fingerprints

Returns the sorted, unique fingerprints of the keys in an
authorized_keys file's contents, as C<TYPE SHA256:...>. Lines that are
not keys are skipped.

    my @prints = fingerprints($content);
    # ( 'ssh-ed25519 SHA256:...' )

=cut

sub fingerprints {
	my ($content) = @_;

	my %prints;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		my $key = parse($line);
		next if !defined($key);
		$prints{ $key->{type} . ' ' . fingerprint( $key->{blob} ) } = 1;
	}

	my @sorted = sort( keys(%prints) );

	return @sorted;
} ## end sub fingerprints

=head2 merge

Works out the lines an authorized_keys file should have. Returns the
list of lines.

- current :: Array ref of the file's lines now, empty if it does not
exist.

- wanted :: Array ref of the key lines wanted.

- exclusive :: If true, only the wanted lines, so keys not wanted are
removed. Else the current lines are kept, a current line with the same
key as a wanted one is replaced by the wanted one, so its options and
comment are as wanted, and wanted keys not there are added at the end.

Lines that are not keys, such as comments, depend on the mode.
Exclusive gives the wanted lines as they are, comments included, and
drops those of C<current>. Otherwise the comments of C<current> are kept
and those of C<wanted> dropped. A wanted key is only put in once, from
the first wanted line for it.

    my @lines = merge( [ 'ssh-ed25519 AAAA... old' ], [ 'ssh-ed25519 AAAA... new', 'ssh-rsa BBBB...' ], 0 );
    # ( 'ssh-ed25519 AAAA... new', 'ssh-rsa BBBB...' )

=cut

sub merge {
	my ( $current, $wanted, $exclusive ) = @_;

	my @wanted = map { _trim($_) } @{ $wanted // [] };
	return @wanted if $exclusive;

	my %wanted_by_key;
	foreach my $line (@wanted) {
		my $key = parse($line);
		next if !defined($key);
		# If a key is wanted twice, the first line for it wins.
		$wanted_by_key{ $key->{type} . ' ' . $key->{blob} } //= $line;
	}
	my %used;
	my @lines;
	foreach my $line ( @{ $current // [] } ) {
		my $key = parse($line);
		if ( defined($key) ) {
			my $id = $key->{type} . ' ' . $key->{blob};
			if ( defined( $wanted_by_key{$id} ) ) {
				next if $used{$id};
				$used{$id} = 1;
				push( @lines, $wanted_by_key{$id} );
				next;
			}
		}
		push( @lines, $line );
	} ## end foreach my $line ( @{ $current // [] } )
	foreach my $line (@wanted) {
		my $key = parse($line);
		next if !defined($key);
		my $id = $key->{type} . ' ' . $key->{blob};
		next if $used{$id};
		$used{$id} = 1;
		push( @lines, $line );
	}

	return @lines;
} ## end sub merge

=head2 content

Returns the file contents for a list of lines, each ending in a
newline, or an empty string for none.

    my $content = content(@lines);

=cut

sub content {
	my (@lines) = @_;

	return '' if !defined( $lines[0] );
	return join( "\n", @lines ) . "\n";
}

=head2 lines

Splits a file's contents into lines, without the newlines. Undef gives
an empty list.

    my @lines = lines($content);

=cut

sub lines {
	my ($content) = @_;

	return () if !defined($content);
	return () if $content eq '';
	my @lines = split( /\r?\n/, $content );

	return @lines;
}

# _trim
#
# Removes leading and trailing whitespace from a line.
#
# Args...
#   - line :: The line.
#
# Returns the trimmed line.
#
# Example...
#   _trim("  ssh-ed25519 AAAA...  ");    # 'ssh-ed25519 AAAA...'
sub _trim {
	my ($line) = @_;

	$line =~ s/\A\s+//;
	$line =~ s/\s+\z//;

	return $line;
}

1;
