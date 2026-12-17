package Monitoring::Sneck::DangerNoodle::Keys;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use Crypt::PRNG qw(random_bytes);
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Keys - SSH keys users sign jobs with

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Keys;

    my $keys = Monitoring::Sneck::DangerNoodle::Keys->new( schema => $schema, config => $dn->config );

    my $challenge = $keys->challenge( user => 'jdoe', action => 'add', public_key => $public_key );
    # signed by the CLI with the key, under the dangernoodle-key namespace
    my $row = $keys->add( user => 'jdoe', who => 'nss:jdoe', challenge_id => $challenge->{id}, signature => $signature );

    print $keys->allowed_signers;

=head1 DESCRIPTION

Users keep the public SSH keys they sign jobs with in the C<user_keys>
table, each under their Unix user name. Anyone may add their own. To add
or remove one, the user first proves they hold it by signing a
challenge with it under the C<dangernoodle-key> namespace, so nobody can
claim someone else's key, and a job signature cannot be passed off as a
proof or the other way round. Admins, via the key.admin permission, can
remove any key without proof, for lost or stolen keys.

Keys are Ed25519 or ECDSA, including their hardware key forms, or RSA of
3072 bits or more. A key may have a C<valid_before> time, after which it
stops counting.

With the C<signing_keys> config setting at C<table>, a job signature
only counts if the key that made it is in the table under the user
adding it. See L<Monitoring::Sneck::DangerNoodle::Jobs/sign>.

The table does not give agents trust. L</allowed_signers> renders it as
an OpenSSH allowed signers file to hand out to them by other means.

Challenges are kept in memory for five minutes, and can only be used
once.

=head1 COLUMNS

- user_name :: The Unix user it belongs to.

- public_key :: The key type and base64.

- fingerprint :: Its SHA256 fingerprint, unique.

- key_type, bits :: Its type, as ssh-keygen gives it, and size.

- comment :: Optional comment, by default the one on the key.

- valid_before :: Optional time it stops counting.

- added_by :: Who added it.

=head1 METHODS

=head2 new

Creates the object. Returns it. Dies if C<schema> or C<config> is
missing.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref from L<Monitoring::Sneck::DangerNoodle>.

    my $keys = Monitoring::Sneck::DangerNoodle::Keys->new( schema => $schema, config => $dn->config );

=cut

# Seconds a challenge is good for.
our $CHALLENGE_TIMEOUT = 300;

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema config)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema     => $opts{schema},
		config     => $opts{config},
		challenges => {},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 challenge

Makes a challenge for a user to sign with a key, to add or remove it.
Returns a hash ref with C<id> and C<challenge>, the string to sign with
L<Crypt::JSON::Sign/sign_string> under
C<$Monitoring::Sneck::DangerNoodle::Signing::KEY_NAMESPACE>. Dies if the
key is bad, if adding one already in the table, or if removing one that
is not the user's.

- user :: The user name.

- action :: C<add> or C<remove>.

- public_key :: The public key, for add.

- key :: The fingerprint or ID of the key, for remove.

    my $challenge = $keys->challenge( user => 'jdoe', action => 'remove', key => 'SHA256:...' );

=cut

sub challenge {
	my ( $self, %opts ) = @_;

	my $user = _user( $opts{user} );
	my $public_key;
	my $fingerprint;
	my %key;
	my $action = $opts{action} // '';
	if ( $action eq 'add' ) {
		my $signer = Crypt::JSON::Sign->new;
		%key = %{ $signer->key_info( $opts{public_key} ) };
		my $existing = $self->{schema}->resultset('UserKey')->find( { fingerprint => $key{fingerprint} } );
		if ( defined($existing) ) {
			my $owner = 'already another user\'s';
			if ( $existing->user_name eq $user ) {
				$owner = 'already yours';
			}
			die( 'the key ' . $key{fingerprint} . ' is ' . $owner . "\n" );
		}
		$public_key  = $key{public_key};
		$fingerprint = $key{fingerprint};
	} elsif ( $action eq 'remove' ) {
		my $row = $self->find( $opts{key} );
		if ( $row->user_name ne $user ) {
			die( 'the key ' . $row->fingerprint . " is not yours, removing it needs key.admin and force\n" );
		}
		$public_key  = $row->public_key;
		$fingerprint = $row->fingerprint;
	} else {
		die("\"action\" must be add or remove\n");
	}

	my $now = time;
	foreach my $id ( keys( %{ $self->{challenges} } ) ) {
		delete( $self->{challenges}{$id} ) if $self->{challenges}{$id}{expires} < $now;
	}

	my $id        = unpack( 'H*', random_bytes(16) );
	my $challenge = JSON->new->ascii->canonical(1)->encode(
		{
			purpose     => 'dangernoodle key',
			action      => $opts{action},
			user        => $user,
			fingerprint => $fingerprint,
			nonce       => unpack( 'H*', random_bytes(32) ),
			expires     => $now + $CHALLENGE_TIMEOUT,
		}
	);
	$self->{challenges}{$id} = {
		challenge  => $challenge,
		action     => $opts{action},
		user       => $user,
		public_key => $public_key,
		key        => \%key,
		expires    => $now + $CHALLENGE_TIMEOUT,
	};

	return { id => $id, challenge => $challenge };
} ## end sub challenge

=head2 add

Adds a key once its challenge has been signed by it. Returns the row.
Dies if the challenge is unknown, used, expired, for someone else, or
the signature is not from the key.

- user :: The user name.

- who :: Who is adding it, such as C<nss:jdoe>.

- challenge_id :: The C<id> from L</challenge>.

- signature :: The challenge signed with the key.

- comment :: Optional comment. Defaults to the one on the key.

- valid_before :: Optional time it stops counting, anything PostgreSQL
takes, which must be in the future.

    my $row = $keys->add( user => 'jdoe', who => 'nss:jdoe', challenge_id => $id, signature => $signature );

=cut

sub add {
	my ( $self, %opts ) = @_;

	my $challenge = $self->_take_challenge( $opts{challenge_id}, $opts{user}, 'add', $opts{signature} );
	if ( defined( $opts{comment} ) && ( ref( $opts{comment} ) || $opts{comment} =~ /[\r\n]/ ) ) {
		die("\"comment\" must be a single line\n");
	}
	if ( defined( $opts{valid_before} ) && !$self->{schema}->in_future( $opts{valid_before} ) ) {
		die("\"valid_before\" must be a time in the future\n");
	}

	my $schema = $self->{schema};
	my $row;
	$schema->txn_by(
		$opts{who},
		sub {
			$row = $schema->resultset('UserKey')->create(
				{
					user_name    => $challenge->{user},
					public_key   => $challenge->{public_key},
					fingerprint  => $challenge->{key}{fingerprint},
					key_type     => $challenge->{key}{type},
					bits         => $challenge->{key}{bits},
					comment      => $opts{comment} // $challenge->{key}{comment},
					valid_before => $opts{valid_before},
					added_by     => $opts{who},
				}
			);
		}
	);
	$row->discard_changes;

	return $row;
} ## end sub add

=head2 remove

Removes a key. Returns its fingerprint. Without C<force>, its challenge
must have been signed by it. Dies if the key does not exist, or the
challenge or signature are bad.

- user :: The user name.

- who :: Who is removing it.

- key :: The fingerprint or ID, for force.

- challenge_id, signature :: The signed challenge from L</challenge>.

- force :: If true, no proof is needed. Only for admins.

    $keys->remove( user => 'jdoe', who => 'nss:jdoe', challenge_id => $id, signature => $signature );
    $keys->remove( user => 'root', who => 'nss:root', key => 7, force => 1 );

=cut

sub remove {
	my ( $self, %opts ) = @_;

	my $row;
	if ( $opts{force} ) {
		$row = $self->find( $opts{key} );
	} else {
		my $challenge = $self->_take_challenge( $opts{challenge_id}, $opts{user}, 'remove', $opts{signature} );
		$row = $self->{schema}->resultset('UserKey')->find( { fingerprint => $challenge->{key}{fingerprint} } );
		if ( !defined($row) ) {
			die("the key was already removed\n");
		}
	}

	my $schema      = $self->{schema};
	my $fingerprint = $row->fingerprint;
	$schema->txn_by(
		$opts{who},
		sub {
			$row->delete;
		}
	);

	return $fingerprint;
} ## end sub remove

=head2 find

Finds a key by fingerprint or ID. Dies if there is none.

    my $row = $keys->find('SHA256:Di2owURZ+LCiaJi61Ckaf9dzyZbFqH48Tc6PxOLAG6E');

=cut

sub find {
	my ( $self, $key ) = @_;

	if ( !defined($key) || ref($key) || $key eq '' ) {
		die("a key fingerprint or ID is needed\n");
	}
	my $key_rows = $self->{schema}->resultset('UserKey');
	my $row;
	if ( $key =~ /\A[0-9]+\z/ ) {
		$row = $key_rows->find($key);
	} else {
		$row = $key_rows->find( { fingerprint => $key } );
	}
	if ( !defined($row) ) {
		die( 'no key "' . $key . '"' . "\n" );
	}

	return $row;
} ## end sub find

=head2 owner

Returns the row of a key by fingerprint, if it is in the table and has
not passed its C<valid_before>, otherwise undef.

    my $row = $keys->owner('SHA256:...');
    print $row->user_name if defined($row);

=cut

sub owner {
	my ( $self, $fingerprint ) = @_;

	return undef if !defined($fingerprint);

	return $self->{schema}->resultset('UserKey')->search(
		{
			fingerprint => $fingerprint,
			-or         => [ { valid_before => undef }, { valid_before => { '>' => \'now()' } } ],
		}
	)->single;
} ## end sub owner

=head2 current

Returns the keys that have not passed their C<valid_before>, as an array
ref of hash refs of C<user>, C<public_key>, and C<valid_before>.
C<valid_before> is in UTC as C<YYYY-MM-DDTHH:MM:SSZ>, or undef if none.
Sorted by user, then oldest first.
This is what a keyring_update job hands out, see
L<Monitoring::Sneck::DangerNoodle::Jobs/KEYRINGS>.

- users :: Optional array ref of user names to only include.

    my $current = $keys->current( users => ['jdoe'] );
    # [ { user => 'jdoe', public_key => 'ssh-ed25519 AAAAC3...', valid_before => '2027-01-01T00:00:00Z' } ]

=cut

sub current {
	my ( $self, %opts ) = @_;

	my %search = ( -or => [ { valid_before => undef }, { valid_before => { '>' => \'now()' } } ] );
	$search{user_name} = { -in => $opts{users} } if ref( $opts{users} ) eq 'ARRAY';
	my $key_rows = $self->{schema}->resultset('UserKey')->search(
		\%search,
		{
			order_by  => [ 'user_name', 'id' ],
			'+select' => [ \q{to_char( valid_before AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"' )} ],
			'+as'     => ['valid_before_utc'],
		}
	);

	my @keys;
	while ( my $row = $key_rows->next ) {
		push(
			@keys,
			{
				user         => $row->user_name,
				public_key   => $row->public_key,
				valid_before => $row->get_column('valid_before_utc'),
			}
		);
	} ## end while ( my $row = $key_rows->next )

	return \@keys;
} ## end sub current

=head2 allowed_signers

Renders the keys L</current> returns as an OpenSSH allowed signers
file, one L<Crypt::JSON::Sign/signers_line> each.

- users :: Optional array ref of user names to only include.

    print $keys->allowed_signers( users => [ 'jdoe', 'asmith' ] );
    # jdoe ssh-ed25519 AAAAC3...

=cut

sub allowed_signers {
	my ( $self, %opts ) = @_;

	my $signer  = Crypt::JSON::Sign->new;
	my $signers = '';
	foreach my $key ( @{ $self->current(%opts) } ) {
		$signers .= $signer->signers_line(
			principal    => $key->{user},
			public_key   => $key->{public_key},
			valid_before => $key->{valid_before}
		);
	}

	return $signers;
} ## end sub allowed_signers

# _take_challenge
#
# Uses up a challenge, checking it is for this user and action and that
# the signature over it is from the key it is for.
#
# Args...
#   - id :: The challenge ID.
#   - user :: The user name.
#   - action :: 'add' or 'remove'.
#   - signature :: The signature over the challenge.
#
# Returns the challenge hash ref, with challenge, action, user,
# public_key, key, and expires. For add, key is the key_info hash ref.
# For remove, it is { fingerprint => ... } from the challenge. Dies if
# it is unknown, expired, for another user or action, or the signature
# is not from the key.
#
# Example...
#   my $challenge = $self->_take_challenge( $id, 'jdoe', 'add', $signature );
sub _take_challenge {
	my ( $self, $id, $user, $action, $signature ) = @_;

	$user = _user($user);
	my $challenge;
	if ( defined($id) && !ref($id) ) {
		$challenge = delete( $self->{challenges}{$id} );
	}
	if ( !defined($challenge) || $challenge->{expires} < time ) {
		die("no such challenge, it may have expired or been used, ask for another\n");
	}
	if ( $challenge->{user} ne $user || $challenge->{action} ne $action ) {
		die("the challenge was not for this\n");
	}
	my $signer = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::KEY_NAMESPACE );
	$signer->check_with_key( $challenge->{challenge}, $signature, $challenge->{public_key} );
	if ( $action eq 'remove' ) {
		my $decoded = JSON->new->decode( $challenge->{challenge} );
		$challenge->{key} = { fingerprint => $decoded->{fingerprint} };
	}

	return $challenge;
} ## end sub _take_challenge

# _user
#
# Checks there is a user name, as keys are kept under one.
#
# Args...
#   - user :: The user name, from the socket peer.
#
# Returns the user name. Dies if there is none.
#
# Example...
#   my $user = _user( $ctx->username );
sub _user {
	my ($user) = @_;

	if ( !defined($user) || ref($user) || $user eq '' ) {
		die("keys are kept under a user name, and this user has none\n");
	}

	return $user;
}

1;
