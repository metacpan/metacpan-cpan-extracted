package Monitoring::Sneck::Checks::freebsd_uma_failures;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::freebsd_uma_failures - checks for FreeBSD kernel memory zones failing allocations

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# vmstat. Set by tests.
our $VMSTAT = '/usr/bin/vmstat';

# Zones whose allocations fail as a matter of course, as they are made without waiting and have a
# fallback, left out unless --all is given.
our @DEFAULT_EXCLUDES = (
	'\A[0-9]+ Bucket\z',          # per CPU caches of the other zones, done without when not had
	'\Avm pgcache\z',             # the page cache, which falls back to the page allocator
	'\Abuffer arena-[0-9]+\z',    # buffer cache KVA, which falls back to freeing buffers
	'\Avmem btag\z',              # vmem boundary tags, which fall back to a reserve
	'\Aclpbuf\z',                 # cluster I/O pbufs, which fall back to unclustered I/O
);

=head1 SYNOPSIS

    uma_failures|perl:freebsd_uma_failures
    uma_pf|perl:freebsd_uma_failures -z '^pf ' -c 0
    uma_everything|perl:freebsd_uma_failures -a

=head1 DESCRIPTION

Counts the allocations each of the kernel's UMA memory zones has
failed since the last run, going by vmstat -z --libxo json. A zone at
its limit, such as pf states, sockets, or vnodes, fails allocations,
and what wanted the memory does without, as a dropped connection or a
new state not being made.

Some zones fail all the time without that meaning anything, and are
left out unless --all is given...

- [0-9]+ Bucket :: The per CPU caches of other zones.

- vm pgcache :: The page cache, which falls back to the page allocator.

- buffer arena-N :: Buffer cache address space, which falls back to
freeing buffers.

- vmem btag :: vmem boundary tags, which fall back to a reserve.

- clpbuf :: Cluster I/O buffers, which fall back to unclustered I/O.

Zones with the same name, as with one for each NUMA domain, are added
up. The counts of every zone are kept in a state file, see
L<Monitoring::Sneck::Checks::base/read_state>, so the first run has
nothing to compare to and is OK. A zone with fewer failures than last
time, as after a reboot, or one that was not there last time, as when
a module was loaded, is only remembered.

- CRITICAL :: Failures over --critical.

- WARNING :: Failures over --warning.

- UNKNOWN :: Not being FreeBSD, vmstat failing or giving JSON without
zones, or the state not being readable or writable.

- OK :: Everything else.

The status line names each zone that failed, with how many times. A
line for each of them follows it, with its limit and how many items it
has in use.

=head1 OPTIONS

- -z, --zone :: A regex zone names must match to be checked. May be
given more than once, matching any is enough.

- -x, --exclude :: A regex for zones to leave out. May be given more
than once.

- -a, --all :: Check the zones left out by default as well.

- -w, --warning :: Range for the failures of all checked zones since
the last run.
Default :: 0

- -c, --critical :: Range for the failures of all checked zones since
the last run.

=cut

sub option_spec { return ( 'zone|z=s@', 'exclude|x=s@', 'all|a', 'warning|w=s', 'critical|c=s' ) }

sub defaults { return { warning => '0' } }

sub ranges { return ( 'warning', 'critical' ) }

# Returns a problem for each --zone or --exclude that is not a valid regex, as base's validate.
sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	foreach my $name ( 'zone', 'exclude' ) {
		foreach my $regex ( @{ $options->{$name} // [] } ) {
			push( @problems, '--' . $name . ' "' . $regex . '" is not a valid regex' ) if !eval { qr/$regex/; 1 };
		}
	}

	return @problems;
} ## end sub validate

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	die( 'not supported on ' . $self->os . "\n" ) if $self->os ne 'freebsd';

	my ( $exit, $output ) = $self->run_command( $VMSTAT, '-z', '--libxo', 'json' );
	return $self->finish( $self->UNKNOWN, $VMSTAT . ' -z exited ' . $exit ) if $exit;
	require JSON;
	my $vmstat = eval { JSON->new->decode($output) };
	my $zones  = eval { $vmstat->{vmstat}{'memory-zone-statistics'}{zone} };
	return $self->finish( $self->UNKNOWN, $VMSTAT . ' -z gave no zones' ) if ref($zones) ne 'ARRAY' || !@{$zones};

	# by name, { fail => 12, limit => 1000, used => 998 }, zones sharing a name added up
	my %by_name;
	foreach my $zone ( @{$zones} ) {
		my $totals = $by_name{ $zone->{name} } //= { fail => 0, limit => 0, used => 0 };
		$totals->{$_} = $totals->{$_} + ( $zone->{$_} // 0 ) foreach ( 'fail', 'limit', 'used' );
	}

	my $file  = $Monitoring::Sneck::Checks::base::STATE_DIR . '/freebsd_uma_failures.json';
	my $state = $self->read_state($file);
	return $self->finish( $self->UNKNOWN, 'can not read the state in ' . $file ) if !defined($state);
	my $problem = $self->write_state( $file, { map { $_ => $by_name{$_}{fail} } keys(%by_name) } );
	return $self->finish( $self->UNKNOWN, $problem ) if defined($problem);

	my @want     = @{ $self->opt('zone') // [] };
	my @excludes = ( @{ $self->opt('exclude') // [] }, ( $self->opt('all') ? () : @DEFAULT_EXCLUDES ) );
	my @checked;
	foreach my $name ( sort( keys(%by_name) ) ) {
		next if @want && !grep { $name =~ /$_/ } @want;
		next if grep           { $name =~ /$_/ } @excludes;
		push( @checked, $name );
	}
	my $zones_checked = scalar(@checked) . ' zone' . ( @checked == 1 ? '' : 's' );
	return $self->finish( $self->OK, 'first check, ' . $zones_checked ) if !%{$state};

	my $failures = 0;
	my @parts;
	my @zone_lines;
	foreach my $name (@checked) {
		my $was = $state->{$name};
		next if !defined($was) || $by_name{$name}{fail} <= $was;
		my $new = $by_name{$name}{fail} - $was;
		$failures = $failures + $new;
		push( @parts, $name . ' ' . $new );
		push( @zone_lines,
				  $name . ', '
				. $new
				. ' failed, '
				. $by_name{$name}{used}
				. ' used, '
				. ( $by_name{$name}{limit} ? 'limit ' . $by_name{$name}{limit} : 'no limit' ) );
	} ## end foreach my $name (@checked)

	$self->perfdata(
		label    => 'failures',
		value    => $failures,
		warning  => $self->opt('warning'),
		critical => $self->opt('critical'),
		min      => 0,
	);
	my $message = $failures . ' failures since the last check in ' . $zones_checked;
	$message = $message . ', ' . join( ', ', @parts ) if defined( $parts[0] );

	return $self->finish( $self->threshold_status( $failures, $self->opt('warning'), $self->opt('critical') ),
		$message, @zone_lines );
} ## end sub check

1;
