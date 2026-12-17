package Monitoring::Sneck::DangerNoodle::App::Command::vuln;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON    ();
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::vuln - known vulnerabilities across instances

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle vuln summary [--id <id>] [--cve <cve>] [-p <package>] [--severity <severity>] [--fixable]
        [--exposure <exposure>|--exposed|--no-exposed|--running]
        [--oslvm <kind/name>] [--image <image>] [--host|--no-host] [<instance filter>]
    dangernoodle vuln list [--id <id>] [--cve <cve>] [-p <package>] [--severity <severity>] [--fixable] [-r]
        [--accepted|--no-accepted] [--overdue|--no-overdue] [--show-cves]
        [--exposure <exposure>|--exposed|--no-exposed|--running]
        [--oslvm <kind/name>] [--image <image>] [--host|--no-host] [<instance filter>]
    dangernoodle vuln mttr [--since <age>] [--id <id>] [--cve <cve>] [-p <package>] [--severity <severity>]
        [--oslvm <kind/name>] [--image <image>] [--host|--no-host] [<instance filter>]
    dangernoodle vuln fix [--id <id>] [--cve <cve>] [-p <package>] [--severity <severity>] [--include-unfixed]
        [--allow-full] [--update-db] [--include-phased] [-n <name>] [-d <description>] [--ticket <ticket id>]
        [--canary <pattern>|--canary-count <count>] [--batch <count>] [--spread-by <hypervisor|chassis|switch|var:NAME>] [--max-failures <count>]
        [--sneckary <pattern>] [--sneckary-timeout <age>] [--run-timeout <secs>] [--dry-run]
        [--exposure <exposure>|--exposed|--no-exposed|--running]
        [--oslvm <kind/name>] [--image <image>] [--host|--no-host] [<instance filter>]

=head1 DESCRIPTION

Shows the known vulnerabilities of installed packages, as agents report
them. On FreeBSD that is C<pkg audit>, against the vulnerability
database the daily security run keeps up to date. On Debian it is
C<debsecan>, only counting ones with a fix out unless the agent says
otherwise, on RHEL like systems C<dnf updateinfo>, on SUSE C<zypper
list-patches>, on Arch C<arch-audit>, and on Gentoo C<glsa-check>. Instances
without any of those are counted as unchecked, not as clean.

If Trivy is installed on an agent, it adds the vulnerabilities of
language packages, such as jars and Python, Node, Go, and Rust packages,
with the file each was found in as the target, and checks OS packages
where there is no other way to, such as on Alpine. Trivy's findings have
a severity and the fixed version.

--id, --cve, -p, and --severity take patterns for the vulnerability ID,
CVE, and package, and severities of critical, high, medium, low, or
unknown, each more than once or comma separated. unknown also matches
findings without a severity. --fixable only shows those with a fixed
version. summary shows each vulnerability and how many instances have
it, worst first. list shows each instance's findings; -r includes ones
no longer reported, and --show-cves adds a cves column, useful where the
ID is not a CVE, such as FreeBSD VuXML IDs.

Each finding has a exposure, from the packages the agent says its
listening sockets and running processes use, their binaries and the
libraries they have loaded...

- listening :: Something listening on a address other than loopback
uses it, the sockets shown in exposed_on.

- local :: Only something listening on loopback does.

- running :: Something running uses it, but nothing listening.

- installed :: Nothing running uses it.

- unknown :: The agent did not say, such as for a language package, an
older agent, or one with C<packages.running> in its C<inventory_skip>.

list puts the most exposed first, summary's exposed column is how many
instances have it listening, and fix fixes the most exposed instances
first, so they fill the first batches. --exposure takes any of those,
--exposed is just listening, --no-exposed everything else, and --running
listening, local, and running.

Each finding has an SLA, how long one of its severity may stay open,
set by the C<vuln_sla_*> config settings, counted from when it was first
reported. One that comes back after being removed keeps its original
start. list shows how long each has been open and if it is overdue,
--overdue showing only those and --no-overdue leaving them out. summary
counts how many instances have each open past its SLA. Findings a
vulnerability exception covers are never overdue.

mttr shows how long findings removed within --since, 90 days by
default, were open, from first reported to removed, per severity and
then per primary group, C<*> being every group: how many, and the mean,
median, and longest. Covered findings are left out, as they were not
fixed. A finding also goes away when its package is removed, or when the
scanner reports it under another ID, so those count as fixed too.
Removed findings are kept for C<prune_inventory> days, which limits how
far back it can go.

Findings a vulnerability exception covers, accepted or not affected, are
left out of summary, which says how many there are. list shows them
with the exception covering them, --accepted showing only those and
--no-accepted leaving them out. See C<dangernoodle vuln-exception>.

fix creates a package_upgrade job to fix the matching findings, run
against just the instances that have them. Only findings that are
present, not covered by a vulnerability exception, and have a fixed
version are used, unless --include-unfixed. Each is mapped to the
installed packages on its instance named the same or built from the
same source package, so a debsecan finding for C<openssl> upgrades
C<libssl3> and C<openssl>. Findings in language packages, such as jars,
and those with no installed package, are left out and listed. -n, -d,
--ticket, --run-timeout, and --sneckary-timeout are as for C<job
create>, -n defaulting to vuln-fix. --canary, --canary-count, --batch,
--spread-by, --max-failures, and --sneckary stage it, the same as for C<job create>,
and --allow-full, --update-db, and --include-phased are the same as
there for package_upgrade. --dry-run shows what it would do, the
packages per instance, what was left out and why, and the Arch
instances that would need --allow-full. When jobs need signing, sign it
via C<job sign>. See
L<Monitoring::Sneck::DangerNoodle::App::Command::job/CREATE>.

Findings inside an instance's OSLVMs, such as jails, are included, with
the OSLVM's C<kind/name> in the oslvm column. --oslvm takes patterns for
it, showing only findings inside matching OSLVMs, and --host shows only
the host's own, --no-host only those inside OSLVMs. summary's oslvms
column counts how many OSLVMs have each. fix upgrades the packages of
findings in jails inside the jail, and leaves out those in other kinds
of OSLVM.

Findings in Docker and Podman containers come from scanning the image
each was made from, shown in the image column. --image takes patterns
for it, so C<< vuln list --image 'redis:*' >> shows what rebuilding that
image would fix. fix leaves these out, saying which image to rebuild.

The instance filter is the same as for C<instance list>.

    dangernoodle vuln summary
    dangernoodle vuln list --cve CVE-2024-6387
    dangernoodle vuln list --overdue --severity critical,high
    dangernoodle vuln list --oslvm 'jail/*' --severity critical
    dangernoodle vuln list --exposed --severity critical,high
    dangernoodle vuln mttr --since 30d -g web
    dangernoodle vuln fix --cve CVE-2024-6387 --canary-count 1 --batch 25% --dry-run

=cut

sub abstract { return 'known vulnerabilities across instances' }

sub usage_desc { return '%c vuln <summary|list|mttr|fix> %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'id=s@',              'vulnerability ID patterns' ],
		[ 'cve=s@',             'CVE patterns' ],
		[ 'package|p=s@',       'package patterns' ],
		[ 'severity=s@',        'severities, critical, high, medium, low, or unknown' ],
		[ 'fixable',            'only those with a fixed version' ],
		[ 'exposure=s@',        'exposures, listening, local, running, installed, or unknown' ],
		[ 'exposed!',           'only those listening, or with --no-exposed, those that are not' ],
		[ 'running',            'only those listening or running' ],
		[ 'oslvm=s@',           'OSLVM patterns, as kind/name such as jail/www, only those inside matching OSLVMs' ],
		[ 'image=s@',           'patterns for the image of the Docker or Podman container they are in' ],
		[ 'host!',              'only the host\'s own, or with --no-host, only those inside OSLVMs' ],
		[ 'overdue!',           'only those open past their SLA, or with --no-overdue, those that are not, for list' ],
		[ 'since=s',            'how far back to count fixed ones, such as 30d, for mttr, default 90d' ],
		[ 'include-unfixed',    'also try findings without a known fixed version, for fix' ],
		[ 'allow-full',         'let OSes that can only do full upgrades, such as Arch, do one, for fix' ],
		[ 'update-db',          'refresh the package database first, for fix' ],
		[ 'include-phased',     'also take updates being phased in, as on Ubuntu, for fix' ],
		[ 'name|n=s',           'job name, for fix, default vuln-fix' ],
		[ 'description|d=s',    'job description, for fix' ],
		[ 'ticket=s',           'ticket ID, for fix' ],
		$class->staging_opt_spec( ', for fix', 1 ),
		[ 'run-timeout=i',      'seconds a task may run, for fix' ],
		[ 'dry-run',            'show what fix would do without doing it' ],
		[ 'removed|r',          'include ones no longer reported, for list' ],
		[ 'show-cves',          'add a cves column, for list' ],
		[
			'accepted!',
			'only those a vulnerability exception covers, or with --no-accepted, those none does, for list'
		],
		$class->filter_opt_spec,
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		summary => 'action_summary',
		mttr    => 'action_mttr',
		fix     => 'action_fix',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = (
		removed     => ['list'],
		accepted    => ['list'],
		overdue     => ['list'],
		'show-cves' => ['list'],
		since       => ['mttr']
	);
	my @fix_options = (
		qw(include-unfixed allow-full update-db include-phased name description ticket run-timeout dry-run),
		$self->staging_options(1)
	);
	foreach my $option (@fix_options) {
		$option_actions{$option} = ['fix'];
	}

	return \%option_actions;
} ## end sub option_actions

# The exposures, as @EXPOSURES in Monitoring::Sneck::DangerNoodle::Daemon, not
# loaded here as it is heavy.
our @EXPOSURES = qw(listening local running installed unknown);

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command. The
# severities are those of @SEVERITIES in Monitoring::Sneck::DangerNoodle::Daemon,
# not loaded here as it is heavy.
sub option_values {
	return { severity => [ 'critical', 'high', 'medium', 'low', 'unknown' ], exposure => [@EXPOSURES] };
}

# _args
#
# Builds the args for vuln.list and vuln.summary.
#
# Args...
#   - opt :: The options.
#
# Returns a hash ref of the instance filter, ids, cves, packages,
# severities, fixable, oslvms, images, host, removed, accepted, overdue,
# and since.
#
# Example...
#   $self->_args($opt);
sub _args {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	foreach my $pair ( [ 'id', 'ids' ], [ 'cve', 'cves' ], [ 'package', 'packages' ] ) {
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $self->split_list( $opt->{$option_name} ) if defined( $opt->{$option_name} );
	}
	$args{severities} = $self->split_list( $opt->{severity} ) if defined( $opt->{severity} );
	$args{oslvms}     = $self->split_list( $opt->{oslvm} )    if defined( $opt->{oslvm} );
	$args{images}     = $self->split_list( $opt->{image} )    if defined( $opt->{image} );
	if ( defined( $opt->{host} ) ) {
		if ( $opt->{host} ) {
			$args{host} = JSON::true();
		} else {
			$args{host} = JSON::false();
		}
	}
	$args{exposure} = $self->split_list( $opt->{exposure} ) if defined( $opt->{exposure} );
	if ( defined( $opt->{exposed} ) ) {
		$args{exposure}
			= $opt->{exposed} ? ['listening'] : [ grep { $_ ne 'listening' } @EXPOSURES ];
	}
	$args{exposure} = [ 'listening', 'local', 'running' ] if $opt->{running};
	$args{fixable}  = JSON::true()                        if $opt->{fixable};
	$args{removed}  = JSON::true()                        if $opt->{removed};
	foreach my $flag (qw(accepted overdue)) {
		next if !defined( $opt->{$flag} );
		if ( $opt->{$flag} ) {
			$args{$flag} = JSON::true();
		} else {
			$args{$flag} = JSON::false();
		}
	}
	$args{since} = $self->parse_age( $opt->{since} ) if defined( $opt->{since} );

	return \%args;
} ## end sub _args

sub action_list {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'vuln.list', $self->_args($opt) );
	my @columns
		= ( 'full_name', 'oslvm', 'image', 'severity', 'exposure', 'package', 'version', 'fixed_version', 'vuln_id' );
	if ( $opt->{show_cves} ) {
		push( @columns, 'cves' );
	}
	push( @columns,
		'exposed_on', 'target',  'source',          'summary', 'present',
		'open',       'overdue', 'exception_state', 'exception_id' );
	my @rows;
	foreach my $vuln ( @{ $result->{rows} } ) {
		my %row = %{$vuln};
		$row{open} = $self->format_age( $vuln->{age} );
		push( @rows, \%row );
	}
	$self->print_table(
		columns => \@columns,
		rows    => \@rows,
		raw     => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_summary {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'vuln.summary', $self->_args($opt) );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	if ( !$self->csv_mode ) {
		print $result->{vulnerable}
			. ' instance(s) with known vulnerabilities, '
			. $result->{checked}
			. ' checked, '
			. $result->{unchecked}
			. ' not checked, '
			. $result->{accepted}
			. ' accepted and '
			. $result->{not_affected}
			. ' not affected finding(s) left out, '
			. $result->{overdue}
			. " overdue\n";
	} ## end if ( !$self->csv_mode )
	$self->print_table(
		columns => [
			'severity', 'instances',     'oslvms', 'overdue', 'exposed', 'vuln_id',
			'package',  'fixed_version', 'cves',   'summary'
		],
		rows => $result->{rows}
	);

	return;
} ## end sub action_summary

sub action_mttr {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'vuln.mttr', $self->_args($opt) );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	print 'fixed within the last ' . $self->format_age( $result->{since} ) . "\n" if !$self->csv_mode;
	my @rows;
	foreach my $mttr_row ( @{ $result->{rows} } ) {
		my %row = %{$mttr_row};
		if ( !defined( $row{group} ) ) {
			$row{group} = '*';
		}
		foreach my $age_column (qw(mean median longest)) {
			$row{$age_column} = $self->format_age( $mttr_row->{$age_column} );
		}
		push( @rows, \%row );
	} ## end foreach my $mttr_row ( @{ $result->{rows} } )
	$self->print_table(
		columns => [ 'severity', 'group', 'fixed', 'mean', 'median', 'longest' ],
		rows    => \@rows,
		raw     => $result->{rows},
	);

	return;
} ## end sub action_mttr

sub action_fix {
	my ( $self, $opt ) = @_;

	my $args = { %{ $self->_args($opt) }, %{ $self->staging_args($opt) } };
	foreach my $flag (qw(include_unfixed allow_full update_db include_phased dry_run)) {
		$args->{$flag} = JSON::true() if $opt->{$flag};
	}
	foreach my $pair (
		[ 'name',         'name' ],
		[ 'description',  'description' ],
		[ 'ticket',       'ticket_id' ],
		[ 'run_timeout',  'run_timeout' ],
		)
	{
		my ( $option_name, $arg_name ) = @{$pair};
		$args->{$arg_name} = $opt->{$option_name} if defined( $opt->{$option_name} );
	} ## end foreach my $pair ( [ 'name', 'name' ], [ 'description'...])

	my $result = $self->call( 'vuln.fix', $args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my @rows;
	foreach my $name ( sort( keys( %{ $result->{packages} } ) ) ) {
		foreach my $package ( @{ $result->{packages}{$name} } ) {
			push( @rows, { full_name => $name, package => $package, exposure => $result->{exposure}{$name} } );
		}
	}
	my $jails = $result->{jails};
	if ( !defined($jails) ) {
		$jails = {};
	}
	foreach my $name ( sort( keys( %{$jails} ) ) ) {
		foreach my $jail ( sort( keys( %{ $jails->{$name} } ) ) ) {
			foreach my $package ( @{ $jails->{$name}{$jail} } ) {
				push(
					@rows,
					{
						full_name => $name,
						oslvm     => 'jail/' . $jail,
						package   => $package,
						exposure  => $result->{exposure}{$name}
					}
				);
			} ## end foreach my $package ( @{ $jails->{$name}{$jail}...})
		} ## end foreach my $jail ( sort( keys( %{ $jails->{$name...}})))
	} ## end foreach my $name ( sort( keys( %{$jails} ) ) )
	# By full name, then OSLVM, the host itself, with none, first.
	@rows = sort {
		my $left_oslvm  = $a->{oslvm} // '';
		my $right_oslvm = $b->{oslvm} // '';
		$a->{full_name} cmp $b->{full_name} || $left_oslvm cmp $right_oslvm
	} @rows;
	if ( $result->{dry_run} ) {
		my $stages = '';
		if ( scalar( @{ $result->{stages} // [] } ) > 1 ) {
			$stages = ' in ' . scalar( @{ $result->{stages} } ) . ' stages';
		}
		print 'dry run, nothing created: would upgrade on '
			. scalar( @{ $result->{targets} } )
			. ' instance(s)'
			. $stages . "\n";
	} else {
		print 'created job ' . $result->{row}{id} . ' with ' . scalar( @{ $result->{tasks} } ) . " task(s)\n";
		if ( $result->{row}{awaiting_signatures} ) {
			print 'its tasks are held until '
				. $result->{row}{signatures_required}
				. " signer(s) sign it, see job sign\n";
		}
	}
	$self->print_table( columns => [ 'full_name', 'oslvm', 'exposure', 'package' ], rows => \@rows );
	if ( defined( $result->{needs_allow_full}[0] ) ) {
		print "\nthese are Arch, which can only do full upgrades, so need --allow-full...\n";
		my @full_upgrade_rows;
		foreach my $name ( @{ $result->{needs_allow_full} } ) {
			push( @full_upgrade_rows, { full_name => $name } );
		}
		$self->print_table(
			columns => ['full_name'],
			rows    => \@full_upgrade_rows
		);
	} ## end if ( defined( $result->{needs_allow_full}[...]))
	if ( defined( $result->{skipped}[0] ) ) {
		print "\nleft out...\n";
		$self->print_table(
			columns => [ 'full_name', 'oslvm', 'image', 'vuln_id', 'package', 'why' ],
			rows    => $result->{skipped}
		);
	}
	if ( $result->{dry_run} && defined( $result->{refused}[0] ) ) {
		die( 'the ACL would refuse ' . scalar( @{ $result->{refused} } ) . " instance(s)\n" );
	}

	return;
} ## end sub action_fix

1;
