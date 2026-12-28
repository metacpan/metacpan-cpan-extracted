package App::Baphomet::App;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use App::Cmd::Setup -app;
use Path::Tiny                                       qw( path );
use POE::Component::Server::JSONUnix::BlockingClient ();

=head1 NAME

App::Baphomet::App - App::Cmd app for the baphomet bin.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use App::Baphomet::App;

    App::Baphomet::App->run;

=head1 DESCRIPTION

L<App::Cmd> app providing the C<baphomet> CLI. See the various
App::Baphomet::App::Command modules for the subcommands.

=head1 METHODS

=head2 global_opt_spec

Global options available to every subcommand.

    -s|--socket :: Path of the manager unix socket. The stop and status
          commands go by the config when it is not given, see
          L</config_socket>.
        Default :: /var/run/baphomet/socket

=cut

sub global_opt_spec {
	return ( [ 'socket|s=s', 'path of the manager unix socket', { default => '/var/run/baphomet/socket' } ], );
}

=head2 manager_call

Makes one blocking call to the baphomet manager over its socket and returns
the result, dying on a connect, auth, or command failure. The manager
speaks the L<POE::Component::Server::JSONUnix> protocol, so every CLI query
rides that dist's own blocking client to the one manager socket rather than
reaching around it to Ereshkigal, the manager being the one that talks to
it.

    - command :: The manager command.

    - args :: Hash ref of its args, or undef for none.

    - socket :: Path of the socket to call it over.
        Default :: the global C<--socket>

    my $result = $self->app->manager_call('status');
    my $result = $self->app->manager_call( 'banished', { 'name' => 'sshd' } );
    my $result = $self->app->manager_call( 'stop', undef, $self->app->config_socket($opt) );

=cut

sub manager_call {
	my ( $self, $command, $args, $socket ) = @_;

	$socket //= $self->global_options->{socket};
	my $client = POE::Component::Server::JSONUnix::BlockingClient->new( 'socket_path' => $socket );

	# the Neti dance, done transparently... it answers ok whether or not
	# the manager gates, so it is always safe to ask
	my $auth = $client->authenticate;
	if ( ( $auth->{status} // '' ) ne 'ok' ) {
		die( 'authenticating to the manager failed... ' . ( $auth->{error} // 'unknown error' ) . "\n" );
	}

	my $response = $client->call( 'command' => $command, ( defined($args) ? ( 'args' => $args ) : () ) );
	if ( ( $response->{status} // '' ) ne 'ok' ) {
		die( 'the manager refused "' . $command . '"... ' . ( $response->{error} // 'unknown error' ) . "\n" );
	}

	return $response->{result};
} ## end sub manager_call

=head2 config_socket

Returns the path of the socket of the manager a config is for, C<socket>
under its C<run_base_dir>, for a command with a C<--config>. A C<--socket>
given on the command line is taken over it.

A C<--config> given on the command line that can not be read or parsed is a
die and not a fall back to the default socket, as what answers there is some
other Baphomet, which a C<stop> would then stop. The default config being
unreadable does fall back to it, a C<stop> often being run with out one.

Only the TOML is parsed, with none of the vetting C<start> does, so a config
wrong in some other way still stops what was started off it.

    - opt :: The options of the command, having a C<config>.

    my $socket = $self->app->config_socket($opt);    # '/var/run/baphomet/socket'

=cut

sub config_socket {
	my ( $self, $opt ) = @_;

	my $global = $self->global_options;
	if ( $global->_specified('socket') ) {
		return $global->{socket};
	}

	my $run_base_dir;
	eval {
		require TOML::Tiny;
		my $config = TOML::Tiny::from_toml( path( $opt->config )->slurp );
		$run_base_dir = $config->{run_base_dir} // '/var/run/baphomet';
		if ( ref($run_base_dir) ne '' || $run_base_dir eq '' ) {
			die("run_base_dir is not a path\n");
		}
		1;
	} or do {
		if ( $opt->_specified('config') ) {
			die(      'can not tell the manager socket from the config "'
					. $opt->config
					. '", name it with -s to go with out... '
					. $@ );
		}
		return $global->{socket};
	};

	return $run_base_dir . '/socket';
} ## end sub config_socket

1;
