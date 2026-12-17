package Monitoring::Sneck::DangerNoodle::Agent::App::Command::sneck;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;
use File::Spec;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::sneck - shows or pushes the sneck results

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle [-b <base dir>] sneck [-p]

=head1 DESCRIPTION

Shows where the sneck cache is, how old it is, and when it was last
sent. With -p, sends it to the endpoint now, even if unchanged or
stale.

=cut

sub abstract { return 'show or push the sneck results' }

sub usage_desc { return '%c sneck %o' }

sub opt_spec {
	return ( [ 'push|p', 'send it to the endpoint now' ], );
}

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	my $agent = $self->agent;

	if ( $opt->{push} ) {
		eval { $agent->push_sneck( force => 1 ); };
		if ($EVAL_ERROR) {
			print STDERR $EVAL_ERROR;
			exit 1;
		}
		return;
	}

	my $state      = $agent->agent_state;
	my $cache_file = $state->{sneck_cache} // '/var/cache/sneck.cache';
	my @cache_stat = stat($cache_file);
	my $mtime      = $cache_stat[9];
	my $stale      = $state->{sneck_stale} // 3600;
	print 'cache: ' . $cache_file . "\n";
	if ( defined($mtime) ) {
		my $modified = 'modified: ' . ( time - $mtime ) . ' seconds ago';
		if ( time - $mtime > $stale ) {
			$modified .= ', stale, so not sent';
		}
		print $modified . "\n";
	} else {
		print "modified: missing\n";
	}
	my $push = 'on';
	if ( defined( $state->{sneck} ) && !$state->{sneck} ) {
		$push = 'off';
	}
	print 'push: ' . $push . "\n";

	my $sent = eval {
		Monitoring::Sneck::DangerNoodle::Agent::load_state(
			File::Spec->catfile( $agent->{base_dir}, 'sneck.json' ) );
	};
	my $last_sent = 'never';
	if ( defined($sent) ) {
		$last_sent = ( time - $sent->{sent} ) . ' seconds ago';
	}
	print 'last sent: ' . $last_sent . "\n";

	return;
} ## end sub execute

1;
