package App::Baphomet::App::Command::start;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use App::Baphomet::App -command;
use App::Baphomet         ();
use App::Baphomet::Config qw( pidfile_or_daemonize );
use Log::Drek 'log_drek', { ident => 'baphomet' };

=head1 NAME

App::Baphomet::App::Command::start - Start the manager and a galla for every configured kur.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    baphomet start
    baphomet start --foreground
    baphomet start --config /usr/local/etc/baphomet/config.toml

=head1 DESCRIPTION

Starts the Baphomet manager, which in turn spawns a galla for every kur
in the config. It daemonizes unless C<--foreground> is passed, and the
PID file is removed when the manager exits, a failed start included.
With C<--foreground> what the manager logs, which has what the gallas put
on STDERR in it, is printed to STDERR as well. With STDERR gone once
daemonized, a failure to start is logged to syslog as well as rethrown.

=head1 METHODS

Standard L<App::Cmd::Command> methods... abstract, description, usage_desc,
opt_spec, validate_args, and execute.

=cut

# the subs below with out a comment block are App::Cmd::Command hooks the
# framework calls... abstract and description for the help, usage_desc and
# opt_spec for the usage line and option parsing, validate_args to vet the
# args ahead of execute, and execute for the work itself. their contract is
# App::Cmd's, so they are not documented one by one here

sub abstract { return 'start the manager and a galla for every configured kur' }

sub description { return 'Start the manager, daemonizing unless told otherwise.'; }

sub usage_desc { return '%c start %o'; }

sub opt_spec {
	return (
		[ 'config=s',     'path of the config file', { default => '/usr/local/etc/baphomet/config.toml' } ],
		[ 'foreground|f', 'do not daemonize' ],
	);
}

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	if ( @{$args} ) {
		$self->usage_error('start does not take any args');
	}

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	# someone is likely watching. only for the manager, as it already logs what a
	# galla puts on STDERR, so one that did this would be logged twice over
	if ( $opt->foreground ) {
		Log::Drek::also_print(1);
	}

	my $baphomet = App::Baphomet->new( 'config' => $opt->config );

	pidfile_or_daemonize( $baphomet->pid_path, $opt->foreground );

	# daemonized, STDERR is gone, so a death in here would otherwise be
	# wholly silent... a start that leaves nothing behind but a stale PID
	# file. syslog is the only place left to say it, and the PID file is
	# cleared either way so the next start does not race a dead PID
	eval { $baphomet->start_server; };
	my $died = $@;

	unlink( $baphomet->pid_path ) if -e $baphomet->pid_path;

	if ($died) {
		# the die prints it, so printing it here as well would have it twice
		Log::Drek::also_print(0);
		log_drek( 'err', 'the manager failed to start... ' . $died );
		die($died);
	}

	return;
} ## end sub execute

1;
