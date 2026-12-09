package Monitoring::Sneck::Checks::delay;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';
use Time::HiRes ();

=head1 NAME

Monitoring::Sneck::Checks::delay - holds another check's non-OK state until they last a while

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    www|perl:delay -d 600 -- perl:http -H www.example.org -S -w 1 -c 2
    nfs|perl:delay -r 12 -s 10 -- /usr/local/libexec/nagios/check_nfs -H nfs1

    sneck_check delay -d 3600 -- perl:ping -H www.example.org

=head1 DESCRIPTION

Runs the check given after --, and reports it as OK until it has been
something other than OK for --delay seconds, or --runs intervals. Its
output follows the line saying it is being held. Once held long enough,
its code and output are passed through as they are, as is any OK.

A check given as perl:$name is run in process, the same as sneck does,
and anything else is run as a command, with its exit code used.

WARNING, CRITICAL, and UNKNOWN all start the timer, and going from one
to another does not restart it. One OK does. The timer starts at the
first run that is not OK, so with sneck running every 300 seconds,
--delay 600 is reported on the third run in a row that is not OK. Runs
drift by a few seconds, which --slack covers.

When it started is kept in a state file, see
L<Monitoring::Sneck::Checks::base/read_state>, named from a hash of
what is after --, so changing that starts the timer over.

The check after -- gets the time this is run with, less a second. If
it times out, that is UNKNOWN, and held like any other. Not being able
to load or run it is UNKNOWN straight away, as a typo should not wait.
delay can not be put in delay.

=head1 OPTIONS

- -d, --delay :: Seconds it must not be OK for before that is reported.

- -r, --runs :: Delay for this many intervals. Either it or --delay is
required, but not both.

- -i, --interval :: Seconds between runs, for --runs.
Default :: 300

- -s, --slack :: Seconds less than the delay that is still taken as
the delay, for runs that drift.
Default :: 0

=cut

sub option_spec { return ( 'delay|d=i', 'runs|r=i', 'interval|i=i', 'slack|s=i' ) }

sub defaults { return { interval => 300, slack => 0 } }

=head1 METHODS

=head2 parse_args

Splits the args at the first --, keeping what is after it as the check
to run, and parses the rest as usual. See
L<Monitoring::Sneck::Checks::base/parse_args>.

=cut

sub parse_args {
	my ( $self, $args ) = @_;

	# a string is split up front, as the -- in it has to be found before Getopt::Long sees it, using
	# the same shellwords Getopt::Long would, after the same quote check base does
	if ( !ref($args) ) {
		die("args have unbalanced quotes\n") if !$self->quotes_balanced($args);
		require Text::ParseWords;
		$args = [ Text::ParseWords::shellwords($args) ];
	}
	my @own = @{$args};
	my @wrapped;
	foreach my $index ( 0 .. $#own ) {
		next if $own[$index] ne '--';
		@wrapped = @own[ $index + 1 .. $#own ];
		@own     = @own[ 0 .. $index - 1 ];
		last;
	}
	$self->{wrapped} = \@wrapped;

	return $self->SUPER::parse_args( \@own );
} ## end sub parse_args

=head2 validate

Checks --delay or --runs is given, but not both, the numbers make
sense, and there is a check after --, which is not delay.

=cut

sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	if ( defined( $options->{delay} ) == defined( $options->{runs} ) ) {
		push( @problems, 'one of --delay or --runs is required, but not both' );
	}
	foreach my $name ( 'delay', 'runs', 'interval' ) {
		if ( defined( $options->{$name} ) && $options->{$name} < 1 ) {
			push( @problems, '--' . $name . ' must be 1 or more' );
		}
	}
	my $delay = $self->delay_seconds($options);
	if ( $options->{slack} < 0 ) {
		push( @problems, '--slack must be 0 or more' );
	} elsif ( !defined( $problems[0] ) && $options->{slack} >= $delay ) {
		push( @problems, '--slack must be under the delay, ' . $delay . ' seconds' );
	}
	if ( !defined( $self->{wrapped}[0] ) ) {
		push( @problems, 'a check to run must be given after --' );
	} elsif ( $self->{wrapped}[0] eq 'perl:delay' ) {
		push( @problems, 'delay can not run delay' );
	}

	return @problems;
} ## end sub validate

=head2 delay_seconds

Returns the delay in seconds, --delay, or --runs times --interval, or
undef if neither is given.

- options :: Hash ref of options, those parsed if not given.

    my $delay = $check->delay_seconds;
    # 3600 for -r 12, with the default --interval

=cut

sub delay_seconds {
	my ( $self, $options ) = @_;

	$options //= $self->{options};
	return $options->{delay}                       if defined( $options->{delay} );
	return $options->{runs} * $options->{interval} if defined( $options->{runs} );

	return undef;
}

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	my @wrapped = @{ $self->{wrapped} };
	require Digest::SHA;
	my $file
		= $Monitoring::Sneck::Checks::base::STATE_DIR
		. '/delay-'
		. Digest::SHA::sha256_hex( join( "\0", @wrapped ) ) . '.json';
	my $state = $self->read_state($file);
	return $self->finish( $self->UNKNOWN, 'can not read the state in ' . $file ) if !defined($state);

	# The alarm run set is taken down while the wrapped check runs, so it can be given a timeout of its
	# own, a second under what is left, leaving time to save the state and report. What is left is put
	# back after. Called outside of run there is no alarm, and none is put back, as it would go off later
	# with nothing to catch it.
	my $left = Time::HiRes::alarm(0);
	# what is left is a hair under what was set by the time it is read, so it is rounded to tenths
	my $wrapped_timeout = sprintf( '%.1f', ( $left > 0 ? $left : $self->{run_timeout} ) - 1 ) + 0;
	$wrapped_timeout = 0.5 if $wrapped_timeout < 0.5;
	my $started = Time::HiRes::time();

	# code, stdout, and stderr of the wrapped check, with a code of -1 for one that could not be loaded or run
	my ( $code, $stdout, $stderr );
	if ( $wrapped[0] =~ /\Aperl:(.*)\z/ ) {
		my $name = $1;
		require Monitoring::Sneck::Checks;
		my $return = Monitoring::Sneck::Checks->run(
			check   => $name,
			args    => [ @wrapped[ 1 .. $#wrapped ] ],
			timeout => $wrapped_timeout
		);
		( $code, $stdout, $stderr ) = @{$return}{ 'code', 'stdout', 'stderr' };
	} else {
		my $timed_out = 'timed out after ' . $wrapped_timeout . " seconds\n";
		my ( $exit, $output );
		my $ran = eval {
			local $SIG{ALRM} = sub { die($timed_out) };
			Time::HiRes::alarm($wrapped_timeout);
			( $exit, $output ) = $self->run_command(@wrapped);
			Time::HiRes::alarm(0);
			1;
		};
		Time::HiRes::alarm(0);
		if ($ran) {
			# nagios takes any exit it does not know as UNKNOWN
			( $code, $stdout, $stderr ) = ( ( $exit =~ /\A[0-3]\z/ ? $exit : 3 ), $output, '' );
		} elsif ( $@ eq $timed_out ) {
			( $code, $stdout, $stderr ) = ( 3, '', $wrapped[0] . ' ' . $timed_out );
		} else {
			( $code, $stdout, $stderr ) = ( -1, '', $@ );
		}
	} ## end else [ if ( $wrapped[0] =~ /\Aperl:(.*)\z/ ) ]
	if ( $left > 0 ) {
		my $still_left = $left - ( Time::HiRes::time() - $started );
		Time::HiRes::alarm( $still_left > 0.01 ? $still_left : 0.01 );
	}

	$stdout = $stdout . "\n" if $stdout ne '' && $stdout !~ /\n\z/;
	if ( $code == -1 ) {
		$stderr =~ s/\s+\z//;
		return $self->finish( $self->UNKNOWN, 'could not run ' . $wrapped[0] . ', ' . $stderr );
	}

	my $now = time;
	my %new = ( command => \@wrapped );
	$new{failing_since} = $state->{failing_since} // $now if $code != $self->OK;
	my $problem = $self->write_state( $file, \%new );
	return $self->finish( $self->UNKNOWN, $problem ) if defined($problem);

	my $failing_for = $code == $self->OK ? 0 : $now - $new{failing_since};
	if ( $code == $self->OK || $failing_for >= $self->delay_seconds - $self->opt('slack') ) {
		$self->out($stdout);
		$self->err($stderr);
		return $code;
	}

	$self->finish( $self->OK,
			  'held, '
			. $self->status_name($code) . ' for '
			. $failing_for . ' of '
			. $self->delay_seconds
			. ' seconds' );
	$self->out($stdout);
	$self->err($stderr);

	return $self->OK;
} ## end sub check

1;
