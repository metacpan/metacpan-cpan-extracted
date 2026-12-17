package Monitoring::Sneck::DangerNoodle::App::Command::cmdb;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English  qw(-no_match_vars);
use JSON     ();
use YAML::XS ();
use Monitoring::Sneck::DangerNoodle::App -command;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::cmdb - sync and show per instance config from a CMDB

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle cmdb sync [--dry-run [--dir <dir>]]
    dangernoodle cmdb list [--unmatched]
    dangernoodle cmdb show <slug:group:instance> [--format <json|yaml|toml|shell>]
    dangernoodle cmdb drift [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>]
        [--iwhere <type=filter>] [--drift-only]
    dangernoodle cmdb coverage [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>]
        [--iwhere <type=filter>]
    dangernoodle cmdb capture [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>]
        [--iwhere <type=filter>] [--area <area>] [--disagree]

=head1 DESCRIPTION

Reads the per-instance configs a L<Shell::Var::Reader::CMDB> CMDB
generates in C<cmdb_dir>, so jobs can hand each instance its own with
--cmdb-file and --cmdb-env. See C<dangernoodle job>. sync does not
regenerate the CMDB; run C<cmdb_shell_var_reader> first.

sync reads the JSON configs matching C<cmdb_path>, by default
C<$slug/$conf_type/$instance.$conf_ext>, and the YAML, TOML, and shell
configs beside them. C<cmdb_path> only finds the generated configs. Each
system is named by its full name, C<slug:group:instance>, from its
C<DN_FULL_NAME> var, or else joined from its C<SLUG>, C<GROUP>, and
C<INSTANCE> vars. C<cmdb_full_name_var>, C<cmdb_slug_var>,
C<cmdb_group_var>, and C<cmdb_instance_var> in the config change which
vars. See L<Monitoring::Sneck::DangerNoodle::CMDB>. It is bound to the
instance of that full name. Systems no instance has are kept unmatched,
as jobs may use one as the default with --allow-default-cmdb. A config
without a full name, or with the same one as another, is an error and
not synced. --dry-run shows what would change. The management daemon
can also sync on its own, see C<cmdb_sync_interval>.

A dry run also previews what the change would do, without touching a
host: for each instance whose vars would change, the drift rows a run
would act on, those drifted under the new vars but not the old, such as
a package to install or a service to restart, flagged risky for network,
boot, kernel, mount, ZFS, and BMC changes, how many rows it would no
longer manage, and which managed files would render differently, then
counts by kind. --dir previews another CMDB than C<cmdb_dir>, such as a
pull request's checkout, which must be under C<cmdb_preview_root>, so a
CI job can say what a CMDB change does before it is merged. Use --json
for a CI job to read.

    dangernoodle cmdb sync --dry-run --dir /var/db/dangernoodle/previews/pr-42

list shows every system and why it is unmatched if it is, or with
--unmatched, only the unmatched. show prints a system's vars, or with --format, one of its
generated configs as is.

coverage shows how far the CMDB speaks for each matched instance: the
share of the vars DangerNoodle sets up that its system has, those an
ensure job does plus C<network>, the share of its drift rows that are
ok, a kernel param waiting on a reboot counting, and how long since an
ensure task last ended ok on it, then the same for the fleet. It takes
the same filters as drift.

    dangernoodle cmdb coverage -g web

capture is the other way around from drift. It prints, as YAML, the
vars that would describe an instance as it is, for writing into the
CMDB, such as from a golden host. Given filters matching more than one
instance, it prints what they all have in common. Nothing is changed,
the CMDB included. It takes the same filters as drift, and needs
inventory.list.

    dangernoodle cmdb capture -i web0
    dangernoodle cmdb capture -g web --area services,packages --disagree

The vars are C<services>, C<packages>, C<kernel>, C<mounts>, C<zfs>,
C<time>, C<boot>, C<shares>, C<bmc>, and C<logging>, or with --area only those
named, comma separated or given more than once. Services are only those
not at their default, enabled when not enabled by default or the other
way around, and packages only those not installed as a dependency. See
L<Monitoring::Sneck::DangerNoodle::CMDB::Capture> for what each takes.

Before the YAML, comments say which instances it is from and what was
left out and why, such as a mount in fstab but not mounted, or a value
the var does not take. With --disagree, comments after it list what
differs between the instances, each instance's value as JSON.

drift compares what each system's vars want against its instance's
inventory, without running anything, and says which rows are C<ok>,
C<drift>, or C<unknown>, and why. --drift-only leaves out rows that are
ok. -s, -g, -i, -O, -R, -K, and --iwhere limit it as for C<inventory
list>. It compares:

- services :: The state wanted, such as C<enabled_started>, against
the services in the inventory. A service not in the inventory is taken
as disabled and stopped, as the inventory only lists those enabled,
running, or enabled by default. See C<service_config> under C<dangernoodle job> to set them
up, and L<Monitoring::Sneck::DangerNoodle::CMDB/SERVICES>.

- files :: The files declared, rendered and compared against the
agent's C<managed_files> inventory by contents, mode, owner, and group,
so a file changed by hand shows as drift. See C<files_deploy> under
C<dangernoodle job>, and L<Monitoring::Sneck::DangerNoodle::ManagedFiles>.

- packages :: Each package given a state, on the host and in its jails,
against the packages and holds in the inventory, a package wanted
C<latest> being C<drift> when the inventory says an update is pending.
See C<package_config> under C<dangernoodle job>, and
L<Monitoring::Sneck::DangerNoodle::CMDB/PACKAGES>.

- users :: Each group and user given, on the host and in its jails, by
state, IDs, groups, shell, home, comment, expire, lock, whether a
password is set, and SSH key fingerprints. See C<user_config> under
C<dangernoodle job>, and L<Monitoring::Sneck::DangerNoodle::CMDB/USERS>.

- kernel :: Each sysctl and module given. See C<kernel_config> under
C<dangernoodle job>, and L<Monitoring::Sneck::DangerNoodle::CMDB/KERNEL>.

- repos :: Each repo given. See C<repo_config> under C<dangernoodle
job>, and L<Monitoring::Sneck::DangerNoodle::CMDB/REPOS>.

- mounts :: Each mount and swap given. See
L<Monitoring::Sneck::DangerNoodle::CMDB/MOUNTS>.

- zfs :: Each dataset given. See
L<Monitoring::Sneck::DangerNoodle::CMDB/ZFS>.

- time :: The timezone, hardware clock, NTP daemon, and servers given.
See C<time_config> under C<dangernoodle job>, and
L<Monitoring::Sneck::DangerNoodle::CMDB/TIME>.

- boot :: The kernel params, GRUB settings, and loader.conf names
given, a param set but not booted with yet being C<pending>. See
C<boot_config> under C<dangernoodle job>, and
L<Monitoring::Sneck::DangerNoodle::CMDB/BOOT>.

- shares :: The NFS clients, Samba shares, and Samba settings given.
See C<share_config> under C<dangernoodle job>, and
L<Monitoring::Sneck::DangerNoodle::CMDB/SHARES>.

- bmc :: The BMC users, anonymous user, cipher suites, and LAN settings
given. See C<bmc_config> under C<dangernoodle job>, and
L<Monitoring::Sneck::DangerNoodle::CMDB/BMC>.

- logging :: The remote syslog targets, journald settings, and rotated
logs given, against what the agents' drop-ins say they were set up as,
and journald as it reads its files. See C<logging_config> under
C<dangernoodle job>, and L<Monitoring::Sneck::DangerNoodle::CMDB/LOGGING>.

- dhcp_server :: The scopes and reservations given, against what the
inventory says Kea or dnsmasq hands out, only the settings each scope
gives. See C<dhcp_server_config> under C<dangernoodle job>, and
L<Monitoring::Sneck::DangerNoodle::CMDB/DHCP SERVER>.

- locale :: The default locale and the locales given, against what the
inventory says is set and there, the host's and its jails' but those
excluded. See C<locale_config> under C<dangernoodle job>, and
L<Monitoring::Sneck::DangerNoodle::CMDB/LOCALE>.

Each row has its C<kind>, one of C<service>, C<service_var>,
C<package>, C<file>, C<group>, C<user>, C<sysctl>, C<module>, C<repo>, C<mount>, C<swap>,
C<zfs>, C<time_zone>, C<time_rtc>, C<time_daemon>, C<time_server>,
C<boot_param>, C<boot_grub>, C<boot_systemd_boot>, C<boot_loader>,
C<share_client>, C<share_nfs>, C<share_smb>, C<share_smb_global>,
C<bmc_user>, C<bmc_anonymous>, C<bmc_cipher_suites>, C<bmc_lan>,
C<logging_remote>, C<logging_journald>, C<logging_rotate>,
C<dhcp_scope>, C<dhcp_reservation>, C<locale_default>, or
C<locale_available>, its C<name>, for a package,
user, repo, or locale in a jail such as
C<jail/www|nginx>, for a service var such as C<nginx|nginx_flags>, and
its C<wanted> and C<have> values. drift needs
cmdb.list and inventory.list.

sync also lists systems whose C<services>, C<files>, C<packages>,
C<users>, C<kernel>, C<repos>, C<mounts>, C<zfs>, C<time>, C<boot>,
C<shares>, C<bmc>, C<logging>, or C<locale> var is not valid, as C<invalid services> and so on,
saying why. C<time> is also invalid when it sets C<daemon> while
C<services> sets the state of a time daemon.

=cut

sub abstract { return 'sync and show per instance config from a CMDB' }

sub usage_desc { return '%c cmdb <sync|list|show|drift|coverage|capture> [full name] %o' }

sub opt_spec {
	return (
		[ 'dry-run',         'only show what would change, for sync' ],
		[ 'dir=s',           'preview this CMDB instead, under cmdb_preview_root, for sync with --dry-run' ],
		[ 'unmatched',       'only systems not matched to a instance, for list' ],
		[ 'format=s',        'print this generated config, for show' ],
		[ 'drift-only',      'leave out rows that are ok, for drift' ],
		[ 'slug|s=s@',       'slug patterns, for drift' ],
		[ 'group|g=s@',      'group patterns, for drift' ],
		[ 'instance|i=s@',   'instance patterns, for drift' ],
		[ 'os|O=s@',         'OS patterns, for drift' ],
		[ 'os-release|R=s@', 'OS release patterns, for drift' ],
		[ 'kernel|K=s@',     'kernel patterns, for drift' ],
		[ 'iwhere=s@',       'inventory filters, as TYPE=FILTER, a leading ! for none matching, for drift' ],
		[ 'area=s@',         'only these vars, comma separated, for capture' ],
		[ 'disagree',        'also list what differs between the instances, for capture' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		sync     => 'action_sync',
		list     => 'action_list',
		show     => 'action_show',
		drift    => 'action_drift',
		coverage => 'action_coverage',
		capture  => 'action_capture',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my %option_actions = ( 'dry-run' => ['sync'], dir => ['sync'], unmatched => ['list'], format => ['show'] );
	foreach my $option (qw(slug group instance os os-release kernel iwhere)) {
		$option_actions{$option} = [ 'drift', 'coverage', 'capture' ];
	}
	$option_actions{'drift-only'} = ['drift'];
	$option_actions{area}         = ['capture'];
	$option_actions{disagree}     = ['capture'];

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	require Monitoring::Sneck::DangerNoodle::CMDB;
	no warnings 'once';

	require Monitoring::Sneck::DangerNoodle::CMDB::Capture;

	return {
		format => [ sort( keys(%Monitoring::Sneck::DangerNoodle::CMDB::FORMATS) ) ],
		area   => [@Monitoring::Sneck::DangerNoodle::CMDB::Capture::AREAS],
	};
} ## end sub option_values

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return { show => 'cmdb' };
}

sub action_sync {
	my ( $self, $opt ) = @_;

	my %sync_args;
	if ( $opt->{dry_run} ) {
		$sync_args{dry_run} = JSON::true();
	}
	if ( defined( $opt->{dir} ) ) {
		die( '--dir is only for --dry-run' . "\n" ) if !$opt->{dry_run};
		$sync_args{dir} = $opt->{dir};
	}
	my $report = $self->call( 'cmdb.sync', \%sync_args );
	if ( $self->json_mode ) {
		$self->print_json($report);
		return;
	}

	if ( $report->{dry_run} ) {
		print "dry run, nothing changed...\n";
	} else {
		print "synced...\n";
	}
	my @rows;
	foreach my $matched ( @{ $report->{matched} } ) {
		push( @rows, { system => $matched, result => 'matched', detail => '' } );
	}
	foreach my $unmatched ( @{ $report->{unmatched} } ) {
		push( @rows, { system => $unmatched->{system}, result => 'unmatched', detail => $unmatched->{note} } );
	}
	foreach my $error ( @{ $report->{errors} } ) {
		push( @rows, { system => $error->{system}, result => 'error', detail => $error->{error} } );
	}
	foreach my $invalid ( @{ $report->{invalid_services} // [] } ) {
		push( @rows, { system => $invalid->{system}, result => 'invalid services', detail => $invalid->{error} } );
	}
	foreach my $invalid ( @{ $report->{invalid_packages} // [] } ) {
		push( @rows, { system => $invalid->{system}, result => 'invalid packages', detail => $invalid->{error} } );
	}
	foreach my $invalid ( @{ $report->{invalid_users} // [] } ) {
		push( @rows, { system => $invalid->{system}, result => 'invalid users', detail => $invalid->{error} } );
	}
	foreach my $invalid ( @{ $report->{invalid_kernel} // [] } ) {
		push( @rows, { system => $invalid->{system}, result => 'invalid kernel', detail => $invalid->{error} } );
	}
	foreach my $invalid ( @{ $report->{invalid_repos} // [] } ) {
		push( @rows, { system => $invalid->{system}, result => 'invalid repos', detail => $invalid->{error} } );
	}
	foreach my $pair (
		[ 'invalid_mounts',      'invalid mounts' ],
		[ 'invalid_zfs',         'invalid zfs' ],
		[ 'invalid_time',        'invalid time' ],
		[ 'invalid_boot',        'invalid boot' ],
		[ 'invalid_shares',      'invalid shares' ],
		[ 'invalid_bmc',         'invalid bmc' ],
		[ 'invalid_logging',     'invalid logging' ],
		[ 'invalid_dhcp_server', 'invalid dhcp_server' ],
		[ 'invalid_locale',      'invalid locale' ],
		[ 'invalid_network',     'invalid network' ],
		[ 'invalid_cabling',     'invalid cabling' ]
		)
	{
		my ( $report_key, $result_text ) = @{$pair};
		foreach my $invalid ( @{ $report->{$report_key} // [] } ) {
			push( @rows, { system => $invalid->{system}, result => $result_text, detail => $invalid->{error} } );
		}
	} ## end foreach my $pair ( [ 'invalid_mounts', 'invalid mounts'...])
	foreach my $invalid ( @{ $report->{invalid_files} // [] } ) {
		push( @rows, { system => $invalid->{system}, result => 'invalid files', detail => $invalid->{error} } );
	}
	foreach my $ignored_system ( @{ $report->{ignored_when} // [] } ) {
		push(
			@rows,
			{
				system => $ignored_system,
				result => 'ignored DN_WHEN',
				detail => 'DN_WHEN no longer does anything, conditions belong in the generator'
			}
		);
	} ## end foreach my $ignored_system ( @{ $report->{ignored_when...}})
	foreach my $removed_system ( @{ $report->{removed} } ) {
		push( @rows, { system => $removed_system, result => 'removed', detail => '' } );
	}
	$self->print_table(
		columns => [ 'system', 'result', 'detail' ],
		rows    => [ sort { $a->{system} cmp $b->{system} } @rows ]
	);
	print 'added '
		. scalar( @{ $report->{added} } )
		. ', changed '
		. scalar( @{ $report->{changed} } )
		. ', removed '
		. scalar( @{ $report->{removed} } ) . "\n";
	$self->_print_preview( $report->{preview} ) if defined( $report->{preview} );

	return;
} ## end sub action_sync

# _print_preview
#
# Prints what a dry run sync's changes would do, see sync above.
#
# Args...
#   - preview :: The preview hash ref of the cmdb.sync result, of hosts,
#     hidden, would_kinds, and risky.
#
# Returns nothing.
#
# Example...
#   $self->_print_preview( $report->{preview} );
sub _print_preview {
	my ( $self, $preview ) = @_;

	my @hosts = @{ $preview->{hosts} };
	if ( !@hosts ) {
		print "\nno instance would change\n";
		return;
	}
	my @rows;
	foreach my $host (@hosts) {
		foreach my $row ( @{ $host->{would} } ) {
			push( @rows, { %{$row}, full_name => $host->{full_name}, risky => $row->{risky} ? 'yes' : '' } );
		}
		foreach my $path ( @{ $host->{rerender} } ) {
			push( @rows, { full_name => $host->{full_name}, kind => 'file', name => $path, why => 're-renders' } );
		}
		if ( $host->{unmanaged} ) {
			push(
				@rows,
				{
					full_name => $host->{full_name},
					kind      => '',
					name      => '',
					why       => $host->{unmanaged} . ' row(s) no longer managed'
				}
			);
		} ## end if ( $host->{unmanaged} )
	} ## end foreach my $host (@hosts)
	print "\nwould change...\n";
	$self->print_table( columns => [qw(full_name kind name wanted have risky why)], rows => \@rows );
	my %kinds = %{ $preview->{would_kinds} };
	print "\n"
		. scalar(@hosts)
		. ' instance(s)'
		. join( '', map { ', ' . $kinds{$_} . ' ' . $_ } sort( keys(%kinds) ) )
		. ( $preview->{risky} ? ', ' . $preview->{risky} . ' risky' : '' ) . "\n";
	print $preview->{hidden} . " more instance(s) not shown by your ACL\n" if $preview->{hidden};

	return;
} ## end sub _print_preview

sub action_list {
	my ( $self, $opt ) = @_;

	my %list_args;
	if ( $opt->{unmatched} ) {
		$list_args{unmatched} = JSON::true();
	}
	my $result = $self->call( 'cmdb.list', \%list_args );
	$self->print_table(
		columns => [ 'full_name', 'match_note', 'formats', 'mtime' ],
		rows    => $result->{rows},
		raw     => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_drift {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	if ( $opt->{drift_only} ) {
		$args{drift_only} = JSON::true();
	}
	my $result = $self->call( 'cmdb.drift', \%args );
	$self->print_table(
		columns => [ 'full_name', 'kind', 'name', 'wanted', 'have', 'status', 'why' ],
		rows    => $result->{rows},
		raw     => $result->{rows},
	);

	return;
} ## end sub action_drift

sub action_coverage {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'cmdb.coverage', $self->instance_filter($opt) );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}
	my @rows;
	foreach my $row ( @{ $result->{rows} } ) {
		push(
			@rows,
			{
				%{$row},
				vars     => join( ',', @{ $row->{vars} } ),
				coverage => $row->{coverage} . '%',
				drift_ok => defined( $row->{drift_ok} )    ? $row->{drift_ok} . '%'                   : '-',
				ensured  => defined( $row->{ensured_ago} ) ? $self->format_age( $row->{ensured_ago} ) : 'never',
			}
		);
	} ## end foreach my $row ( @{ $result->{rows} } )
	$self->print_table( columns => [qw(full_name coverage drift_ok ensured vars)], rows => \@rows );
	if ( defined( $result->{coverage} ) ) {
		print "\n"
			. scalar(@rows)
			. ' system(s), '
			. $result->{coverage}
			. '% of the '
			. scalar( @{ $result->{of} } )
			. ' vars set, '
			. ( $result->{drift_ok} // '-' )
			. "% of drift rows ok\n";
	} ## end if ( defined( $result->{coverage} ) )

	return;
} ## end sub action_coverage

sub action_capture {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	if ( defined( $opt->{area} ) ) {
		$args{areas} = [ grep { $_ ne '' } map { split( /,/, $_ ) } @{ $opt->{area} } ];
	}
	my $result = $self->call( 'cmdb.capture', \%args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my $json = JSON->new->canonical(1)->allow_nonref(1);
	print '# captured from ' . join( ', ', @{ $result->{members} } ) . "\n";
	foreach my $item ( @{ $result->{left_out} } ) {
		print '# left out, '
			. join( ' ', grep { $_ ne '' } $item->{full_name}, $item->{area}, $item->{name} ) . ': '
			. _comment_text( $item->{why} ) . "\n";
	}
	print YAML::XS::Dump( _plain_booleans( $result->{vars} ) );
	if ( $opt->{disagree} ) {
		print "# disagree...\n";
		foreach my $item ( @{ $result->{disagree} } ) {
			my $values = $item->{values};
			print '#   ' . _comment_text( join( ' ', @{ $item->{path} } ) ) . ': ' . join(
				', ',
				map {
					$_ . ' ' . _comment_text( defined( $values->{$_} ) ? $json->encode( $values->{$_} ) : 'none' )
				}
					sort( keys( %{$values} ) )
			) . "\n";
		} ## end foreach my $item ( @{ $result->{disagree} } )
	} ## end if ( $opt->{disagree} )

	return;
} ## end sub action_capture

# _comment_text
#
# Makes text safe to print in a YAML comment, newlines made spaces.
#
# Args...
#   - text :: The text.
#
# Returns the text on one line.
#
# Example...
#   _comment_text("a\nb");    # 'a b'
sub _comment_text {
	my ($text) = @_;

	$text = $text // '';
	$text =~ s/[\r\n]+/ /g;

	return $text;
}

# _plain_booleans
#
# Copies data with JSON booleans made 1 or 0, as YAML::XS would otherwise
# dump them as objects.
#
# Args...
#   - data :: Any data, such as the vars from cmdb.capture.
#
# Returns the copy.
#
# Example...
#   _plain_booleans( { rtc_local => JSON::false() } );    # { rtc_local => 0 }
sub _plain_booleans {
	my ($data) = @_;

	return $data ? 1 : 0                                                     if JSON::is_bool($data);
	return { map { $_ => _plain_booleans( $data->{$_} ) } keys( %{$data} ) } if ref($data) eq 'HASH';
	return [ map { _plain_booleans($_) } @{$data} ]                          if ref($data) eq 'ARRAY';

	return $data;
}

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my %args = ( name => $self->need_arg( $name, 'full name' ) );
	$args{format} = $opt->{format} if defined( $opt->{format} );
	my $result = $self->call( 'cmdb.show', \%args );

	if ( $self->json_mode ) {
		$self->print_json($result);
	} elsif ( defined( $opt->{format} ) ) {
		print $result->{row}{config} // '';
	} else {
		my $row              = $result->{row};
		my %row_without_vars = %{$row};
		delete( $row_without_vars{vars} );
		$self->print_row(
			row   => \%row_without_vars,
			order => [ 'full_name', 'instance_id', 'match_note', 'formats', 'ctime', 'mtime' ],
		);
		print "\n";
		$self->print_row( row => $row->{vars} );
	} ## end else [ if ( $self->json_mode ) ]

	return;
} ## end sub action_show

1;
