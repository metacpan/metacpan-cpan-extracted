package Monitoring::Sneck::DangerNoodle::Agent::App::Command::fatpack;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::Agent::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::App::Command::fatpack - builds a single file agent_dangernoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    agent_dangernoodle fatpack [-o <output>] [-I <dir>]... [--min-perl <version>]

=head1 DESCRIPTION

Builds a single file agent_dangernoodle from the agent and System::InvAndConf
found in C<@INC>, packing in every pure Perl module they need that is not core.
Needs L<App::FatPacker>. See L<Monitoring::Sneck::DangerNoodle::Agent::FatPack>.

=cut

sub abstract { return 'build a single file agent_dangernoodle' }

sub usage_desc { return '%c fatpack %o' }

sub opt_spec {
	return (
		[ 'output|o=s',   'where to write it', { default => 'agent_dangernoodle.fat' } ],
		[ 'include|I=s@', 'look here for modules before @INC, repeatable' ],
		[ 'min-perl=s',   'oldest perl it should run on', { default => '5.022' } ],
	);
}

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	$self->usage_error('takes no args') if defined( $args->[0] );

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	require Monitoring::Sneck::DangerNoodle::Agent::FatPack;
	my $built = eval {
		Monitoring::Sneck::DangerNoodle::Agent::FatPack::build(
			output       => $opt->{output},
			include_dirs => $opt->{include} // [],
			min_perl     => $opt->{min_perl},
		);
	};
	if ( !defined($built) ) {
		print STDERR $EVAL_ERROR;
		exit 1;
	}

	print 'wrote '
		. $built->{output} . ', '
		. $built->{bytes}
		. ' bytes, '
		. $built->{packed}
		. ' modules packed' . "\n";
	print 'the host needs: ' . join( ', ', @{ $built->{host_needs} } ) . "\n";
	if ( @{ $built->{not_core_at_min} } ) {
		print 'not core in perl '
			. $opt->{min_perl}
			. ', so needed there: '
			. join( ', ', @{ $built->{not_core_at_min} } ) . "\n";
	}

	return;
} ## end sub execute

1;
