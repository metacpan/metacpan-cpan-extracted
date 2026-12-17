package Monitoring::Sneck::DangerNoodle::App::Command::key;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw(read_file);
use Monitoring::Sneck::DangerNoodle::App -command;
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::key - manage the SSH keys you sign jobs with

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle key list [-a] [-u <user>]
    dangernoodle key add [--key <fingerprint|comment>|--key-path <file>] [-c <comment>] [--valid-before <time>]
    dangernoodle key remove [<fingerprint|id>] [--key <fingerprint|comment>|--key-path <file>]
    dangernoodle key remove <fingerprint|id> --force
    dangernoodle key history <fingerprint|id>
    dangernoodle key export [-u <user>]

=head1 DESCRIPTION

Keeps the public SSH keys you sign jobs with, under your user name.
Anyone may add and remove their own. Adding or removing one first signs
a challenge from the daemon with it, via C<ssh-keygen -Y sign> under the
C<dangernoodle-key> namespace, to prove you hold it.

The key is one in ssh-agent, so the private key need not be on this
machine. With one loaded, that is it. With more, --key picks it by its
SHA256 fingerprint or comment, as C<ssh-add -L> shows them, as does
C<DANGERNOODLE_SIGNING_KEY>. Without an agent, --key-path names a key
file, its C<.pub> beside it. Keys must be Ed25519 or ECDSA, or RSA of
3072 bits or more.

-c sets a comment, by default the one on the key. --valid-before takes
anything PostgreSQL takes as a time, after which the key stops counting.

remove without --force removes the key named by fingerprint or ID, or
failing that the key picked as for add, proving it with that key. --force
removes any key without proof, for lost or stolen ones, and needs
key.admin.

list shows your own keys, -an everyone's, and -u those of the users
given. -a and -u need key.list. export prints them as an OpenSSH allowed
signers file, each key under its user name, to hand out to agents. It needs key.list.

With C<signing_keys: table> in the daemon config, job signatures only
count if made with one of the signer's keys here. Agents still only
trust their own C<allowed_signers> file. See
L<Monitoring::Sneck::DangerNoodle/SIGNED JOBS>.

    dangernoodle key add
    dangernoodle key add --key yubikey -c 'yubikey'
    dangernoodle key export > allowed_signers

=cut

sub abstract { return 'manage the SSH keys you sign jobs with' }

sub usage_desc { return '%c key <list|add|remove|history|export> [fingerprint|id] %o' }

sub opt_spec {
	return (
		[ 'key=s',          'fingerprint or comment of the key in ssh-agent, for add and remove' ],
		[ 'key-path=s',     'key file to use instead of ssh-agent, for add and remove' ],
		[ 'comment|c=s',    'comment, for add, default the one on the key' ],
		[ 'valid-before=s', 'time the key stops counting, for add' ],
		[ 'force',          'remove without proof, needs key.admin, for remove' ],
		[ 'all|a',          'every user\'s keys, for list' ],
		[ 'user|u=s@',      'users, for list and export' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		add     => 'action_add',
		remove  => 'action_remove',
		history => 'action_history',
		export  => 'action_export',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	return {
		key            => [ 'add', 'remove' ],
		'key-path'     => [ 'add', 'remove' ],
		comment        => ['add'],
		'valid-before' => ['add'],
		force          => ['remove'],
		all            => ['list'],
		user           => [ 'list', 'export' ],
	};
} ## end sub option_actions

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_names {
	return { user => 'local-user' };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		remove  => 'key',
		history => 'key',
	};
}

# _signing_key
#
# Works out which key to use and gets its public key.
#
# Args...
#   - opt :: The options, for key and key_path.
#
# Returns a list of the key, as signing_key in
# Monitoring::Sneck::DangerNoodle::App::Command gives it, a hash ref for
# a key in ssh-agent or the path of a key file, and the public key text,
# an authorized_keys style line with its comment. Dies if there is no key,
# or, for a key file, no .pub beside it.
#
# Example...
#   my ( $signing_key, $public_key ) = $self->_signing_key($opt);
#   # ( { fingerprint => 'SHA256:...', comment => 'jdoe@laptop', ... }, "ssh-ed25519 AAAAC3... jdoe@laptop\n" )
sub _signing_key {
	my ( $self, $opt ) = @_;

	my $signing_key = $self->signing_key($opt);
	if ( ref($signing_key) eq 'HASH' ) {
		my $public_key = $signing_key->{public_key};
		if ( defined( $signing_key->{comment} ) && $signing_key->{comment} ne '' ) {
			$public_key .= ' ' . $signing_key->{comment};
		}
		return ( $signing_key, $public_key . "\n" );
	}

	my $public_file = $signing_key . '.pub';
	if ( $signing_key =~ /\.pub\z/ ) {
		$public_file = $signing_key;
	}
	my $public_key = read_file( $public_file, err_mode => 'quiet' );
	if ( !defined($public_key) ) {
		die( 'failed to read the public key ' . $public_file . ': ' . $OS_ERROR . "\n" );
	}

	return ( $signing_key, $public_key );
} ## end sub _signing_key

# _prove
#
# Gets a challenge for a key and signs it with it.
#
# Args...
#   - signing_key :: The key, a hash ref for one in ssh-agent or a path.
#   - args :: Hash ref of the key.challenge args.
#
# Returns a hash ref of challenge_id and signature, for key.add or
# key.remove. Dies if the challenge is refused or signing fails.
#
# Example...
#   my $proof = $self->_prove( $signing_key, { action => 'add', public_key => $public_key } );
sub _prove {
	my ( $self, $signing_key, $args ) = @_;

	my $challenge = $self->call( 'key.challenge', $args );
	my $signer    = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::KEY_NAMESPACE );
	my $signature = $signer->sign_string( $challenge->{challenge}, $signing_key );

	return { challenge_id => $challenge->{id}, signature => $signature };
}

sub action_list {
	my ( $self, $opt ) = @_;

	my %args;
	$args{all}   = 1                                 if $opt->{all};
	$args{users} = $self->split_list( $opt->{user} ) if defined( $opt->{user} );
	$self->print_table(
		columns => [
			'id',      'user_name',    'fingerprint', 'key_type', 'bits', 'comment',
			'expired', 'valid_before', 'added_by',    'ctime'
		],
		rows => $self->call( 'key.list', \%args )->{rows},
	);

	return;
} ## end sub action_list

sub action_add {
	my ( $self, $opt ) = @_;

	my ( $signing_key, $public_key ) = $self->_signing_key($opt);
	my $args = $self->_prove( $signing_key, { action => 'add', public_key => $public_key } );
	$args->{comment}      = $opt->{comment}      if defined( $opt->{comment} );
	$args->{valid_before} = $opt->{valid_before} if defined( $opt->{valid_before} );

	my $result = $self->call( 'key.add', $args );
	if ( $self->json_mode ) {
		$self->print_json($result);
	} else {
		my $row   = $result->{row};
		my $until = '';
		if ( defined( $row->{valid_before} ) ) {
			$until = ', until ' . $row->{valid_before};
		}
		print 'added ' . $row->{key_type} . ' key ' . $row->{fingerprint} . ' for ' . $row->{user_name} . $until . "\n";
	}

	return;
} ## end sub action_add

sub action_remove {
	my ( $self, $opt, $key ) = @_;

	my $result;
	if ( $opt->{force} ) {
		$result = $self->call( 'key.remove', { key => $self->need_arg( $key, 'key fingerprint or ID' ), force => 1 } );
	} else {
		my ( $signing_key, $public_key ) = $self->_signing_key($opt);
		my $signer = Crypt::JSON::Sign->new;
		$key //= $signer->key_info($public_key)->{fingerprint};
		$result = $self->call( 'key.remove', $self->_prove( $signing_key, { action => 'remove', key => $key } ) );
	}
	$self->print_json_or( $result, 'removed key ' . $result->{removed} . "\n" );

	return;
} ## end sub action_remove

sub action_history {
	my ( $self, $opt, $key ) = @_;

	$self->print_history( $self->call( 'key.history', { key => $self->need_arg( $key, 'key fingerprint or ID' ) } ) );

	return;
}

sub action_export {
	my ( $self, $opt ) = @_;

	my %args;
	$args{users} = $self->split_list( $opt->{user} ) if defined( $opt->{user} );
	my $result = $self->call( 'key.export', \%args );
	$self->print_json_or( $result, $result->{allowed_signers} );

	return;
} ## end sub action_export

1;
