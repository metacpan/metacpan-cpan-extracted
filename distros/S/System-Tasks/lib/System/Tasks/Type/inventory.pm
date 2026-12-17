package System::Tasks::Type::inventory;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English       qw(-no_match_vars);
use JSON          ();
use Time::HiRes   qw(time);
use System::Tasks qw(write_output);

=head1 NAME

System::Tasks::Type::inventory - inventory tasks, writing out the host's inventory

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Changes nothing, so has nothing to confirm.
our $NO_CONFIRM = 1;

# If set, a coderef that makes the report in place of
# System::InvAndConf->collect, see REPORT in the POD.
our $REPORT;

=head1 SYNOPSIS

    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'inventory',
            job_details => { skip => ['network.arp'], oslvms => ['packages'] },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Collects the host's inventory with L<System::InvAndConf/collect>, of
every area installed, see L<System::InvAndConf/register_installed>, and
writes it to stdout as canonical JSON.

The job details are...

- skip :: Array ref of the paths not to collect, on the host or inside
OSLVMs, such as C<host.fru> or C<network.arp>. Default :: none

- oslvms :: Array ref of the paths to also collect inside jails and
containers, such as C<packages> or C<users>. Default :: none

- options :: Hash ref of areas to hash refs of their options, those of a
part under its key, for the host and inside OSLVMs alike, such as
C<< { storage => { zfs => { ignore => ['zroot/tmp/**'] } } } >>.
Default :: none

It changes nothing on the host to put back, so a C<confirm> window is
refused, making the task errored.

=head1 REPORT

C<$System::Tasks::Type::inventory::REPORT> may be set to a coderef that
makes the report instead, for a caller that wants its own layout. It is
called with the task hash ref and returns the report hash ref, or dies.

    $System::Tasks::Type::inventory::REPORT = sub {
        my ($task) = @_;
        return { hostname => 'web-01', packages => [] };
    };

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>. Dies if a job detail is
not of the type above. It fails with exit 1 if collecting dies.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $details = $task->{job_details} // {};
	foreach my $key (qw(skip oslvms)) {
		if ( defined( $details->{$key} ) && ref( $details->{$key} ) ne 'ARRAY' ) {
			die( 'inventory ' . $key . ' is not a array' . "\n" );
		}
	}
	if ( defined( $details->{options} ) && ref( $details->{options} ) ne 'HASH' ) {
		die( 'inventory options is not a hash' . "\n" );
	}

	my $start_time = time;
	my $report     = eval {
		if ( defined($REPORT) ) {
			return $REPORT->($task);
		}
		require System::InvAndConf;
		System::InvAndConf->register_installed;
		my $options = $details->{options} // {};
		return System::InvAndConf->collect(
			%{$options},
			skip   => $details->{skip}   // [],
			oslvms => $details->{oslvms} // [],
			oslvm  => $options,
		);
	};
	if ( !defined($report) ) {
		write_output( $out, 'stderr', $EVAL_ERROR || "unknown error\n" );
		return { state => 'failed', exit => 1, start_time => $start_time, end_time => time };
	}
	write_output( $out, 'stdout', JSON->new->utf8->canonical(1)->encode($report) );

	return { state => 'ok', exit => 0, start_time => $start_time, end_time => time };
} ## end sub run

1;
