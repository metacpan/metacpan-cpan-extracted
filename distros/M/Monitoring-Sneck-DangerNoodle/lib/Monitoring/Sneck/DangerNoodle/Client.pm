package Monitoring::Sneck::DangerNoodle::Client;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use POE::Component::Server::JSONUnix::BlockingClient;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Client - client for the DangerNoodle management daemon

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Client;

    my $client = Monitoring::Sneck::DangerNoodle::Client->new( socket => '/var/run/dangernoodle/dangernoodle.sock' );

    my $result = $client->call( 'slug.list', {} );
    foreach my $slug ( @{ $result->{rows} } ) {
        print $slug->{name}, "\n";
    }

=head1 METHODS

=head2 new

Connects and authenticates. Dies on failure.

- socket :: The socket path. Default :: C<DANGERNOODLE_SOCKET>, or
/var/run/dangernoodle/dangernoodle.sock

- timeout :: Seconds to wait for each reply. Default :: 120

    my $client = Monitoring::Sneck::DangerNoodle::Client->new( timeout => 30 );

=cut

sub new {
	my ( $blank, %opts ) = @_;

	my $self = {
		socket => $opts{socket} // $ENV{DANGERNOODLE_SOCKET} // '/var/run/dangernoodle/dangernoodle.sock',
		timeout => $opts{timeout} // 120,
	};
	bless $self;

	$self->{client} = eval {
		POE::Component::Server::JSONUnix::BlockingClient->new(
			socket_path => $self->{socket},
			timeout     => $self->{timeout},
		);
	};
	if ( !defined( $self->{client} ) ) {
		die( 'failed to connect to "' . $self->{socket} . '": ' . $EVAL_ERROR );
	}

	my $auth = $self->{client}->authenticate;
	if ( $auth->{status} ne 'ok' ) {
		die( 'failed to authenticate to "' . $self->{socket} . '": ' . ( $auth->{error} // 'unknown error' ) );
	}

	return $self;
} ## end sub new

=head2 call

Runs a command and returns the result hash ref. Dies with the error
from the daemon on failure.

    my $result = $client->call( 'job.show', { id => 4 } );

=cut

sub call {
	my ( $self, $command, $args ) = @_;

	my $response = $self->{client}->call(
		command => $command,
		args    => $args // {},
	);

	if ( $response->{status} ne 'ok' ) {
		my $error = $response->{error} // 'unknown error';
		$error =~ s/\n+\z//;
		die( $error . "\n" );
	}

	return $response->{result};
} ## end sub call

1;
