package Monitoring::Sneck::DangerNoodle::App::Command::migrate;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::migrate - migrate the database

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle migrate [-c <config>]

=head1 DESCRIPTION

Migrates the database to the latest version and prints the version.
Talks to PostgreSQL directly, not via the management daemon, so it must
be able to read the config.

=cut

sub abstract { return 'migrate the database' }

sub usage_desc { return '%c migrate %o' }

sub opt_spec {
	return ( [ 'config|c=s', 'config file' ], );
}

sub validate_args {
	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	require Monitoring::Sneck::DangerNoodle;

	my $dn = Monitoring::Sneck::DangerNoodle->new( config_file => $opt->{config} );
	print 'database at migration version ' . $dn->migrate . "\n";

	return;
} ## end sub execute

1;
