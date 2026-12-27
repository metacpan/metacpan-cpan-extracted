package TailRun;

use 5.010;
use strict;
use warnings;
use Exporter   qw( import );
use File::Temp qw( tempdir );
use POE        qw( Wheel::ExtendedFollowTail );

our @EXPORT = qw( $dir append inode_of tail_run );

our $dir = tempdir( 'CLEANUP' => 1 );

# adds text to a file as a daemon would, in one write
sub append {
	my ( $file, $text ) = @_;

	open( my $fh, '>>', $file ) || die( $file . '... ' . $! );
	syswrite( $fh, $text );
	close($fh);
	return;
}

sub inode_of { return ( stat( $_[0] ) )[1]; }

# runs a wheel through a list of steps in a session of its own, each called
# with a hash ref of tail, the wheel, and got, what it has sent since the last
# step. a step is a code ref, or a array ref of a code ref and what to wait for
# ahead of it, a sub handed the same hash that is true once it can go on
#
# got is a array ref of what came, each a string...
#   line FILE LINE, reset FILE, error FILE OPERATION, idle FILE,
#   follow FILE OFFSET, unfollow FILE
# with the file less the directory of the tests
sub tail_run {
	my ( $args, @steps ) = @_;

	my %run = ( 'got' => [], 'ids' => {} );
	my $sent = sub {
		my ( $what, $id, $file, @rest ) = @_;
		$run{ids}{$id} = 1;
		$file =~ s/^\Q$dir\E\///;
		push( @{ $run{got} }, join( ' ', $what, $file, map { $_ // 'undef' } @rest ) );
		return;
	};
	my $tries = 0;
	POE::Session->create(
		'inline_states' => {
			'_start' => sub {
				$_[KERNEL]->alias_set('tail_run');
				$run{tail} = POE::Wheel::ExtendedFollowTail->new(
					'InputEvent'     => 'line',
					'ResetEvent'     => 'reset',
					'ErrorEvent'     => 'error',
					'FollowEvent'    => 'follow',
					'UnfollowEvent'  => 'unfollow',
					'PollInterval'   => 0.05,
					'RescanInterval' => 0.2,
					%{$args},
				);
				$_[KERNEL]->yield('step');
			},
			'step' => sub {
				if ( !@steps ) {
					delete( $run{tail} );
					$_[KERNEL]->alias_remove('tail_run');
					return;
				}
				my ( $step, $ready ) = ref( $steps[0] ) eq 'ARRAY' ? @{ $steps[0] } : ( $steps[0] );
				if ( defined($ready) && !$ready->( \%run ) && $tries++ < 100 ) {
					$_[KERNEL]->delay( 'step' => 0.05 );
					return;
				}
				# whatever else is on its way as well
				if ( defined($ready) && $tries < 1000 ) {
					$tries = 1000;
					$_[KERNEL]->delay( 'step' => 0.15 );
					return;
				}
				$tries = 0;
				shift(@steps);
				$step->( \%run );
				$run{got} = [];
				$_[KERNEL]->yield('step');
			},
			'line'     => sub { $sent->( 'line',     @_[ ARG1, ARG2, ARG0 ] ); },
			'reset'    => sub { $sent->( 'reset',    @_[ ARG0, ARG1 ] ); },
			'idle'     => sub { $sent->( 'idle',     @_[ ARG0, ARG1 ] ); },
			'error'    => sub { $sent->( 'error',    @_[ ARG3, ARG4, ARG0 ] ); },
			'follow'   => sub { $sent->( 'follow',   @_[ ARG0, ARG1, ARG2 ] ); },
			'unfollow' => sub { $sent->( 'unfollow', @_[ ARG0, ARG1 ] ); },
		}
	);
	POE::Kernel->run;

	return \%run;
} ## end sub tail_run

1;
