package Monitoring::Sneck::DangerNoodle::App;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use App::Cmd::Setup -app;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App - App::Cmd app for dangernoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::App;
    Monitoring::Sneck::DangerNoodle::App->run;

=head1 DESCRIPTION

See L<dangernoodle> for usage, the global options, and the environment.

=cut

sub global_opt_spec {
	return (
		[ 'help|h',     'show help' ],
		[ 'socket|S=s', 'management daemon socket' ],
		[ 'json|j',     'print the raw result as JSON' ],
		[ 'csv',        'print tables as CSV' ],
	);
}

# get_command
#
# Wraps App::Cmd's get_command so --help or -h works anywhere on the
# command line, not just before the command name, where App::Cmd looks
# for it. Every --help or -h before -- is removed and one --help is put
# in front, which App::Cmd turns into the help command for the rest.
#
# Args...
#   - args :: The command line args, as in @ARGV.
#
# Returns what App::Cmd's get_command does, the command name, the global
# options hash ref, and the remaining args.
#
# Example...
#   # 'slug', 'list', '--help' is handled as 'help', 'slug', 'list'
#   my ( $command, $opt, @rest ) = $app->get_command( 'slug', 'list', '--help' );
sub get_command {
	my ( $self, @args ) = @_;

	my @kept;
	my $help = 0;
	while (@args) {
		my $arg = shift(@args);
		if ( $arg eq '--' ) {
			push( @kept, $arg, @args );
			last;
		}
		if ( $arg eq '--help' || $arg eq '-h' ) {
			$help = 1;
			next;
		}
		push( @kept, $arg );
	} ## end while (@args)
	if ($help) {
		unshift( @kept, '--help' );
	}

	return $self->SUPER::get_command(@kept);
} ## end sub get_command

1;
