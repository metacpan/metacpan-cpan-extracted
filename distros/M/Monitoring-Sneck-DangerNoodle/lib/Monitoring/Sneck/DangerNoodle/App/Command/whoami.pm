package Monitoring::Sneck::DangerNoodle::App::Command::whoami;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::whoami - show who the management daemon sees you as

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle whoami

=head1 DESCRIPTION

Prints the user, UID, groups, and whether you are admin, as the daemon
resolved them.

=cut

sub abstract { return 'show who the management daemon sees you as' }

sub usage_desc { return '%c whoami' }

sub validate_args {
	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	my $result = eval { $self->call( 'whoami', {} ) };
	if ($EVAL_ERROR) {
		print STDERR $EVAL_ERROR;
		exit 1;
	}

	$self->print_row( row => $result, order => [ 'user', 'uid', 'groups', 'admin' ] );

	return;
} ## end sub execute

1;
