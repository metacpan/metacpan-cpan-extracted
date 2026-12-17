package Monitoring::Sneck::DangerNoodle::App::Command::daemon;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::daemon - start the management daemon

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle daemon [-c <config>]

=head1 DESCRIPTION

Migrates the database and runs the management daemon in the foreground.
-c is the config file, default C<DANGERNOODLE_CONFIG> or
C</usr/local/etc/dangernoodle.yaml>. See
L<Monitoring::Sneck::DangerNoodle::Daemon>.

=cut

sub abstract { return 'start the management daemon' }

sub usage_desc { return '%c daemon %o' }

sub opt_spec {
	return ( [ 'config|c=s', 'config file' ], );
}

sub validate_args {
	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	require Monitoring::Sneck::DangerNoodle;
	require Monitoring::Sneck::DangerNoodle::Daemon;

	my $dn     = Monitoring::Sneck::DangerNoodle->new( config_file => $opt->{config} );
	my $daemon = Monitoring::Sneck::DangerNoodle::Daemon->new( dn => $dn );
	$daemon->run;

	return;
} ## end sub execute

1;
