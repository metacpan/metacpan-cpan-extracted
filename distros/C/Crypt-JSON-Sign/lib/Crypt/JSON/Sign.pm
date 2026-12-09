package Crypt::JSON::Sign;

use 5.010;
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file write_file);
use File::Spec;
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

=head1 NAME

Crypt::JSON::Sign - sign and verify JSON with SSH keys via ssh-keygen

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Crypt::JSON::Sign;

    my $signer = Crypt::JSON::Sign->new( payload => { run => 'uptime', job => 42, note => "caf\x{e9}" } );
    $signer->sign( $signer->agent_key );
    # a second signer, if wanted
    $signer->sign("$ENV{HOME}/.ssh/id_ed25519");

    my $json = $signer->json;
    # {"payload":"{\"job\":42,\"note\":\"caf\\u00e9\",\"run\":\"uptime\"}","signatures":["-----BEGIN SSH SIGNATURE-----\n...","-----BEGIN SSH SIGNATURE-----\n..."]}

    # then on the other end...
    my $received = Crypt::JSON::Sign->new( json => $json );
    my $verified = $received->verify( [ 'jdoe ssh-ed25519 AAAAC3...', 'asmith ssh-ed25519 AAAAC3...' ] );
    # { principals => [ 'asmith', 'jdoe' ], fingerprints => [ 'SHA256:...', 'SHA256:...' ], errors => [] }
    my $data = $received->payload;
    # { job => 42, note => "caf\x{e9}", run => 'uptime' }

=head1 DESCRIPTION

Signs and verifies JSON with C<ssh-keygen -Y sign>, C<-Y verify>, and
friends. The key is one held in ssh-agent or a key file on disk, so
hardware keys and keys kept in a password manager work, and the private
key never has to be on the machine that does the signing. Verifying is
done against OpenSSH C<allowed_signers> entries, so validity times on
them are honored.

An object holds one document, its payload and the signatures over it.
Any number of people may sign it, each adding a signature, and
L</verify> reports every principal that did.

ssh-keygen signs and checks under a namespace, a label it mixes into the
signature, given via C<-n>. A signature only checks under the namespace
it was made under, and an C<allowed_signers> entry may limit a key to
some namespaces via its C<namespaces> option. The namespace is set via
L</new>, C<crypt-json-sign> by default.

=head1 THE DOCUMENT

The document, as L</json> returns it, is a JSON object with two keys.

- payload :: The data, encoded as ASCII only JSON with its keys sorted,
as a string. The signatures cover these exact bytes.

- signatures :: Array of signatures, each an armored block as
C<ssh-keygen -Y sign> writes it.

The payload is kept as a string, not a nested object, as decoding and
encoding it again may change key order, spacing, escapes, or how numbers
are written, and the signatures would no longer match. A received
payload is verified as given and only decoded when fetched via
L</payload>.

=head1 METHODS

=head2 new

Makes a new object. Dies if any option is bad.

At most one of C<payload>, C<json>, or C<payload_json> may be given.
Without any of them, set the payload later via L</payload>.

- payload :: Hash or array ref of the data to sign. It is not encoded
until it is needed, see L</payload_json>.

- json :: A document to load, as from L</json>.

- payload_json :: A payload string to load, for when it and its
signatures are kept apart, as from L</payload_json>.

- signatures :: Array ref of signatures over C<payload_json>. Only used
with it.

- namespace :: The ssh-keygen namespace to sign and check under, see
L</DESCRIPTION>. It may not contain whitespace, commas, or double
quotes, as it has to fit in the C<namespaces> option of an
C<allowed_signers> entry.
Default :: crypt-json-sign

- ssh_keygen :: The ssh-keygen to run.
Default :: ssh-keygen

- ssh_add :: The ssh-add to run, for listing keys in ssh-agent.
Default :: ssh-add

- key_types :: Hash ref of the key types allowed, as ssh-keygen C<-l>
names them, to the fewest bits allowed.
Default :: { ED25519 => 0, 'ED25519-SK' => 0, ECDSA => 256, 'ECDSA-SK' => 256, RSA => 3072 }

- max_signature :: Largest signature accepted, in bytes.
Default :: 16384

    my $signer = Crypt::JSON::Sign->new( payload => { job => 42 }, namespace => 'example-job' );
    my $received = Crypt::JSON::Sign->new( json => $json );
    my $kept_apart = Crypt::JSON::Sign->new( payload_json => $payload_json, signatures => \@signatures );

=cut

sub new {
	my ( $blank, %opts ) = @_;

	my $self = {
		namespace     => $opts{namespace}  // 'crypt-json-sign',
		ssh_keygen    => $opts{ssh_keygen} // 'ssh-keygen',
		ssh_add       => $opts{ssh_add}    // 'ssh-add',
		key_types     => $opts{key_types}
			// { 'ED25519' => 0, 'ED25519-SK' => 0, 'ECDSA' => 256, 'ECDSA-SK' => 256, 'RSA' => 3072 },
		max_signature => $opts{max_signature} // 16384,
		payload       => undef,
		payload_json  => undef,
		signatures    => [],
	};
	if ( ref( $self->{namespace} ) || $self->{namespace} !~ /\A[^\s,"]+\z/ ) {
		die("namespace must be a string without whitespace, commas, or double quotes\n");
	}
	if ( ref( $self->{key_types} ) ne 'HASH' ) {
		die("key_types must be a hash ref\n");
	}

	my @sources = grep { defined( $opts{$_} ) } ( 'payload', 'json', 'payload_json' );
	if ( defined( $sources[1] ) ) {
		die("only one of payload, json, or payload_json may be given\n");
	}
	if ( defined( $opts{signatures} ) && !defined( $opts{payload_json} ) ) {
		die("signatures may only be given with payload_json\n");
	}

	my $signatures = $opts{signatures};
	if ( defined( $opts{payload} ) ) {
		if ( ref( $opts{payload} ) ne 'HASH' && ref( $opts{payload} ) ne 'ARRAY' ) {
			die("the payload must be a hash or array ref\n");
		}
		$self->{payload} = $opts{payload};
	} elsif ( defined( $opts{json} ) ) {
		my $document = eval { JSON->new->decode( $opts{json} ) };
		if ( ref($document) ne 'HASH' ) {
			die("the document is not a JSON object\n");
		}
		$self->{payload_json} = $document->{payload};
		$signatures = $document->{signatures};
	} elsif ( defined( $opts{payload_json} ) ) {
		$self->{payload_json} = $opts{payload_json};
	}
	if ( exists( $opts{json} ) || exists( $opts{payload_json} ) ) {
		if ( !defined( $self->{payload_json} ) || ref( $self->{payload_json} ) ) {
			die("the payload must be a string of JSON\n");
		}
		$signatures //= [];
		if ( ref($signatures) ne 'ARRAY' || grep { !defined($_) || ref($_) } @{$signatures} ) {
			die("signatures must be a array of strings\n");
		}
		$self->{signatures} = [ @{$signatures} ];
	}
	bless $self;

	return $self;
} ## end sub new

=head2 payload

Returns the payload's data, or sets it if given a hash or array ref. A
loaded payload is decoded the first time it is fetched. Dies if setting
it once signed, as that would void the signatures, or if a loaded
payload is not valid JSON.

    my $data = $received->payload;
    $signer->payload( { job => 43 } );

=cut

sub payload {
	my ( $self, @new ) = @_;

	if ( defined( $new[0] ) ) {
		if ( defined( $self->{signatures}[0] ) ) {
			die("the payload is signed, so it may not be changed\n");
		}
		if ( ref( $new[0] ) ne 'HASH' && ref( $new[0] ) ne 'ARRAY' ) {
			die("the payload must be a hash or array ref\n");
		}
		$self->{payload}      = $new[0];
		$self->{payload_json} = undef;
		return $self->{payload};
	}

	if ( !defined( $self->{payload} ) && defined( $self->{payload_json} ) ) {
		my $data = eval { JSON->new->decode( $self->{payload_json} ) };
		if ( !defined($data) ) {
			die("the payload is not valid JSON\n");
		}
		$self->{payload} = $data;
	}

	return $self->{payload};
} ## end sub payload

=head2 payload_json

Returns the payload as the exact string signed. A payload set as data is
encoded the first time this or L</sign> needs it, via L</encode>, and
kept as is from then on. Dies if there is no payload.

    my $payload_json = $signer->payload_json;
    # {"job":42,"note":"caf\u00e9","run":"uptime"}

=cut

sub payload_json {
	my ($self) = @_;

	if ( !defined( $self->{payload_json} ) ) {
		if ( !defined( $self->{payload} ) ) {
			die("there is no payload\n");
		}
		$self->{payload_json} = $self->encode( $self->{payload} );
	}

	return $self->{payload_json};
} ## end sub payload_json

=head2 sign

Signs the payload, adding the signature to the document, and returns
the signature. The key is as for L</sign_string>. Dies on failure.

    $signer->sign( $signer->agent_key('SHA256:...') );
    $signer->sign("$ENV{HOME}/.ssh/id_ed25519");

=cut

sub sign {
	my ( $self, $key ) = @_;

	my $signature = $self->sign_string( $self->payload_json, $key );
	push( @{ $self->{signatures} }, $signature );

	return $signature;
}

=head2 signatures

Returns a new array ref of the signatures.

    my $signatures = $signer->signatures;

=cut

sub signatures {
	my ($self) = @_;

	return [ @{ $self->{signatures} } ];
}

=head2 json

Returns the document as JSON, see L</THE DOCUMENT>. Dies if there is no
payload.

    my $json = $signer->json;
    # {"payload":"{\"job\":42}","signatures":["-----BEGIN SSH SIGNATURE-----\n..."]}

=cut

sub json {
	my ($self) = @_;

	return $self->encode( { payload => $self->payload_json, signatures => $self->{signatures} } );
}

=head2 verify

Verifies the signatures over the payload. Never dies over a bad
signature, listing why in C<errors> instead.

Takes an optional array ref of C<allowed_signers> lines, such as
L</signers_line> returns. Without it, it only checks each signature is
good for the payload, not who made it.

Returns a hash ref with the keys below.

- principals :: With lines given, a sorted array ref of the different
principals verified, each once however many of its keys signed,
otherwise undef.

- fingerprints :: Array ref of the SHA256 fingerprints of the keys whose
signatures verified, in the order signed.

- errors :: Array ref of why each signature that did not verify failed,
numbered from 1.

    my $verified = $received->verify( [ $signer->signers_line( principal => 'jdoe', public_key => 'ssh-ed25519 AAAAC3...' ) ] );
    # { principals => ['jdoe'], fingerprints => ['SHA256:...'], errors => [] }
    my $unchecked = $received->verify;
    # { principals => undef, fingerprints => ['SHA256:...'], errors => [] }

=cut

sub verify {
	my ( $self, $allowed_lines ) = @_;

	if ( defined($allowed_lines) && ref($allowed_lines) ne 'ARRAY' ) {
		die("allowed_signers must be a array ref of lines\n");
	}
	my $dir       = tempdir( CLEANUP => 1 );
	my $data_file = _write( $dir, 'payload', $self->payload_json );
	my $allowed_file;
	if ( defined($allowed_lines) ) {
		my $lines = '';
		foreach my $line ( @{$allowed_lines} ) {
			my $copy = $line // '';
			$copy =~ s/\n*\z/\n/;
			$lines .= $copy;
		}
		$allowed_file = _write( $dir, 'allowed_signers', $lines );
	}

	return $self->_check_signatures( $dir, $data_file, $self->{signatures}, $allowed_file );
} ## end sub verify

=head1 STRING METHODS

For signing and checking a string other than a document's payload, or a
payload and signatures kept apart.

=head2 encode

Encodes data as ASCII only JSON with its keys sorted, as a payload is.
Non-ASCII characters are escaped, so the result is the same bytes
however it is stored. May be called on the class as well.

    my $payload_json = $signer->encode( { b => 1, a => "caf\x{e9}" } );
    # {"a":"caf\u00e9","b":1}

=cut

sub encode {
	my ( $self, $data ) = @_;

	return JSON->new->ascii->canonical(1)->encode($data);
}

=head2 tidy_signature

Checks a signature looks like one from C<ssh-keygen -Y sign> and returns
it with line endings tidied and a single trailing newline. Dies if not.

    my $signature = $signer->tidy_signature($text);

=cut

sub tidy_signature {
	my ( $self, $signature ) = @_;

	if ( !defined($signature) || ref($signature) ) {
		die("the signature must be a string\n");
	}
	if ( length($signature) > $self->{max_signature} ) {
		die( 'the signature is over ' . $self->{max_signature} . " bytes\n" );
	}
	$signature =~ s/\r\n/\n/g;
	$signature =~ s/\A\s+|\s+\z//g;
	if ( $signature !~ /\A-----BEGIN SSH SIGNATURE-----\n[A-Za-z0-9+\/=\n]+\n-----END SSH SIGNATURE-----\z/ ) {
		die("the signature is not a SSH signature, as made by ssh-keygen -Y sign\n");
	}

	return $signature . "\n";
} ## end sub tidy_signature

=head2 sign_string

Signs a string, returning the signature. The key is one of the hash
refs L</agent_keys> returns, in which case ssh-agent signs, or the path
to a private key on disk, which ssh-keygen loads, asking for its
passphrase if needed. Dies on failure.

The string is signed as bytes, so it must not hold wide characters.
What L</encode> returns never does.

    my $signature = $signer->sign_string( $challenge, $signer->agent_key('SHA256:...') );
    my $from_file = $signer->sign_string( $challenge, "$ENV{HOME}/.ssh/id_ed25519" );

=cut

sub sign_string {
	my ( $self, $payload, $key ) = @_;

	if ( !defined($payload) || ref($payload) ) {
		die("the payload must be a string, see encode\n");
	}
	my $dir = tempdir( CLEANUP => 1 );
	my $key_file;
	my @agent_args;
	if ( ref($key) eq 'HASH' ) {
		if ( !defined( $key->{public_key} ) || $key->{public_key} eq '' ) {
			die("the agent key has no public_key\n");
		}
		# ssh-keygen only needs the public key to sign via ssh-agent, and
		# -U stops it looking for a private key file when the agent does
		# not have it.
		$key_file   = _write( $dir, 'agent_key.pub', $key->{public_key} . "\n" );
		@agent_args = ('-U');
	} else {
		if ( !defined($key) || $key eq '' ) {
			die("no signing key given\n");
		}
		if ( !-e $key && !-e $key . '.pub' ) {
			die( 'the signing key "' . $key . '" does not exist' . "\n" );
		}
		$key_file = $key;
	}

	my $data_file = _write( $dir, 'payload', $payload );
	# Signing a file writes the signature next to it, which leaves stdin
	# free for a passphrase prompt.
	my ( $exit, $output ) = $self->_run( $self->{ssh_keygen},
		[ '-Y', 'sign', @agent_args, '-n', $self->{namespace}, '-f', $key_file, $data_file ],
		undef, 1 );
	if ( $exit != 0 ) {
		die( 'signing failed: ' . _last_line($output) . "\n" );
	}

	my $signature = read_file( $data_file . '.sig', binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($signature) ) {
		die( 'signing failed, no signature written: ' . $OS_ERROR . "\n" );
	}

	return $self->tidy_signature($signature);
} ## end sub sign_string

=head2 check

Checks a signature over a string. Returns a hash ref with the keys
below. Dies saying why if it is not valid.

- fingerprint :: The SHA256 fingerprint of the key that made it.

- principals :: With an allowed signers file, an array ref of the
principals it was verified as, otherwise undef.

Without an allowed signers file, it only checks the signature is good
for the string, not who made it.

    my $checked = $signer->check( $payload, $signature, '/usr/local/etc/allowed_signers' );
    # { fingerprint => 'SHA256:...', principals => ['jdoe'] }
    my $unchecked = $signer->check( $payload, $signature );
    # { fingerprint => 'SHA256:...', principals => undef }

=cut

sub check {
	my ( $self, $payload, $signature, $allowed_signers ) = @_;

	$signature = $self->tidy_signature($signature);
	my $dir       = tempdir( CLEANUP => 1 );
	my $data_file = _write( $dir, 'payload',     $payload );
	my $sig_file  = _write( $dir, 'payload.sig', $signature );

	my ( $exit, $output )
		= $self->_run( $self->{ssh_keygen}, [ '-Y', 'check-novalidate', '-n', $self->{namespace}, '-s', $sig_file ],
		$data_file );
	if ( $exit != 0 ) {
		die( 'the signature is not valid: ' . _last_line($output) . "\n" );
	}

	my ($fingerprint) = $output =~ /\ key\ (SHA256:[A-Za-z0-9+\/=]+)/;
	my %checked = ( fingerprint => $fingerprint, principals => undef );
	if ( !defined($allowed_signers) || $allowed_signers eq '' ) {
		return \%checked;
	}

	my $verified = $self->_verified_principals( $data_file, $sig_file, $allowed_signers );
	if ( !defined($verified) ) {
		die(      'the key that made the signature, '
				. ( $fingerprint // 'unknown' )
				. ', is not in allowed_signers'
				. "\n" );
	}
	if ( !defined( $verified->[0] ) ) {
		die(      'the signature by '
				. ( $fingerprint // 'unknown' )
				. ' did not verify against allowed_signers, check the validity times and any namespaces option of its entry'
				. "\n" );
	}
	$checked{principals} = $verified;

	return \%checked;
} ## end sub check

=head2 principals

Checks several signatures over one string against an allowed signers
file. The same as L</verify>, for a payload and signatures kept apart.

- payload :: The exact string signed.

- signatures :: Array ref of signatures.

- allowed_signers :: The allowed signers file.

Returns the same as L</verify>.

    my $verified = $signer->principals( $payload_json, [ $first, $second ], '/usr/local/etc/allowed_signers' );
    # { principals => [ 'asmith', 'jdoe' ], fingerprints => [ 'SHA256:...', 'SHA256:...' ], errors => [] }
    # { principals => ['jdoe'], fingerprints => ['SHA256:...'], errors => ['signature 2 is by a key not in allowed_signers'] }

=cut

sub principals {
	my ( $self, $payload, $signatures, $allowed_signers ) = @_;

	my $dir       = tempdir( CLEANUP => 1 );
	my $data_file = _write( $dir, 'payload', $payload );

	return $self->_check_signatures( $dir, $data_file, $signatures // [], $allowed_signers );
}

=head2 check_with_key

Checks a signature over a string was made by one particular key. Returns
1. Dies saying why if not. Handy for having someone prove they hold a
key before it is trusted.

- payload :: The exact string signed.

- signature :: The signature.

- public_key :: The key it must be from, as from L</key_info>.

    $signer->check_with_key( $challenge, $signature, 'ssh-ed25519 AAAAC3...' );

=cut

sub check_with_key {
	my ( $self, $payload, $signature, $public_key ) = @_;

	$signature = $self->tidy_signature($signature);
	my $dir       = tempdir( CLEANUP => 1 );
	my $data_file = _write( $dir, 'payload',     $payload );
	my $sig_file  = _write( $dir, 'payload.sig', $signature );
	my $allowed
		= _write( $dir, 'allowed_signers', 'key ' . $public_key . "\n" );

	my ( $exit, $output ) = $self->_run( $self->{ssh_keygen},
		[ '-Y', 'verify', '-f', $allowed, '-I', 'key', '-n', $self->{namespace}, '-s', $sig_file ], $data_file );
	if ( $exit != 0 ) {
		die( 'the signature is not from that key: ' . _last_line($output) . "\n" );
	}

	return 1;
} ## end sub check_with_key

=head1 KEY METHODS

=head2 signers_line

Renders a key as a line of an OpenSSH allowed signers file, with any
validity times in UTC.

- principal :: Who the key is for, such as a user name. Required.

- public_key :: The public key. Required.

- valid_after, valid_before :: Optional times, as
C<YYYY-MM-DDTHH:MM:SSZ>.

    print $signer->signers_line( principal => 'jdoe', public_key => 'ssh-ed25519 AAAAC3...',
        valid_before => '2027-01-01T00:00:00Z' );
    # jdoe valid-before="20270101000000Z" ssh-ed25519 AAAAC3...

=cut

sub signers_line {
	my ( $self, %key ) = @_;

	if ( !defined( $key{principal} ) || $key{principal} !~ /\A[^\s"]+\z/ ) {
		die("the principal must be a string without whitespace or double quotes\n");
	}
	if ( !defined( $key{public_key} ) || $key{public_key} eq '' ) {
		die("no public_key given\n");
	}

	my @options;
	foreach my $when ( 'valid_after', 'valid_before' ) {
		next if !defined( $key{$when} );
		my $timestamp = $key{$when};
		$timestamp =~ s/[^0-9]//g;
		my $option = $when;
		$option =~ tr/_/-/;
		push( @options, $option . '="' . $timestamp . 'Z"' );
	}

	my $line = $key{principal};
	if ( defined( $options[0] ) ) {
		$line .= ' ' . join( ',', @options );
	}

	return $line . ' ' . $key{public_key} . "\n";
} ## end sub signers_line

=head2 key_info

Checks an OpenSSH public key, as from a C<.pub> file, and returns a hash
ref with the keys below. Dies saying why if it is not one, or is not of
a type allowed by C<key_types>, see L</new>.

- public_key :: The key type and base64, without the comment.

- comment :: Its comment, or undef.

- fingerprint :: Its SHA256 fingerprint.

- type :: The type, as ssh-keygen gives it, such as C<ED25519>.

- bits :: Its size in bits.

    my $info = $signer->key_info('ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... jdoe@laptop');
    # { public_key => 'ssh-ed25519 AAAAC3...', comment => 'jdoe@laptop', fingerprint => 'SHA256:...', type => 'ED25519', bits => 256 }

=cut

sub key_info {
	my ( $self, $text ) = @_;

	if ( !defined($text) || ref($text) ) {
		die("the public key must be a string\n");
	}
	$text =~ s/\A\s+|\s+\z//g;
	my ( $type, $base64, $comment );
	if ( $text =~ /\A(?<type>[a-z0-9][a-z0-9@.\-]*)\ (?<base64>[A-Za-z0-9+\/]+={0,2})(?:\s+(?<comment>.+))?\z/s ) {
		$type    = $LAST_PAREN_MATCH{type};
		$base64  = $LAST_PAREN_MATCH{base64};
		$comment = $LAST_PAREN_MATCH{comment};
	}
	if ( !defined($base64) || ( defined($comment) && $comment =~ /[\r\n]/ ) ) {
		die("not a OpenSSH public key, which looks like ssh-ed25519 AAAA... comment\n");
	}

	my $dir      = tempdir( CLEANUP => 1 );
	my $key_file = _write( $dir, 'key.pub', $type . ' ' . $base64 . "\n" );
	my ( $exit, $output ) = $self->_run( $self->{ssh_keygen}, [ '-l', '-f', $key_file ] );
	my ( $bits, $fingerprint, $key_type );
	if ( $output =~ /\A(?<bits>[0-9]+)\ (?<fingerprint>SHA256:[A-Za-z0-9+\/=]+)\ .*\((?<key_type>\S+)\)\s*\z/s ) {
		$bits        = $LAST_PAREN_MATCH{bits};
		$fingerprint = $LAST_PAREN_MATCH{fingerprint};
		$key_type    = $LAST_PAREN_MATCH{key_type};
	}
	if ( $exit != 0 || !defined($key_type) ) {
		die("not a valid OpenSSH public key\n");
	}
	my $key_types = $self->{key_types};
	if ( !exists( $key_types->{$key_type} ) ) {
		die( $key_type . ' keys are not allowed, use ' . join( ', ', sort( keys( %{$key_types} ) ) ) . "\n" );
	}
	if ( $bits < $key_types->{$key_type} ) {
		die( $key_type . ' keys must be at least ' . $key_types->{$key_type} . ' bits, this is ' . $bits . "\n" );
	}

	return {
		public_key  => $type . ' ' . $base64,
		comment     => $comment,
		fingerprint => $fingerprint,
		type        => $key_type,
		bits        => $bits + 0,
	};
} ## end sub key_info

=head2 agent_keys

Lists the keys ssh-agent holds that may sign, via C<ssh-add -L>. Returns
an array ref of hash refs as L</key_info> returns them, in the agent's
order, leaving out keys of types not allowed. Dies if there is no agent,
C<SSH_AUTH_SOCK> being unset or not answering.

    my $keys = $signer->agent_keys;
    # [ { public_key => 'ssh-ed25519 AAAAC3...', comment => 'jdoe@laptop', fingerprint => 'SHA256:...', type => 'ED25519', bits => 256 } ]

=cut

sub agent_keys {
	my ($self) = @_;

	if ( !defined( $ENV{SSH_AUTH_SOCK} ) || $ENV{SSH_AUTH_SOCK} eq '' ) {
		die("no ssh-agent to sign with, SSH_AUTH_SOCK is not set\n");
	}

	# ssh-add -L exits 1 with no identities and 2 when it can not reach
	# the agent.
	my ( $exit, $output ) = $self->_run( $self->{ssh_add}, ['-L'] );
	if ( $exit == 1 ) {
		return [];
	}
	if ( $exit != 0 ) {
		die( 'could not list the keys in ssh-agent: ' . _last_line($output) . "\n" );
	}

	my @keys;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\S/;
		my $info = eval { $self->key_info($line) };
		next if !defined($info);
		push( @keys, $info );
	}

	return \@keys;
} ## end sub agent_keys

=head2 agent_key

Picks the key in ssh-agent to sign with. Without a selector, the agent
must hold exactly one key that may sign. With one, it is the key whose
SHA256 fingerprint or comment it equals, or failing that the one key
whose comment contains it. Returns a hash ref as L</agent_keys> gives.
Dies saying what is loaded when nothing or more than one matches.

    my $key = $signer->agent_key;
    my $key = $signer->agent_key('SHA256:...');
    my $key = $signer->agent_key('yubikey');

=cut

sub agent_key {
	my ( $self, $selector ) = @_;

	my $keys = $self->agent_keys;
	if ( !defined( $keys->[0] ) ) {
		die("ssh-agent holds no key that may sign, load one with ssh-add\n");
	}
	my $loaded = join( '', map { '  ' . $self->key_label($_) . "\n" } @{$keys} );

	if ( !defined($selector) || $selector eq '' ) {
		if ( defined( $keys->[1] ) ) {
			die( "ssh-agent holds more than one key, pick one via its fingerprint or comment...\n" . $loaded );
		}
		return $keys->[0];
	}

	my @matched = grep { $_->{fingerprint} eq $selector || ( $_->{comment} // '' ) eq $selector } @{$keys};
	if ( !defined( $matched[0] ) ) {
		@matched = grep { index( $_->{comment} // '', $selector ) >= 0 } @{$keys};
	}
	if ( !defined( $matched[0] ) ) {
		die( 'no key in ssh-agent matches "' . $selector . "\", it holds...\n" . $loaded );
	}
	if ( defined( $matched[1] ) ) {
		die(      'more than one key in ssh-agent matches "'
				. $selector
				. "\"...\n"
				. join( '', map { '  ' . $self->key_label($_) . "\n" } @matched ) );
	}

	return $matched[0];
} ## end sub agent_key

=head2 key_label

Describes a key for messages. For a hash ref from L</agent_keys>, that is
its fingerprint, type, and comment. For a path, the path.

    print 'signing with ' . $signer->key_label($key) . "\n";
    # signing with SHA256:... (ED25519) jdoe@laptop

=cut

sub key_label {
	my ( $self, $key ) = @_;

	if ( ref($key) ne 'HASH' ) {
		return $key // '';
	}
	my $label = ( $key->{fingerprint} // '?' ) . ' (' . ( $key->{type} // '?' ) . ')';
	if ( defined( $key->{comment} ) && $key->{comment} ne '' ) {
		$label .= ' ' . $key->{comment};
	}

	return $label;
} ## end sub key_label

# _check_signatures
#
# Checks each of several signatures over one payload, for verify and
# principals. Never dies over a bad signature.
#
# Args...
#   - dir :: Temp dir to write each signature to.
#   - data_file :: Path of the file holding the signed string.
#   - signatures :: Array ref of signatures, any of which may be junk.
#   - allowed_file :: Optional path of an allowed signers file. Without
#     it, signatures are only checked to be good for the payload.
#
# Returns a hash ref of...
#   - principals :: Sorted array ref of the different principals
#     verified, or undef without allowed_file.
#   - fingerprints :: Array ref of the fingerprints of the keys whose
#     signatures verified, in order.
#   - errors :: Array ref of why each signature that failed did,
#     numbered from 1.
#
# Example...
#   my $verified = $self->_check_signatures( $dir, $data_file, [ $first, $second ], $allowed_file );
#   # { principals => ['jdoe'], fingerprints => ['SHA256:...'], errors => ['signature 2 did not verify'] }
sub _check_signatures {
	my ( $self, $dir, $data_file, $signatures, $allowed_file ) = @_;

	my %principals;
	my @fingerprints;
	my @errors;
	my $count = 0;
	foreach my $signature ( @{$signatures} ) {
		$count++;
		my $tidied = eval { $self->tidy_signature($signature) };
		if ( !defined($tidied) ) {
			push( @errors, 'signature ' . $count . ' is not a SSH signature' );
			next;
		}
		my $sig_file = _write( $dir, 'payload.sig', $tidied );

		my ( $exit, $output )
			= $self->_run( $self->{ssh_keygen}, [ '-Y', 'check-novalidate', '-n', $self->{namespace}, '-s', $sig_file ],
			$data_file );
		if ( $exit != 0 ) {
			push( @errors, 'signature ' . $count . ' did not verify' );
			next;
		}
		my ($fingerprint) = $output =~ /\ key\ (SHA256:[A-Za-z0-9+\/=]+)/;

		if ( defined($allowed_file) ) {
			my $verified = $self->_verified_principals( $data_file, $sig_file, $allowed_file );
			if ( !defined($verified) ) {
				push( @errors, 'signature ' . $count . ' is by a key not in allowed_signers' );
				next;
			}
			if ( !defined( $verified->[0] ) ) {
				push( @errors,
					'signature ' . $count . ' did not verify against allowed_signers, check the validity times and any namespaces option of its entry' );
				next;
			}
			foreach my $principal ( @{$verified} ) {
				$principals{$principal} = 1;
			}
		} ## end if ( defined($allowed_file) )
		push( @fingerprints, $fingerprint );
	} ## end foreach my $signature ( @{$signatures} )

	my $principals;
	if ( defined($allowed_file) ) {
		$principals = [ sort( keys(%principals) ) ];
	}

	return { principals => $principals, fingerprints => \@fingerprints, errors => \@errors };
} ## end sub _check_signatures

# _verified_principals
#
# Finds who a signature may be from in an allowed signers file, then
# verifies it as each, so validity times on its entries count.
# Shared by check and _check_signatures.
#
# Args...
#   - data_file :: Path of the file holding the signed string.
#   - sig_file :: Path of the file holding the signature.
#   - allowed_signers :: The allowed signers file.
#
# Returns undef if the key is not in the file at all, otherwise an array
# ref of the principals it verified as, empty if none.
#
# Example...
#   my $verified = $self->_verified_principals( $data_file, $sig_file, '/usr/local/etc/allowed_signers' );
#   # ['jdoe']
sub _verified_principals {
	my ( $self, $data_file, $sig_file, $allowed_signers ) = @_;

	my ( $exit, $output )
		= $self->_run( $self->{ssh_keygen}, [ '-Y', 'find-principals', '-s', $sig_file, '-f', $allowed_signers ] );
	return undef if $exit != 0;

	my @verified;
	foreach my $principal ( grep { $_ ne '' } split( /\n/, $output ) ) {
		my ($verify_exit) = $self->_run(
			$self->{ssh_keygen},
			[ '-Y', 'verify', '-f', $allowed_signers, '-I', $principal, '-n', $self->{namespace}, '-s', $sig_file ],
			$data_file
		);
		push( @verified, $principal ) if $verify_exit == 0;
	}

	return \@verified;
} ## end sub _verified_principals

# _run
#
# Runs a program and collects what it prints.
#
# Args...
#   - program :: The program to run, such as $self->{ssh_keygen}.
#   - args :: Array ref of the args to give it.
#   - stdin_file :: Optional path of a file to use as stdin. Without it,
#     stdin is /dev/null unless interactive is true.
#   - interactive :: If true, stdin and the terminal are left alone, so it
#     can ask for a passphrase.
#
# Returns a list of the exit code and the output, stdout and stderr
# together. A exit code of -1 means it could not be run.
#
# Example...
#   my ( $exit, $output ) = $self->_run( $self->{ssh_add}, ['-L'] );
#   # ( 0, "ssh-ed25519 AAAAC3... jdoe\@laptop\n" )
sub _run {
	my ( $self, $program, $args, $stdin_file, $interactive ) = @_;

	# open3 closes the handle given for stdin, so it gets a copy.
	my $stdin;
	my $opened;
	if ($interactive) {
		$opened = open( $stdin, q{<&}, \*STDIN );
	} else {
		$opened = open( $stdin, q{<}, $stdin_file // File::Spec->devnull );
	}
	return ( -1, q{failed to open stdin: } . $OS_ERROR ) if !$opened;
	my $stdin_arg = q{<&} . fileno($stdin);

	my $output_fh = gensym;
	my $pid       = eval { open3( $stdin_arg, $output_fh, undef, $program, @{$args} ) };
	if ( !$pid ) {
		return ( -1, 'failed to run ' . $program . ': ' . ( $EVAL_ERROR || $OS_ERROR ) );
	}
	my $output = read_file( $output_fh, err_mode => 'quiet' ) // '';
	close($output_fh);
	waitpid( $pid, 0 );
	my $exit = -1;
	if ( $CHILD_ERROR != -1 ) {
		$exit = $CHILD_ERROR >> 8;
	}

	return ( $exit, $output );
} ## end sub _run

# _write
#
# Writes a file to a temp dir, replacing any already there.
#
# Args...
#   - dir :: The dir.
#   - name :: The file name.
#   - content :: What to write, as bytes.
#
# Returns the path. Dies on failure.
#
# Example...
#   my $data_file = _write( $dir, 'payload', $payload );
sub _write {
	my ( $dir, $name, $content ) = @_;

	my $path = File::Spec->catfile( $dir, $name );
	if ( !write_file( $path, { binmode => ':raw', err_mode => 'quiet' }, $content ) ) {
		die( 'failed to write ' . $path . ': ' . $OS_ERROR . "\n" );
	}

	return $path;
} ## end sub _write

# _last_line
#
# Gets the last non-empty line of a program's output, for errors.
#
# Args...
#   - output :: The output.
#
# Returns the line, or 'no output'.
#
# Example...
#   _last_line("Signing file payload\nCouldn't sign: agent refused operation\n");
#   # "Couldn't sign: agent refused operation"
sub _last_line {
	my ($output) = @_;

	my @lines = grep { /\S/ } split( /\n/, $output // '' );

	return $lines[-1] // 'no output';
}

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests to
L<https://github.com/VVelox/Crypt-Json-Sign/issues>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Crypt::JSON::Sign

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU Lesser General Public License, Version 2.1, February 1999

=cut

1;
