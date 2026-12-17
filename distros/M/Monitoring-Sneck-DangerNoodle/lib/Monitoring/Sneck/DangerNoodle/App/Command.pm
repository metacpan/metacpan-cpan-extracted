package Monitoring::Sneck::DangerNoodle::App::Command;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use App::Cmd::Setup -command;
use JSON;
use Text::ANSITable;
use POSIX          qw(strftime);
use File::Basename qw(basename);
use File::Slurp    qw(read_file);
use MIME::Base64   qw(encode_base64);
use Encode         qw(decode);
use Monitoring::Sneck::DangerNoodle::Client;

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command - base class for dangernoodle commands

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Commands taking an action as their first arg set C<actions> to a hash
ref of action names to method names. Each action method is called as
C<< $self->$method( $opt, @rest_of_args ) >>.

=head1 METHODS

=head2 actions

Returns a hash ref of action names to method names. Empty by default.

=cut

sub actions {
	return {};
}

=head2 option_actions

Returns a hash ref of long option names, as given first in C<opt_spec>,
to array refs of the actions they apply to. Options left out apply to
every action. Only used for shell completion. Empty by default.

    sub option_actions {
        return { 'dry-run' => ['sync'], unmatched => ['list'] };
    }

=cut

sub option_actions {
	return {};
}

=head2 option_names

Returns a hash ref of long option names to the kind of name their value
is, for shell completion to look up. Kinds are those of
L<Monitoring::Sneck::DangerNoodle::App::Command::completion/name_sources>
and L<Monitoring::Sneck::DangerNoodle::App::Command::completion/shell_kinds>.
A kind starting with C<pair->, such as C<pair-secret>, is for values in
the form C<NAME=value>, the rest of it being the kind after the C<=>.
Options the command lacks are ignored. Defaults to slug, group,
instance, the secret names of secret-env and secret-file, the local
users of keyring-user, and the job types of type, which a command whose
--type is something else, such as inventory, overrides.

    sub option_names {
        my ($self) = @_;
        return { %{ $self->SUPER::option_names }, template => 'template' };
    }

=cut

sub option_names {
	return {
		slug           => 'slug',
		group          => 'group',
		instance       => 'instance',
		'secret-env'   => 'pair-secret',
		'secret-file'  => 'pair-secret',
		'keyring-user' => 'local-user',
		type           => 'job-type',
	};
} ## end sub option_names

=head2 arg_names

Returns a hash ref of action names to the kind of name their first arg
is, like L</option_names>, or to an array ref of kinds for each arg by
position, undef for args without one. Empty by default.

    sub arg_names {
        return { show => 'cron', move => [ 'full-name', 'slug-group' ] };
    }

=cut

sub arg_names {
	return {};
}

=head2 option_values

Returns a hash ref of long option names to array refs of the fixed
values they take, for shell completion. These win over
L</option_names>. Empty by default.

    sub option_values {
        return { which => [ 'stdout', 'stderr', 'combined' ] };
    }

=cut

sub option_values {
	return {};
}

=head2 job_option_values

Returns the L</option_values> of the options read by L</job_args> that
take fixed values:

- cmdb-file :: The CMDB formats.

- action :: The package, service, and repo job actions.

- url-type :: The repo URL types.

- then :: reload and restart.

- on-change :: none, reload, and restart.

C<type> is not one of them, as it completes the job types via
L</option_names>, some only being known to the daemon.

    my $values = $self->job_option_values;
    # { 'cmdb-file' => [ 'json', 'shell', 'toml', 'yaml' ], action => [ ... ], ... }

=cut

sub job_option_values {
	require Monitoring::Sneck::DangerNoodle::Jobs;
	require Monitoring::Sneck::DangerNoodle::CMDB;

	my %all_actions = (
		%Monitoring::Sneck::DangerNoodle::Jobs::PACKAGE_ACTIONS,
		%Monitoring::Sneck::DangerNoodle::Jobs::SERVICE_ACTIONS,
		%Monitoring::Sneck::DangerNoodle::Jobs::REPO_ACTIONS,
	);

	return {
		'cmdb-file' => [ sort( keys(%Monitoring::Sneck::DangerNoodle::CMDB::FORMATS) ) ],
		action      => [ sort( keys(%all_actions) ) ],
		'url-type'  => [ sort( keys(%Monitoring::Sneck::DangerNoodle::Jobs::REPO_URL_TYPES) ) ],
		then        => [ 'reload', 'restart' ],
		'on-change' => [ 'none',   'reload', 'restart' ],
		'soak-fail' => [ 'halt',   'hold' ],
	};
} ## end sub job_option_values

=head2 target_opt_spec

Returns the option specs, as L<App::Cmd> C<opt_spec> gives them, for the
instance pattern options, --slug, --group, --instance, --os,
--os-release, --kernel, --var, and --iwhere, which the commands that
target or filter instances share. Takes a suffix for the descriptions,
such as C<, for list>, default none.

    sub opt_spec {
        my ($class) = @_;
        return ( $class->target_opt_spec, [ 'all|a', 'every one' ] );
    }

=cut

sub target_opt_spec {
	my ( $class, $suffix ) = @_;

	$suffix //= '';

	return (
		[ 'slug|s=s@',       'slug patterns' . $suffix ],
		[ 'group|g=s@',      'group patterns' . $suffix ],
		[ 'instance|i=s@',   'instance patterns' . $suffix ],
		[ 'os|O=s@',         'OS patterns' . $suffix ],
		[ 'os-release|R=s@', 'OS release patterns' . $suffix ],
		[ 'kernel|K=s@',     'kernel patterns' . $suffix ],
		[ 'var=s@',          'CMDB var patterns, as NAME=pattern' . $suffix ],
		[
			'iwhere=s@',
			'inventory filters, as TYPE=FILTER such as block_devices=size>=1000000000000, a leading ! for none matching'
				. $suffix
		],
	);
} ## end sub target_opt_spec

=head2 staging_opt_spec

Returns the option specs for rolling a job out in stages, --canary,
--canary-count, --batch, --spread-by, --max-failures, --sneckary,
--sneckary-timeout, --verify-gate, --soak, and --soak-fail, which job,
cron, template, and vuln share. Takes a suffix for the descriptions, as
L</target_opt_spec> does, and if the second arg is true, leaves out
--verify-gate, --soak, and --soak-fail, which vuln fix does not take.
L</staging_args> turns what they give into job args.

    return ( $class->staging_opt_spec(', for fix', 1), [ 'dry-run', 'show what it would do' ] );

=cut

sub staging_opt_spec {
	my ( $class, $suffix, $without_soak ) = @_;

	$suffix //= '';

	my @specs = (
		[ 'canary=s@',          'canary full name patterns' . $suffix ],
		[ 'canary-count=s',     'random canaries, a count or percent' . $suffix ],
		[ 'batch=s',            'stage size after the canaries, a count or percent' . $suffix ],
		[ 'spread-by=s',        'what no stage holds two of, hypervisor, chassis, switch, or var:NAME' . $suffix ],
		[ 'max-failures=s',     'failures a batch may have before halting' . $suffix ],
		[ 'sneckary=s@',        'sneck check or compliance patterns canaries must pass' . $suffix ],
		[ 'sneckary-timeout=s', 'how long to wait for sneck to run again, default 7m' . $suffix ],
		[ 'verify-gate!',       'drifted config tasks are failures' . $suffix ],
		[ 'soak=s',             'how long canaries must hold their change, such as 3d' . $suffix ],
		[ 'soak-fail=s',        'halt or hold when a canary fails its soak, default halt' . $suffix ],
	);
	# the last three are verify-gate, soak, and soak-fail
	return @specs[ 0 .. 6 ] if $without_soak;

	return @specs;
} ## end sub staging_opt_spec

=head2 staging_options

Returns the long names of the options L</staging_opt_spec> gives, such
as C<canary-count>, for L</option_actions>. Takes the same second arg.

    $option_actions{$_} = [ 'create', 'rerun' ] foreach ( $self->staging_options );

=cut

sub staging_options {
	my ( $class, $without_soak ) = @_;

	# The long name is before any =type or !.
	return map { ( split( /[=!]/, $_->[0] ) )[0] } $class->staging_opt_spec( undef, $without_soak );
}

=head2 filter_opt_spec

Returns the option specs for everything L</instance_filter> reads,
L</target_opt_spec> and the instance state options. Takes the same
suffix.

    return ( $class->filter_opt_spec(', for list'), [ 'limit=i', 'most to show' ] );

=cut

sub filter_opt_spec {
	my ( $class, $suffix ) = @_;

	$suffix //= '';

	return (
		$class->target_opt_spec($suffix),
		[ 'agent-version|A=s@',  'agent version patterns' . $suffix ],
		[ 'virtualization|V=s@', 'virtualization type or name patterns' . $suffix ],
		[ 'offline',             'only offline instances' . $suffix ],
		[ 'online',              'only online instances' . $suffix ],
		[ 'not-seen=s',          'only instances not seen in this long, such as 2h or 7d' . $suffix ],
		[ 'paused',              'only paused instances' . $suffix ],
		[ 'not-paused',          'only instances that are not paused' . $suffix ],
		[ 'needs-reboot!', 'only instances that need a reboot, or with --no-needs-reboot, that do not' . $suffix ],
		[ 'cmdb!',         'only instances with a CMDB system, or with --no-cmdb, without one' . $suffix ],
	);
} ## end sub filter_opt_spec

=head2 filter_options

Returns the long names of the options read by L</instance_filter>, for
building L</option_actions>.

    $option_actions{$_} = ['list'] foreach ( $self->filter_options );

=cut

sub filter_options {
	my ($class) = @_;

	# The long name is before any |short, =type, !, or :.
	return map { ( split( /[|=!:]/, $_->[0] ) )[0] } $class->filter_opt_spec;
}

=head2 job_opt_spec

Returns the option specs for the job details and CMDB options that
L</job_args> reads, shared by the job, template, and cron commands.
The target, stage, and job field options are each command's own, as
their descriptions differ.

    return ( [ 'type|t=s', 'job type' ], $class->target_opt_spec, ..., $class->job_opt_spec );

=cut

sub job_opt_spec {
	return (
		[ 'run|r=s',           'command, for shell' ],
		[ 'yaml=s',            'playbook file, for ansible' ],
		[ 'script=s',          'script file, for script' ],
		[ 'steps=s',           'steps file, YAML or JSON, for multi' ],
		[ 'on-failure=s',      'what a failed step does, stop, continue, or ignore, for multi and ensure' ],
		[ 'order=s@',          'the CMDB vars to set up, in order, for ensure' ],
		[ 'confirm=i',         'seconds the agent has to reach the server after, or it rolls back' ],
		[ 'confirm-path=s@',   'path or glob to back up and put back on a rollback, needs --confirm' ],
		[ 'confirm-notify=s@', 'SERVICE=restart or SERVICE=reload, done after a rollback, needs --confirm' ],
		[ 'file|f=s@',         'extra file, for ansible and script' ],
		[ 'env|e=s@',          'environment variable as NAME=value' ],
		[ 'secret-env=s@',     'environment variable from a secret, as NAME=secret' ],
		[ 'secret-file=s@',    'extra file from a secret, as file=secret, for ansible and script' ],
		[ 'keyring-user=s@',   'only hand out the keys of these users, for keyring_update' ],
		[
			'action=s',
			'install, remove, upgrade, refresh, hold, or unhold, for package, start, stop, restart, reload, enable, disable, mask, unmask, set, or unset, for service, or add, remove, enable, or disable, for repo'
		],
		[ 'package=s@', 'packages to act on, for package and package_upgrade' ],
		[ 'full',       'upgrade everything, named packages ignored, for package_upgrade and package upgrade' ],
		[
			'allow-full',
			'let OSes that can only do full upgrades, such as Arch, do one, for package_upgrade and package'
		],
		[
			'update-db',
			'refresh the package database first, for package_upgrade and package, or after, for repo and repo_config'
		],
		[ 'include-phased',      'also take updates being phased in, as on Ubuntu, for package_upgrade and package' ],
		[ 'allow-remove',        'remove what the CMDB wants absent, for the CMDB job types and ensure' ],
		[ 'remove-home',         'remove the homes of users removed, for user_config' ],
		[ 'allow-move-home',     'move the homes of users with move_home whose home changes, for user_config' ],
		[ 'allow-daemon-change', 'change which NTP daemon runs, for time_config and ensure' ],
		[
			'allow-boot-params',
			'change kernel params that can keep a host from booting, for boot_config and ensure'
		],
		[ 'allow-bmc-network', 'change BMC LAN settings, for bmc_config and ensure' ],
		[ 'allow=s@',          'set the flag allow_NAME, for config units from other distros and ensure' ],
		[
			'jail-package=s@',
			'JAIL=packages to act on inside a jail, or for refresh JAIL, for package_upgrade and package'
		],
		[
			'simulate',
			'only show what would be done, for package, service, repo, the CMDB config types, files_deploy, multi, and ensure'
		],
		[ 'service=s@',         'services to act on, for service' ],
		[ 'jail-service=s@',    'JAIL=services to act on inside a FreeBSD jail, for service' ],
		[ 'machine-service=s@', 'MACHINE=services to act on inside a systemd machine, for service' ],
		[ 'force',              'allow stopping, restarting, disabling, or masking ssh and sshd, for service' ],
		[ 'repo=s',             'repo to act on, for repo' ],
		[ 'url=s',              'where the repo is, for repo add' ],
		[ 'url-type=s',         'baseurl, mirrorlist, or metalink, for repo add on RHEL' ],
		[ 'key-file=s',         'key file the repo is signed with, for repo add' ],
		[ 'key-url=s',          'URL to fetch the key the repo is signed with, for repo add, needs --fingerprint' ],
		[ 'fingerprint=s',      'fingerprint the key must have, for repo add' ],
		[ 'key-name=s',         'file name of the key, for repo add on Alpine' ],
		[ 'suite=s@',           'suites, for repo add on Debian' ],
		[ 'component=s@',       'components, for repo add on Debian' ],
		[ 'priority=i',         'priority, for repo add' ],
		[ 'allow-unsigned',     'turn signature checks off, for repo add' ],
		[ 'repo-jail=s@',       'FreeBSD jails to act inside instead of the host, for repo' ],
		[ 'repo-host',          'with --repo-jail, act on the host too, for repo' ],
		[ 'service-var=s@',     'NAME=value to set, or for unset NAME, for service set and unset' ],
		[ 'then=s',             'restart or reload after, for service set and unset' ],
		[
			'only-stale',
			'only those running binaries or libraries an upgrade replaced, for service restart and reload'
		],
		[
			'any-var',
			'allow any rc.conf var on FreeBSD, not only those of the service, for service set and unset, and service_config'
		],
		[
			'on-change=s',
			'restart, reload, or none, what is done to services whose vars changed, for service_config, default restart'
		],
		[ 'reboot-delay=i',   'minutes to wait before rebooting, 1 to 1440, for reboot, default 1' ],
		[ 'build=s',          'agent build ID, or latest, for agent_update' ],
		[ 'include-unpacked', 'also update agents not running as a fatpacked file, for agent_update' ],
		[
			'link=s@',
			'a chain link run after, TEMPLATE[,when=succeeded|failed|always][,after-reboot][,reboot-timeout=AGE][,delay=AGE][,barrier[,require=all|N|N%][,only-succeeded]][,delegate], in order'
		],
		[ 'no-links',             'no chain links, clearing any from the template' ],
		[ 'cmdb-file=s@',         'CMDB config to add as a file, as format or format=file, for ansible and script' ],
		[ 'cmdb-env!',            'set the CMDB vars as environment variables' ],
		[ 'cmdb-env-prefix=s',    'prefix for CMDB environment variables, default CMDB_' ],
		[ 'allow-missing-cmdb!',  'instances without a CMDB system get the task anyway' ],
		[ 'allow-default-cmdb=s', 'instances without a CMDB system use the one of this full name' ],
		[ 'verbose|v',            'verbose, for ansible' ],
	);
} ## end sub job_opt_spec

=head2 job_options

Returns the long names of the options read by L</job_args>, for
building L</option_actions>.

    $option_actions{$_} = [ 'create', 'edit' ] foreach ( $self->job_options );

=cut

sub job_options {
	my ($class) = @_;

	# The long name is before any |short, =type, !, or :.
	return (
		qw(type description note ticket pickup-timeout run-timeout primary-only needs-reboot
			stream skip-offline),
		map { ( split( /[|=!:]/, $_->[0] ) )[0] }
			( $class->target_opt_spec, $class->staging_opt_spec, $class->job_opt_spec ),
	);
} ## end sub job_options

=head2 validate_args

Checks the action is known when C<actions> is used.

=cut

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	my $actions = $self->actions;
	return if !%{$actions};

	if ( !defined( $args->[0] ) ) {
		$self->usage_error( 'no action given, must be one of: ' . join( ', ', sort( keys( %{$actions} ) ) ) );
	}
	if ( !defined( $actions->{ $args->[0] } ) ) {
		$self->usage_error(
			'unknown action "' . $args->[0] . '", must be one of: ' . join( ', ', sort( keys( %{$actions} ) ) ) );
	}

	return;
} ## end sub validate_args

=head2 execute

Calls the action method. Standard output and error are set to UTF-8
first, as everything printed is text as returned by the daemon. Actions
that print raw bytes, such as C<task output>, switch the handle to
C<:raw> themselves.

=cut

sub execute {
	my ( $self, $opt, $args ) = @_;

	binmode( STDOUT, ':encoding(UTF-8)' );
	binmode( STDERR, ':encoding(UTF-8)' );

	my @args   = @{$args};
	my $action = shift(@args);
	my $method = $self->actions->{$action};

	eval { $self->$method( $opt, @args ); };
	if ($EVAL_ERROR) {
		my $error = $EVAL_ERROR;
		$error =~ s/\n+\z//;
		print STDERR $error . "\n";
		exit 1;
	}

	return;
} ## end sub execute

=head2 call

Runs a command against the management daemon and returns the result.
Connects on first use.

    my $result = $self->call( 'slug.list', {} );

=cut

sub call {
	my ( $self, $command, $args ) = @_;

	if ( !defined( $self->{client} ) ) {
		$self->{client}
			= Monitoring::Sneck::DangerNoodle::Client->new( socket => $self->app->global_options->{socket} );
	}

	return $self->{client}->call( $command, $args );
} ## end sub call

=head2 json_mode

Returns true if --json was given.

    $self->print_json($data) if $self->json_mode;

=cut

sub json_mode {
	my ($self) = @_;

	return $self->app->global_options->{json};
}

=head2 csv_mode

Returns true if --csv was given and --json was not.

    $self->_print_csv( \@columns, \@rows ) if $self->csv_mode;

=cut

sub csv_mode {
	my ($self) = @_;

	return $self->app->global_options->{csv} && !$self->json_mode;
}

# _print_csv
#
# Prints rows as CSV with a header line, for --csv.
#
# Args...
#   - columns :: Array ref of the column names.
#   - rows :: Array ref of array refs of already formatted values.
#
# Returns nothing.
#
# Example...
#   $self->_print_csv( [ 'id', 'name' ], [ [ 1, 'www' ] ] );
#   # id,name
#   # 1,www
sub _print_csv {
	my ( $self, $columns, $rows ) = @_;

	foreach my $row ( $columns, @{$rows} ) {
		print join( ',', map { _csv_field($_) } @{$row} ) . "\n";
	}

	return;
}

=head2 print_json

Prints data as pretty JSON.

    $self->print_json( { id => 42, state => 'done' } );

=cut

sub print_json {
	my ( $self, $data ) = @_;

	print JSON->new->canonical(1)->pretty->allow_nonref->encode($data);

	return;
}

=head2 print_json_or

Prints data as L</print_json> does in JSON mode, else prints the text,
for actions whose plain output is a line or two.

    $self->print_json_or( $result, 'deleted secret ' . $result->{deleted} . "\n" );

=cut

sub print_json_or {
	my ( $self, $data, $text ) = @_;

	if ( $self->json_mode ) {
		$self->print_json($data);
	} else {
		print $text;
	}

	return;
} ## end sub print_json_or

=head2 format_value

Turns a value into something printable. Undef is an empty string, arrays
are joined with commas, hashes are JSON, and times lose their fraction
of a second.

    $self->format_value( [ 'web', 'db' ] );    # 'web,db'

=cut

sub format_value {
	my ( $self, $value ) = @_;

	return '' if !defined($value);
	if ( ref($value) eq 'ARRAY' ) {
		return join( ',', map { $self->format_value($_) } @{$value} );
	}
	if ( ref($value) ) {
		return JSON->new->canonical(1)->allow_nonref->encode($value);
	}
	$value =~ s/\A(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\.\d+/$1/;

	return $value;
} ## end sub format_value

# _csv_field
#
# Quotes a value for CSV, as RFC 4180 does, when it has a comma, quote,
# line break, or leading or trailing space.
#
# Args...
#   - value :: The value, a string.
#
# Returns the value, quoted with inner quotes doubled if needed.
#
# Example...
#   _csv_field('say "hi", then go');
#   # "say ""hi"", then go"
sub _csv_field {
	my ($value) = @_;

	$value //= '';
	return $value if $value !~ /[",\r\n]|\A\s|\s\z/;
	$value =~ s/"/""/g;

	return '"' . $value . '"';
}

=head2 print_table

Prints rows as a table, or as JSON with --json, or CSV with --csv.
Takes named args:

- columns :: Array ref of column names, used as keys into each row.

- rows :: Array ref of row hash refs.

- raw :: What to print for --json. Default :: rows

    $self->print_table( columns => [ 'id', 'name' ], rows => [ { id => 1, name => 'www' } ] );

=cut

sub print_table {
	my ( $self, %opts ) = @_;

	if ( $self->json_mode ) {
		$self->print_json( $opts{raw} // $opts{rows} );
		return;
	}
	if ( $self->csv_mode ) {
		my @csv_rows;
		foreach my $row ( @{ $opts{rows} } ) {
			my @values = map { $self->format_value( $row->{$_} ) } @{ $opts{columns} };
			push( @csv_rows, \@values );
		}
		$self->_print_csv( $opts{columns}, \@csv_rows );
		return;
	}

	my $table = _new_table( $opts{columns} );
	foreach my $row ( @{ $opts{rows} } ) {
		$table->add_row( [ map { $self->format_value( $row->{$_} ) } @{ $opts{columns} } ] );
	}
	print $table->draw;

	return;
} ## end sub print_table

# _new_table
#
# Makes a Text::ANSITable with the given columns and the border style
# from DANGERNOODLE_TABLE_BORDER, defaulting to ASCII::None for no
# border. The value is any style Text::ANSITable takes, such as
# ASCII::SingleLine or UTF8::SingleLineOuterOnly. An unknown style dies.
# The automatic column type detection and formatting is turned off, as
# values are already formatted by format_value and the formatting needs
# Data::Unixish.
#
# Args...
#   - columns :: Array ref of the column names.
#
# Returns a Text::ANSITable object with the columns set, ready for add_row.
#
# Example...
#   my $table = _new_table( [ 'name', 'value' ] );
sub _new_table {
	my ($columns) = @_;

	my $table = Text::ANSITable->new;
	$table->border_style( $ENV{DANGERNOODLE_TABLE_BORDER} || 'ASCII::None' );
	$table->columns($columns);
	foreach my $column ( @{$columns} ) {
		$table->set_column_style( $column, formats => [], type => 'str' );
	}

	return $table;
} ## end sub _new_table

=head2 print_row

Prints a single hash ref as a two column table, or as JSON with
--json, or as C<field,value> CSV with --csv. Takes named args:

- row :: The hash ref.

- order :: Optional array ref of keys to print first.

- raw :: What to print for --json. Default :: row

    $self->print_row( row => $job, order => [ 'id', 'name', 'state' ] );

=cut

sub print_row {
	my ( $self, %opts ) = @_;

	if ( $self->json_mode ) {
		$self->print_json( $opts{raw} // $opts{row} );
		return;
	}

	# The keys in order first, each once and only if in the row, then the
	# rest sorted.
	my %seen;
	my @keys;
	my $order = $opts{order} // [];
	foreach my $key ( @{$order} ) {
		next if !exists( $opts{row}{$key} );
		next if $seen{$key};
		$seen{$key} = 1;
		push( @keys, $key );
	}
	foreach my $key ( sort( keys( %{ $opts{row} } ) ) ) {
		next if $seen{$key};
		push( @keys, $key );
	}

	if ( $self->csv_mode ) {
		$self->_print_csv( [ 'field', 'value' ], [ map { [ $_, $self->format_value( $opts{row}{$_} ) ] } @keys ] );
		return;
	}

	my $table = _new_table( [ 'field', 'value' ] );
	foreach my $key (@keys) {
		$table->add_row( [ $key, $self->format_value( $opts{row}{$key} ) ] );
	}
	print $table->draw;

	return;
} ## end sub print_row

=head2 print_history

Prints history rows with what changed between old and new.

Takes the result of a history command and optionally C<extra>, an array
ref of keys in each row to show as columns after the ID, such as
C<type> and C<key> for inventory history.

With C<nested>, a field holding a hash, such as a area row's C<data> or a
service's C<vars>, is diffed key by key, as C<data.version: 14.1 -E<gt> 14.2>,
and C<raw>, the item as reported, is left out, as its fields are shown.

    $self->print_history($result);
    $self->print_history( $result, extra => [ 'type', 'key' ], nested => 1 );

=cut

sub print_history {
	my ( $self, $result, %opts ) = @_;

	my @extra = @{ $opts{extra} // [] };

	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my @rows;
	foreach my $row ( @{ $result->{rows} } ) {
		my $old = $row->{old} // {};
		my $new = $row->{new} // {};
		my $action;
		if ( !defined( $row->{old} ) ) {
			$action = 'create';
		} elsif ( !defined( $row->{new} ) ) {
			$action = 'delete';
		} else {
			$action = 'update';
		}
		if ( $opts{nested} ) {
			$old = _flatten_hashes($old);
			$new = _flatten_hashes($new);
		}
		my @changes;
		my %keys;
		foreach my $key ( keys( %{$old} ), keys( %{$new} ) ) {
			$keys{$key} = 1;
		}
		foreach my $key ( sort( keys(%keys) ) ) {
			next if $key eq 'mtime' || $key eq 'ctime';
			my $old_value = $self->format_value( $old->{$key} );
			my $new_value = $self->format_value( $new->{$key} );
			next if $old_value eq $new_value;
			push( @changes, $key . ': ' . $old_value . ' -> ' . $new_value );
		}
		my %history_row = (
			id         => $row->{id},
			time       => $row->{time},
			changed_by => $row->{changed_by},
			action     => $action,
			changes    => join( "\n", @changes ),
		);
		foreach my $extra_key (@extra) {
			$history_row{$extra_key} = $row->{$extra_key};
		}
		push( @rows, \%history_row );
	} ## end foreach my $row ( @{ $result->{rows} } )

	$self->print_table( columns => [ 'id', @extra, 'time', 'changed_by', 'action', 'changes' ], rows => \@rows );

	return;
} ## end sub print_history

# _flatten_hashes
#
# Spreads the fields of a history side holding a hash into one field per
# key, named FIELD.KEY, so print_history diffs them one by one, and drops
# raw, the item as reported, whose fields are already there.
#
# Args...
#   - side :: Hash ref of a history row's old or new, column to value.
#
# Returns a new hash ref, the side unchanged other than hash values spread
# and raw gone.
#
# Example...
#   _flatten_hashes( { name => 'builder', data => { version => '14.1' }, raw => {...} } );
#   # { name => 'builder', 'data.version' => '14.1' }
sub _flatten_hashes {
	my ($side) = @_;

	my %flat;
	foreach my $field ( keys( %{$side} ) ) {
		next if $field eq 'raw';
		my $value = $side->{$field};
		if ( ref($value) ne 'HASH' ) {
			$flat{$field} = $value;
			next;
		}
		foreach my $key ( keys( %{$value} ) ) {
			$flat{ $field . '.' . $key } = $value->{$key};
		}
	} ## end foreach my $field ( keys( %{$side} ) )

	return \%flat;
} ## end sub _flatten_hashes

=head2 need_arg

Returns the arg or dies with a usage message naming it.

    my $name = $self->need_arg( $name, 'name' );

=cut

sub need_arg {
	my ( $self, $value, $name ) = @_;

	if ( !defined($value) || $value eq '' ) {
		die( 'no ' . $name . ' given' . "\n" );
	}

	return $value;
}

=head2 signing_key

Returns the key to sign with, for L<Crypt::JSON::Sign/sign>.
By default that is a key in ssh-agent, picked by --key or
C<DANGERNOODLE_SIGNING_KEY>, a fingerprint or comment, or the only key
loaded when neither is set. With --key-path or
C<DANGERNOODLE_SIGNING_KEY_PATH>, it is that key file instead, for when
there is no agent. Dies if both are given, or no key is found.

    my $signing_key = $self->signing_key($opt);

=cut

sub signing_key {
	my ( $self, $opt ) = @_;

	require Crypt::JSON::Sign;
	require Monitoring::Sneck::DangerNoodle::Signing;
	my $selector = $opt->{key}      // $ENV{DANGERNOODLE_SIGNING_KEY};
	my $key_path = $opt->{key_path} // $ENV{DANGERNOODLE_SIGNING_KEY_PATH};
	if ( defined($key_path) && $key_path eq '' ) {
		$key_path = undef;
	}
	if ( defined($key_path) && defined( $opt->{key} ) ) {
		die("--key picks a key in ssh-agent and --key-path a key file, give one or the other\n");
	}
	if ( defined($key_path) ) {
		if ( !-e $key_path && !-e $key_path . '.pub' ) {
			die( 'the signing key file "' . $key_path . "\" does not exist\n" );
		}
		return $key_path;
	}

	my $signer = Crypt::JSON::Sign->new;
	my $key    = eval { $signer->agent_key($selector) };
	if ( !defined($key) ) {
		# Crypt::JSON::Sign does not know the CLI, so name the option here.
		my $error = $EVAL_ERROR;
		$error =~ s/pick one via its fingerprint/pick one via --key with its fingerprint/;
		die($error);
	}

	return $key;
} ## end sub signing_key

=head2 split_list

Splits an array ref of option values on commas, so C<-g a,b -g c> gives
C<a>, C<b>, and C<c>. Regexes, starting and ending with /, are not
split. Returns an array ref.

    my $groups = $self->split_list( $opt->{group} );

=cut

sub split_list {
	my ( $self, $values ) = @_;

	my @split;
	foreach my $value ( @{ $values // [] } ) {
		if ( $value =~ /\A\/.*\/\z/s ) {
			push( @split, $value );
		} else {
			push( @split, grep { $_ ne '' } split( /,/, $value ) );
		}
	}

	return \@split;
} ## end sub split_list

=head2 instance_filter

Builds the instance filter args taken by the instance, inventory,
sneck, and compliance commands of the daemon from the options below,
each split via L</split_list>. Returns a hash ref.

- slug, group, instance :: slugs, groups, and instances.

- os, os_release, kernel :: os, os_releases, and kernels.

- agent_version :: agent_versions.

- virtualization :: virtualizations.

- offline, online :: offline as true or false. Dies if both are given.

- not_seen :: not_seen, in seconds, via L</parse_age>.

- not_ensured :: not_ensured, in seconds, via L</parse_age>, for the
commands that take it.

- paused, not_paused :: paused as true or false. Dies if both are given.

- needs_reboot :: needs_reboot as true or false, from --needs-reboot or
--no-needs-reboot.

- cmdb :: cmdb as true or false, from --cmdb or --no-cmdb.

- var :: vars, via L</var_args>.

- iwhere :: iwhere, as given.

    my $args = $self->instance_filter($opt);
    # { slugs => [], groups => ['web'], instances => [], os => ['freebsd'], os_releases => [], kernels => [] }

=cut

sub instance_filter {
	my ( $self, $opt ) = @_;

	my %filter = (
		slugs           => $self->split_list( $opt->{slug} ),
		groups          => $self->split_list( $opt->{group} ),
		instances       => $self->split_list( $opt->{instance} ),
		os              => $self->split_list( $opt->{os} ),
		os_releases     => $self->split_list( $opt->{os_release} ),
		kernels         => $self->split_list( $opt->{kernel} ),
		agent_versions  => $self->split_list( $opt->{agent_version} ),
		virtualizations => $self->split_list( $opt->{virtualization} ),
		hosts           => $self->split_list( $opt->{host} ),
	);
	if ( $opt->{offline} && $opt->{online} ) {
		die( '--offline and --online can not be used together' . "\n" );
	}
	$filter{offline}     = JSON::true()                            if $opt->{offline};
	$filter{offline}     = JSON::false()                           if $opt->{online};
	$filter{not_seen}    = $self->parse_age( $opt->{not_seen} )    if defined( $opt->{not_seen} );
	$filter{not_ensured} = $self->parse_age( $opt->{not_ensured} ) if defined( $opt->{not_ensured} );
	my $vars = $self->var_args( $opt->{var} );
	if ( defined($vars) && %{$vars} ) {
		$filter{vars} = $vars;
	}
	if ( $opt->{paused} && $opt->{not_paused} ) {
		die( '--paused and --not-paused can not be used together' . "\n" );
	}
	$filter{paused} = JSON::true()  if $opt->{paused};
	$filter{paused} = JSON::false() if $opt->{not_paused};
	if ( defined( $opt->{needs_reboot} ) ) {
		if ( $opt->{needs_reboot} ) {
			$filter{needs_reboot} = JSON::true();
		} else {
			$filter{needs_reboot} = JSON::false();
		}
	}
	if ( defined( $opt->{cmdb} ) ) {
		if ( $opt->{cmdb} ) {
			$filter{cmdb} = JSON::true();
		} else {
			$filter{cmdb} = JSON::false();
		}
	}
	$filter{iwhere} = $opt->{iwhere} if defined( $opt->{iwhere} );

	return \%filter;
} ## end sub instance_filter

=head2 var_args

Turns C<--var> options of C<NAME=patterns> into a hash ref of CMDB var
names to array refs of patterns, the patterns split via L</split_list>,
so C<ROLE=web,db> gives both. A name given more than once adds to it.
Returns undef if none were given, and C<{}> for a lone C<''>, to clear
it on edit. Dies if one is not in that form.

    my $vars = $self->var_args( [ 'ROLE=db', 'SITE=dc*' ] );
    # { ROLE => ['db'], SITE => ['dc*'] }

=cut

sub var_args {
	my ( $self, $values ) = @_;

	return undef if !defined($values);
	my %vars;
	foreach my $value ( @{$values} ) {
		next if $value eq '';
		if ( $value =~ /\A([^=]+)=(.+)\z/s ) {
			my $var_name = $1;
			my $patterns = $2;
			push( @{ $vars{$var_name} }, @{ $self->split_list( [$patterns] ) } );
		} else {
			die( '--var "' . $value . '" is not in the form NAME=pattern' . "\n" );
		}
	} ## end foreach my $value ( @{$values} )

	return \%vars;
} ## end sub var_args

=head2 parse_age

Takes an age such as C<90>, C<45m>, C<2h>, C<7d>, C<2w>, or C<1d12h>
and returns it in seconds. A number on its own is seconds. Dies if it
is not a valid age or is zero.

    my $seconds = $self->parse_age('1d12h');
    # 129600

=cut

# Seconds in each age unit.
my %AGE_UNITS = ( s => 1, m => 60, h => 3600, d => 86400, w => 604800 );

sub parse_age {
	my ( $self, $age ) = @_;

	my $seconds = 0;
	if ( defined($age) && $age =~ /\A[0-9]+\z/ ) {
		$seconds = $age;
	} elsif ( defined($age) && $age =~ /\A(?:[0-9]+[smhdw])+\z/ ) {
		while ( $age =~ /([0-9]+)([smhdw])/g ) {
			my $count = $1;
			my $unit  = $2;
			$seconds += $count * $AGE_UNITS{$unit};
		}
	} else {
		die( 'age "' . ( $age // '' ) . '" is not valid, use something like 90, 45m, 2h, 7d, or 1d12h' . "\n" );
	}
	if ( $seconds < 1 ) {
		die( 'age "' . $age . '" must be more than zero' . "\n" );
	}

	return $seconds + 0;
} ## end sub parse_age

=head2 format_age

Takes seconds and returns them as a short age, using the two largest
units, such as C<3d4h>, C<12m30s>, or C<0s>. Returns C<''> for undef.

    print $self->format_age(273600) . "\n";
    # 3d4h

=cut

sub format_age {
	my ( $self, $seconds ) = @_;

	return ''   if !defined($seconds);
	return '0s' if $seconds < 1;

	my @parts;
	foreach my $unit (qw(d h m s)) {
		next if $seconds < $AGE_UNITS{$unit};
		push( @parts, int( $seconds / $AGE_UNITS{$unit} ) . $unit );
		$seconds %= $AGE_UNITS{$unit};
		# Only the two largest units are shown.
		last if scalar(@parts) == 2;
	}

	return join( '', @parts );
} ## end sub format_age

=head2 stage_label

Turns a stage number from the daemon, counting from 0, into what is
shown for it. With canaries, stage 0 is C<canary> and the batches after
count from 1. Without, stages count from 1.

- job :: Hash ref of the job, needing C<canary>, an array ref of
patterns, and C<canary_count>, undef if not set.

- stage :: The stage number.

    $self->stage_label( { canary => [], canary_count => 2 }, 0 );        # 'canary'
    $self->stage_label( { canary => [], canary_count => undef }, 0 );    # 1

=cut

sub stage_label {
	my ( $self, $job, $stage ) = @_;

	my $canary = defined( $job->{canary}[0] ) || defined( $job->{canary_count} );

	if ($canary) {
		return 'canary' if $stage == 0;
		return $stage;
	}

	return $stage + 1;
} ## end sub stage_label

=head2 time_from_age

Takes an age as taken by L</parse_age>, or a time, and returns a time.
Ages are counted back from now, or forward if the second arg is true.
Anything that is not an age is returned as is, for the management daemon
and PostgreSQL to make sense of.

    my $since = $self->time_from_age('7d');
    # 2026-10-15T22:00:00Z, if it is 2026-10-22 22:00 UTC now
    my $until = $self->time_from_age( '2h', 1 );

=cut

sub time_from_age {
	my ( $self, $value, $future ) = @_;

	my $seconds = eval { $self->parse_age($value) };
	return $value if !defined($seconds);

	my $when = time - $seconds;
	if ($future) {
		$when = time + $seconds;
	}

	return strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime($when) );
} ## end sub time_from_age

# _name_rows
#
# Turns a list of full names into rows for print_table with a single
# full_name column.
#
# Args...
#   - names :: Array ref of full names, such as 'www:web:web-01'.
#
# Returns a array ref of hash refs, each with full_name set.
#
# Example...
#   my $rows = $self->_name_rows( [ 'www:web:web-01' ] );
#   # [ { full_name => 'www:web:web-01' } ]
sub _name_rows {
	my ( $self, $names ) = @_;

	my @rows;
	foreach my $name ( @{$names} ) {
		push( @rows, { full_name => $name } );
	}

	return \@rows;
} ## end sub _name_rows

# _print_review_details
#
# Prints the details part of the review shown before signing a job, cron,
# or template to stderr: the job details as indented JSON, then anything
# printed by after_details, then the names of the secrets used and where
# they come from, never their values.
#
# Args...
#   - job_details :: Hash ref of job details from the signing payload, or
#     undef. Its secret_env and secret_files are listed as secrets rather
#     than shown as details. It is not changed.
#   - pinned :: When the secrets were pinned, for the heading, such as
#     'as they are now'.
#   - hide :: Optional array ref of more detail keys to leave out, such
#     as keys and not_after for a keyring_update job.
#   - after_details :: Optional code ref, called with no args after the
#     details and before the secrets.
#
# Returns the details as shown, a hash ref copy of job_details without
# the secrets or hidden keys.
#
# Example...
#   my $shown = $self->_print_review_details(
#       job_details => { run => 'uptime', secret_env => { TOKEN => 'api-token' } },
#       pinned      => 'as they are now',
#   );
#   # details...
#   #   {
#   #      "run" : "uptime"
#   #   }
#   #
#   # secrets, pinned as they are now, not shown...
#   #   env TOKEN from api-token
sub _print_review_details {
	my ( $self, %opts ) = @_;

	my %details = %{ $opts{job_details} // {} };
	my %secrets;
	$secrets{env}   = delete( $details{secret_env} );
	$secrets{files} = delete( $details{secret_files} );
	foreach my $kind ( 'env', 'files' ) {
		if ( !defined( $secrets{$kind} ) ) {
			$secrets{$kind} = {};
		}
	}
	foreach my $hidden_key ( @{ $opts{hide} // [] } ) {
		delete( $details{$hidden_key} );
	}

	my $json = JSON->new->canonical(1)->pretty->encode( \%details );
	print STDERR "\ndetails...\n";
	foreach my $json_line ( split( /\n/, $json ) ) {
		print STDERR '  ' . $json_line . "\n";
	}

	if ( defined( $opts{after_details} ) ) {
		$opts{after_details}->();
	}

	if ( %{ $secrets{env} } || %{ $secrets{files} } ) {
		print STDERR "\nsecrets, pinned " . $opts{pinned} . ", not shown...\n";
		foreach my $kind ( 'env', 'files' ) {
			foreach my $item ( sort( keys( %{ $secrets{$kind} } ) ) ) {
				print STDERR '  ' . $kind . ' ' . $item . ' from ' . $secrets{$kind}{$item} . "\n";
			}
		}
	}

	return \%details;
} ## end sub _print_review_details

=head2 job_details

Builds the job details hash ref from the options shared by
C<job create> and C<cron create>, which are below.

- run :: The command, for shell.

- yaml :: Path to the playbook, for ansible.

- script :: Path to the script, for script.

- file :: Array ref of paths to extra files, added by base name.

- env :: Array ref of C<NAME=value> strings.

- secret_env :: Array ref of C<NAME=secret> strings, for C<secret_env>.

- secret_file :: Array ref of C<file=secret> strings, for C<secret_files>.

- verbose :: Verbose, for ansible.

- action, package, jail_package, full, allow_full, update_db,
include_phased :: For package and package_upgrade. jail_package is an
array ref of C<JAIL=names> strings, or for refresh, C<JAIL> alone.

- simulate :: Sets C<dry_run>, for the types that take --simulate.

- service, jail_service, machine_service :: For service. jail_service
and machine_service are array refs of C<JAIL=names> and C<MACHINE=names>
strings, becoming C<jails> and C<machines>.

- keyring_user :: For keyring_update, split on commas, becoming
C<users>.

- on_change :: For service_config, becoming C<on_change>.

- reboot_delay :: For reboot, becoming C<delay>.

- build, include_unpacked :: For agent_update.

- steps, on_failure :: For multi, the steps file, read by
L<Monitoring::Sneck::DangerNoodle::RepoJobs/load_steps_file>, becoming
C<steps>, along with any C<confirm>, C<confirm_paths>, and
C<confirm_notify> at the top of it, and C<on_failure>.

- order :: For ensure, an array ref of CMDB var names, split on commas,
becoming C<order>. on_failure is taken too.

- confirm, confirm_path, confirm_notify :: The confirm window, see
L<Monitoring::Sneck::DangerNoodle::Jobs/CONFIRM>, becoming C<confirm>,
C<confirm_paths>, and C<confirm_notify>. confirm_path is an array ref of
paths and confirm_notify an array ref of C<SERVICE=restart> or
C<SERVICE=reload> strings. Given here, they win over those in a steps
file.

- allow_remove :: For package_config, user_config, kernel_config,
repo_config, mount_config, zfs_config, and ensure.

- force :: For service, files_deploy, ensure, and the CMDB config types
other than repo_config, time_config, boot_config, share_config,
logging_config, dhcp_server_config, and locale_config.

- remove_home, allow_move_home :: For user_config, becoming
C<remove_home> and C<allow_move_home>.

- allow_daemon_change :: For time_config and ensure, becoming
C<allow_daemon_change>.

- allow_boot_params :: For boot_config and ensure, becoming
C<allow_boot_params>.

- allow_bmc_network :: For bmc_config and ensure, becoming
C<allow_bmc_network>.

- allow :: Array of names, each becoming the flag C<allow_NAME>, for
the config units of System::InvAndConf areas from other distros, see
L<Monitoring::Sneck::DangerNoodle::Units>, and ensure, such as
C<--allow rebuild> for C<allow_rebuild>.

- service_var, then, any_var :: For service set and unset, becoming
C<vars>, C<then>, and C<any_var>. service_var is an array ref of
C<NAME=value> strings, C<NAME+=words> and C<NAME-=words> becoming
C<append> and C<remove>, or for unset, names.

- repo, url, url_type, key_name, suite, component, priority,
allow_unsigned, repo_jail, repo_host :: For repo, becoming C<name>,
C<url>, C<url_type>, C<key_name>, C<suites>, C<components>,
C<priority>, C<allow_unsigned>, C<jails>, and C<host>.

- key_file, key_url, fingerprint :: For repo, the key, read from the
file or fetched from the URL, which needs the fingerprint, and checked
against it if given, becoming C<key>. See
L<Monitoring::Sneck::DangerNoodle::RepoKeys>.

Dies if a file cannot be read, a key does not match its fingerprint,
or an option is malformed.

    my $details = $self->job_details($opt);

=cut

sub job_details {
	my ( $self, $opt ) = @_;

	my %details;
	if ( defined( $opt->{env} ) ) {
		foreach my $env ( @{ $opt->{env} } ) {
			if ( $env =~ /\A([^=]+)=(.*)\z/s ) {
				my $env_name  = $1;
				my $env_value = $2;
				$details{env}{$env_name} = $env_value;
			} else {
				die( '-e "' . $env . '" is not in the form NAME=value' . "\n" );
			}
		}
	} ## end if ( defined( $opt->{env} ) )
	foreach my $pair (
		[ 'secret_env',  'secret_env',   '--secret-env',  'NAME=secret' ],
		[ 'secret_file', 'secret_files', '--secret-file', 'file=secret' ]
		)
	{
		my ( $option, $key, $flag, $form ) = @{$pair};
		next if !defined( $opt->{$option} );
		foreach my $mapping ( @{ $opt->{$option} } ) {
			if ( $mapping =~ /\A([^=]+)=(.+)\z/s ) {
				my $mapped_name = $1;
				my $secret_name = $2;
				$details{$key}{$mapped_name} = $secret_name;
			} else {
				die( $flag . ' "' . $mapping . '" is not in the form ' . $form . "\n" );
			}
		}
	} ## end foreach my $pair ( [ 'secret_env', 'secret_env'...])
	if ( defined( $opt->{file} ) ) {
		foreach my $path ( @{ $opt->{file} } ) {
			my $data = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
			if ( !defined($data) ) {
				die( 'failed to read "' . $path . '"' . "\n" );
			}
			my $name = basename($path);
			if ( exists( $details{files}{$name} ) ) {
				die( 'more than one file named "' . $name . '"' . "\n" );
			}
			$details{files}{$name} = encode_base64( $data, '' );
		} ## end foreach my $path ( @{ $opt->{file} } )
	} ## end if ( defined( $opt->{file} ) )
	$details{run}      = $opt->{run}                               if defined( $opt->{run} );
	$details{yaml}     = _read_text( $opt->{yaml}, 'playbook' )    if defined( $opt->{yaml} );
	$details{script}   = _read_text( $opt->{script}, 'script' )    if defined( $opt->{script} );
	$details{verbose}  = JSON::true()                              if $opt->{verbose};
	$details{users}    = $self->split_list( $opt->{keyring_user} ) if defined( $opt->{keyring_user} );
	$details{packages} = $self->split_list( $opt->{package} )      if defined( $opt->{package} );
	# A jail alone, with no names, is for refresh.
	foreach my $mapping ( @{ $opt->{jail_package} // [] } ) {
		if ( $mapping =~ /\A([^=]+)\z/s ) {
			my $jail = $1;
			if ( !defined( $details{jails}{$jail} ) ) {
				$details{jails}{$jail} = [];
			}
			next;
		}
		if ( $mapping =~ /\A([^=]+)=(.+)\z/s ) {
			my $jail          = $1;
			my $package_names = $2;
			push( @{ $details{jails}{$jail} }, @{ $self->split_list( [$package_names] ) } );
		} else {
			die( '--jail-package "' . $mapping . '" is not in the form JAIL=names, or for refresh JAIL' . "\n" );
		}
	} ## end foreach my $mapping ( @{ $opt->{jail_package} //...})
	$details{action} = $opt->{action} if defined( $opt->{action} );
	foreach my $flag (
		qw(full allow_full update_db include_phased allow_remove remove_home allow_move_home allow_daemon_change
		allow_boot_params allow_bmc_network)
		)
	{
		$details{$flag} = JSON::true() if $opt->{$flag};
	}
	foreach my $name ( @{ $self->split_list( $opt->{allow} // [] ) } ) {
		die( '--allow "' . $name . '" is not lowercase letters, digits, and _' . "\n" )
			if $name !~ /\A[a-z0-9_]{1,40}\z/;
		$details{ 'allow_' . $name } = JSON::true();
	}
	$details{dry_run}  = JSON::true()                         if $opt->{simulate};
	$details{services} = $self->split_list( $opt->{service} ) if defined( $opt->{service} );
	foreach my $pair (
		[ 'jail_service',    'jails',    '--jail-service',    'JAIL' ],
		[ 'machine_service', 'machines', '--machine-service', 'MACHINE' ]
		)
	{
		my ( $option, $key, $flag, $what ) = @{$pair};
		next if !defined( $opt->{$option} );
		if ( $key eq 'jails' && defined( $opt->{jail_package} ) ) {
			die("--jail-package and --jail-service can not both be given\n");
		}
		foreach my $mapping ( @{ $opt->{$option} } ) {
			if ( $mapping =~ /\A([^=]+)=(.+)\z/s ) {
				my $where         = $1;
				my $service_names = $2;
				push( @{ $details{$key}{$where} }, @{ $self->split_list( [$service_names] ) } );
			} else {
				die( $flag . ' "' . $mapping . '" is not in the form ' . $what . "=names\n" );
			}
		}
	} ## end foreach my $pair ( [ 'jail_service', 'jails', '--jail-service'...])
	$details{force} = JSON::true() if $opt->{force};

	# For unset only names are given, for set NAME=value, NAME+=words to
	# append, or NAME-=words to remove.
	my %operators = ( '+' => 'append', '-' => 'remove' );
	foreach my $var ( @{ $opt->{service_var} // [] } ) {
		if ( ( $opt->{action} // '' ) eq 'unset' ) {
			if ( $var =~ /=/ ) {
				die( '--service-var "' . $var . "\" takes only a name for unset\n" );
			}
			push( @{ $details{vars} }, $var );
			next;
		}
		if ( $var =~ /\A(?<name>[A-Za-z0-9_]+)(?<operator>[+\-])=(?<words>.*)\z/s ) {
			my $var_name  = $LAST_PAREN_MATCH{name};
			my $operation = $operators{ $LAST_PAREN_MATCH{operator} };
			my $words     = $LAST_PAREN_MATCH{words};
			$details{$operation}{$var_name} = $words;
			next;
		}
		if ( $var =~ /\A([^=]+)=(.*)\z/s ) {
			my $var_name  = $1;
			my $var_value = $2;
			$details{vars}{$var_name} = $var_value;
		} else {
			die( '--service-var "' . $var . "\" is not in the form NAME=value, NAME+=words, or NAME-=words\n" );
		}
	} ## end foreach my $var ( @{ $opt->{service_var} // [] ...})
	$details{then}       = $opt->{then}      if defined( $opt->{then} );
	$details{only_stale} = JSON::true()      if $opt->{only_stale};
	$details{any_var}    = JSON::true()      if $opt->{any_var};
	$details{on_change}  = $opt->{on_change} if defined( $opt->{on_change} );
	if ( defined( $opt->{steps} ) ) {
		require Monitoring::Sneck::DangerNoodle::RepoJobs;
		my $steps_file = Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file( $opt->{steps} );
		foreach my $steps_key ( sort( keys( %{$steps_file} ) ) ) {
			$details{$steps_key} = $steps_file->{$steps_key};
		}
	}
	$details{confirm}       = $opt->{confirm}               if defined( $opt->{confirm} );
	$details{confirm_paths} = [ @{ $opt->{confirm_path} } ] if defined( $opt->{confirm_path} );
	foreach my $mapping ( @{ $opt->{confirm_notify} // [] } ) {
		if ( $mapping =~ /\A([^=]+)=(restart|reload)\z/ ) {
			my $service_name  = $1;
			my $notify_action = $2;
			$details{confirm_notify}{$service_name} = $notify_action;
		} else {
			die( '--confirm-notify "' . $mapping . '" is not in the form SERVICE=restart or SERVICE=reload' . "\n" );
		}
	}
	$details{delay}            = $opt->{reboot_delay}               if defined( $opt->{reboot_delay} );
	$details{build}            = $opt->{build}                      if defined( $opt->{build} );
	$details{include_unpacked} = JSON::true()                       if $opt->{include_unpacked};
	$details{on_failure}       = $opt->{on_failure}                 if defined( $opt->{on_failure} );
	$details{order}            = $self->split_list( $opt->{order} ) if defined( $opt->{order} );

	$details{name}           = $opt->{repo}                           if defined( $opt->{repo} );
	$details{url}            = $opt->{url}                            if defined( $opt->{url} );
	$details{url_type}       = $opt->{url_type}                       if defined( $opt->{url_type} );
	$details{key_name}       = $opt->{key_name}                       if defined( $opt->{key_name} );
	$details{priority}       = $opt->{priority}                       if defined( $opt->{priority} );
	$details{suites}         = $self->split_list( $opt->{suite} )     if defined( $opt->{suite} );
	$details{components}     = $self->split_list( $opt->{component} ) if defined( $opt->{component} );
	$details{allow_unsigned} = JSON::true()                           if $opt->{allow_unsigned};
	$details{host}           = JSON::true()                           if $opt->{repo_host};

	if ( defined( $opt->{repo_jail} ) ) {
		if ( defined( $opt->{jail_package} ) || defined( $opt->{jail_service} ) ) {
			die("--repo-jail can not be given with --jail-package or --jail-service\n");
		}
		$details{jails} = $self->split_list( $opt->{repo_jail} );
	}
	if ( defined( $opt->{key_file} ) && defined( $opt->{key_url} ) ) {
		die("--key-file and --key-url can not both be given\n");
	}
	if ( defined( $opt->{key_file} ) || defined( $opt->{key_url} ) ) {
		require Monitoring::Sneck::DangerNoodle::RepoKeys;
		$details{key} = Monitoring::Sneck::DangerNoodle::RepoKeys::load(
			file        => $opt->{key_file},
			url         => $opt->{key_url},
			fingerprint => $opt->{fingerprint},
		);
	} elsif ( defined( $opt->{fingerprint} ) ) {
		die("--fingerprint needs --key-file or --key-url\n");
	}

	return \%details;
} ## end sub job_details

=head2 has_job_details

Returns true if any of the options read by L</job_details> were given.

    $args{job_details} = $self->job_details($opt) if $self->has_job_details($opt);

=cut

sub has_job_details {
	my ( $self, $opt ) = @_;

	foreach my $key (
		qw(run yaml script file env verbose secret_env secret_file keyring_user action package jail_package full
		allow_full update_db include_phased simulate service jail_service machine_service force
		repo url url_type key_file key_url fingerprint key_name suite component priority allow_unsigned repo_jail
		repo_host service_var then only_stale any_var on_change allow_remove remove_home allow_move_home allow_daemon_change allow_boot_params
		allow_bmc_network allow steps
		on_failure order
		confirm confirm_path confirm_notify reboot_delay build include_unpacked)
		)
	{
		return 1 if defined( $opt->{$key} );
	} ## end foreach my $key ( ...)

	return 0;
} ## end sub has_job_details

# _read_text
#
# Reads a file that will be stored as a JSON string, so it must be UTF-8.
#
# Args...
#   - path :: The file path.
#   - what :: What it is, used in errors, such as 'playbook'.
#
# Returns the contents as a character string. Dies if it can not be read
# or is not valid UTF-8.
#
# Example...
#   my $yaml = _read_text( 'site.yaml', 'playbook' );
sub _read_text {
	my ( $path, $what ) = @_;

	my $raw = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($raw) ) {
		die( 'failed to read the ' . $what . ' "' . $path . '"' . "\n" );
	}
	my $text = eval { decode( 'UTF-8', $raw, Encode::FB_CROAK ) };
	if ( !defined($text) ) {
		die( 'the ' . $what . ' "' . $path . '" is not valid UTF-8' . "\n" );
	}

	return $text;
} ## end sub _read_text

=head2 staging_args

Builds the staging args of a job from the options L</staging_opt_spec>
gives, leaving out any not given. Returns a hash ref.

- canary, sneckary :: Same name, split via L</split_list>. C<''> gives
an empty array.

- canary_count, batch, spread_by, max_failures, soak_fail :: Same name.

- sneckary_timeout, soak :: Same name, an age via L</parse_age>, C<''>
clearing it.

- verify_gate :: Same name, true or false.

    my $args = $self->staging_args($opt);    # { canary_count => 2, batch => '25%', soak => 259200 }

=cut

sub staging_args {
	my ( $self, $opt ) = @_;

	my %args;
	foreach my $key (qw(canary_count batch spread_by max_failures soak_fail)) {
		$args{$key} = $opt->{$key} if defined( $opt->{$key} );
	}
	foreach my $key (qw(canary sneckary)) {
		$args{$key} = $self->split_list( $opt->{$key} ) if defined( $opt->{$key} );
	}
	foreach my $key (qw(sneckary_timeout soak)) {
		next if !defined( $opt->{$key} );
		$args{$key} = $opt->{$key} eq '' ? '' : $self->parse_age( $opt->{$key} );
	}
	$args{verify_gate} = $opt->{verify_gate} ? JSON::true() : JSON::false() if defined( $opt->{verify_gate} );

	return \%args;
} ## end sub staging_args

=head2 job_args

Builds the job columns shared by C<job create>, C<cron>, and
C<template> from the options given, leaving out any not given, so
templates and existing values are kept. Returns a hash ref.

- type :: job_type

- description, note, pickup_timeout, run_timeout :: Same name.

- ticket :: ticket_id

- slug, group, instance, os, os_release, kernel :: slug_targets,
group_targets, instance_targets, os_targets, os_release_targets, and
kernel_targets, split via L</split_list>. C<''> gives an empty array.

- var :: var_targets, via L</var_args>.

- iwhere :: inventory_targets, as given.

- primary_only :: group_targets_primary_only, true or false.

- needs_reboot :: needs_reboot, true or false.

- stream :: stream, true or false.

- skip_offline :: skip_offline, true or false.

- the staging options :: As L</staging_args> gives them.

- cmdb_file :: Array ref of C<format> or C<format=file name> strings, for
C<cmdb_files>. The file name defaults to C<cmdb.json>, C<cmdb.yaml>,
C<cmdb.toml>, or C<cmdb.sh>.

- cmdb_env, allow_missing_cmdb :: Same name, true or false.

- cmdb_env_prefix :: Same name.

- allow_default_cmdb :: default_cmdb.

- link :: links, an array ref of links via L</parse_link>.

- no_links :: links, an empty array, clearing any from a template.

- any option read by L</job_details> :: job_details.

    my $args = $self->job_args($opt);

=cut

sub job_args {
	my ( $self, $opt ) = @_;

	my %args;
	foreach my $pair (
		[ 'type',           'job_type' ],
		[ 'description',    'description' ],
		[ 'note',           'note' ],
		[ 'ticket',         'ticket_id' ],
		[ 'pickup_timeout', 'pickup_timeout' ],
		[ 'run_timeout',    'run_timeout' ],
		)
	{
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $opt->{$option_name} if defined( $opt->{$option_name} );
	} ## end foreach my $pair ( [ 'type', 'job_type' ], [ 'description'...])

	foreach my $pair (
		[ 'slug',       'slug_targets' ],
		[ 'group',      'group_targets' ],
		[ 'instance',   'instance_targets' ],
		[ 'os',         'os_targets' ],
		[ 'os_release', 'os_release_targets' ],
		[ 'kernel',     'kernel_targets' ],
		)
	{
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $self->split_list( $opt->{$option_name} ) if defined( $opt->{$option_name} );
	} ## end foreach my $pair ( [ 'slug', 'slug_targets' ], ...)

	$args{var_targets}       = $self->var_args( $opt->{var} ) if defined( $opt->{var} );
	$args{inventory_targets} = $opt->{iwhere}                 if defined( $opt->{iwhere} );
	if ( defined( $opt->{primary_only} ) ) {
		if ( $opt->{primary_only} ) {
			$args{group_targets_primary_only} = JSON::true();
		} else {
			$args{group_targets_primary_only} = JSON::false();
		}
	}
	if ( defined( $opt->{needs_reboot} ) ) {
		if ( $opt->{needs_reboot} ) {
			$args{needs_reboot} = JSON::true();
		} else {
			$args{needs_reboot} = JSON::false();
		}
	}
	%args = ( %args, %{ $self->staging_args($opt) } );
	if ( defined( $opt->{cmdb_file} ) ) {
		my %extensions = ( json => 'json', yaml => 'yaml', toml => 'toml', shell => 'sh' );
		$args{cmdb_files} = {};
		foreach my $spec ( @{ $self->split_list( $opt->{cmdb_file} ) } ) {
			my @spec_parts = split( /=/, $spec, 2 );
			my $format     = $spec_parts[0];
			my $file_name  = $spec_parts[1];
			if ( !defined($file_name) ) {
				my $extension = $extensions{$format};
				if ( !defined($extension) ) {
					$extension = $format;
				}
				$file_name = 'cmdb.' . $extension;
			}
			$args{cmdb_files}{$format} = $file_name;
		} ## end foreach my $spec ( @{ $self->split_list( $opt->...)})
	} ## end if ( defined( $opt->{cmdb_file} ) )
	$args{cmdb_env_prefix} = $opt->{cmdb_env_prefix}    if defined( $opt->{cmdb_env_prefix} );
	$args{default_cmdb}    = $opt->{allow_default_cmdb} if defined( $opt->{allow_default_cmdb} );

	foreach my $flag (qw(stream skip_offline cmdb_env allow_missing_cmdb)) {
		next if !defined( $opt->{$flag} );
		if ( $opt->{$flag} ) {
			$args{$flag} = JSON::true();
		} else {
			$args{$flag} = JSON::false();
		}
	}

	if ( $opt->{no_links} ) {
		die("--link and --no-links can not both be given\n") if defined( $opt->{link} );
		$args{links} = [];
	} elsif ( defined( $opt->{link} ) ) {
		$args{links} = [ map { $self->parse_link($_) } @{ $opt->{link} } ];
	}

	$args{job_details} = $self->job_details($opt) if $self->has_job_details($opt);

	return \%args;
} ## end sub job_args

=head2 parse_link

Parses a --link value, C<TEMPLATE[,OPTION...]>, into a chain link hash
ref, see L<Monitoring::Sneck::DangerNoodle::Templates/LINKS>. Dies if
an option is not known or has a bad value. The options are:

- when=succeeded, when=failed, when=always :: C<when>.

- after-reboot :: C<after_reboot>, true.

- reboot-timeout=AGE :: C<reboot_timeout>, in seconds via L</parse_age>.

- delay=AGE :: C<delay>, in seconds via L</parse_age>, or C<0>.

- barrier :: C<barrier>, true.

- require=all, require=COUNT, require=PERCENT% :: C<require>, as given.

- only-succeeded :: C<only_succeeded>, true.

- delegate :: C<delegate>, true.

    $self->parse_link('verify,after-reboot,reboot-timeout=15m');
    # { template => 'verify', after_reboot => JSON::true, reboot_timeout => 900 }

=cut

sub parse_link {
	my ( $self, $spec ) = @_;

	my ( $template, @options ) = split( /,/, $spec // '' );
	if ( !defined($template) || $template eq '' ) {
		die( '--link "' . ( $spec // '' ) . '" needs a template name first' . "\n" );
	}
	my %link = ( template => $template );
	foreach my $option (@options) {
		my ( $key, $value ) = split( /=/, $option, 2 );
		$key =~ tr/-/_/;
		if ( $key =~ /\A(?:after_reboot|barrier|only_succeeded|delegate)\z/ && !defined($value) ) {
			$link{$key} = JSON::true();
		} elsif ( $key eq 'require' && defined($value) ) {
			$link{require} = $value;
		} elsif ( $key eq 'when' && defined($value) ) {
			$link{when} = $value;
		} elsif ( $key =~ /\A(?:reboot_timeout|delay)\z/ && defined($value) ) {
			if ( $key eq 'delay' && $value eq '0' ) {
				$link{delay} = 0;
			} else {
				$link{$key} = $self->parse_age($value);
			}
		} else {
			die(      '--link "'
					. $spec
					. '" has a unknown option "'
					. $option
					. '", use when=succeeded|failed|always, after-reboot, reboot-timeout=AGE, delay=AGE, barrier, require=all|COUNT|PERCENT%, only-succeeded, or delegate'
					. "\n" );
		}
	} ## end foreach my $option (@options)

	return \%link;
} ## end sub parse_link

=head2 link_specs

Turns chain links back into --link values, as L</parse_link> takes,
joined by C<; >, leaving out defaults. Undef or none gives C<"">.

    $self->link_specs( [ { template => 'verify', when => 'succeeded', after_reboot => 1, reboot_timeout => 900, delay => 0 } ] );
    # 'verify,after-reboot,reboot-timeout=15m'

=cut

sub link_specs {
	my ( $self, $links ) = @_;

	my @specs;
	foreach my $link ( @{ $links // [] } ) {
		my @parts = ( $link->{template} );
		if ( defined( $link->{when} ) && $link->{when} ne 'succeeded' ) {
			push( @parts, 'when=' . $link->{when} );
		}
		if ( $link->{after_reboot} ) {
			push( @parts, 'after-reboot' );
			if ( defined( $link->{reboot_timeout} ) ) {
				push( @parts, 'reboot-timeout=' . $self->format_age( $link->{reboot_timeout} ) );
			}
		}
		if ( $link->{delay} ) {
			push( @parts, 'delay=' . $self->format_age( $link->{delay} ) );
		}
		if ( $link->{barrier} ) {
			push( @parts, 'barrier' );
			if ( defined( $link->{require} ) && $link->{require} ne 'all' ) {
				push( @parts, 'require=' . $link->{require} );
			}
			push( @parts, 'only-succeeded' ) if $link->{only_succeeded};
		}
		push( @parts, 'delegate' ) if $link->{delegate};
		push( @specs, join( ',', @parts ) );
	} ## end foreach my $link ( @{ $links // [] } )

	return join( '; ', @specs );
} ## end sub link_specs

1;
