package System::InvAndConf::Services::backends::Linux::systemd;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Services::backends::Linux';
use File::Slurp                        qw(read_file);
use System::InvAndConf::Util           qw();
use System::InvAndConf::Services::Vars qw();
use System::InvAndConf::Steps          qw();

=head1 NAME

System::InvAndConf::Services::backends::Linux::systemd - services under systemd

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Unit file states that mean enabled, or not. Any other, such as static
# or indirect, can not be enabled or disabled.
our %ENABLED = (
	'enabled'         => 1,
	'enabled-runtime' => 1,
	'disabled'        => 0,
	'masked'          => 0,
	'masked-runtime'  => 0,
);

# Vendor presets, from list-unit-files, to if the unit is enabled by
# default.
our %PRESETS = ( enabled => 1, disabled => 0 );

# Active states that count as running.
our %RUNNING = (
	active       => 1,
	reloading    => 1,
	activating   => 1,
	deactivating => 1,
);

# How many units one systemctl show is asked about at a time, see vars.
our $SHOW_BATCH = 200;

=head1 DESCRIPTION

Via C<systemctl>, with C<--no-ask-password> so it never prompts, and
C<-M> for a machine target, such as a nspawn container. Every action is
supported, including mask and unmask.

Names without a suffix are taken by systemctl as C<.service> units.
Status goes by C<systemctl show>, so an alias, such as C<sshd> for
C<ssh.service> on Debian, is the unit it points at.

See L<System::InvAndConf::Services::backends::Linux> for what each method is for.

=head1 METHODS

=head2 can_manage

Returns 1.

=cut

sub can_manage {
	return 1;
}

=head2 actions

Returns every action, set and unset included.

=cut

sub actions {
	return qw(start stop restart reload enable disable mask unmask set unset);
}

=head2 targets

Returns C<machine>.

=cut

sub targets {
	return ('machine');
}

=head2 list

Lists service units via C<systemctl list-units --all> and
C<systemctl list-unit-files>, leaving out templates such as
C<getty@.service>, which can not be started without an instance.
Enabled by default is the vendor preset, undef where there is none.

=cut

sub list {
	my ( $class, $target ) = @_;

	my @systemctl = ( 'systemctl', _machine($target), '--no-pager', '--no-legend' );
	my $units = System::InvAndConf::Util::run_command( @systemctl, 'list-units', '--type=service', '--all', '--plain' );
	my $files = System::InvAndConf::Util::run_command( @systemctl, 'list-unit-files', '--type=service' );
	return undef if !defined($units);
	return undef if !defined($files);

	my %services;
	foreach my $file ( @{ parse_unit_files($files) } ) {
		next if $file->{name} =~ /\@\.service\z/;
		$services{ $file->{name} } = {
			name            => $file->{name},
			enabled         => $ENABLED{ $file->{state} },
			default_enabled => $PRESETS{ $file->{preset} // '' },
			running         => 0,
			description     => undef,
			rcvar           => undef,
		};
	} ## end foreach my $file ( @{ parse_unit_files($files) ...})
	foreach my $unit ( @{ parse_list_units($units) } ) {
		$services{ $unit->{name} } //=
			{ name => $unit->{name}, enabled => undef, default_enabled => undef, rcvar => undef };
		$services{ $unit->{name} }{running} = 0;
		if ( $RUNNING{ $unit->{active} } ) {
			$services{ $unit->{name} }{running} = 1;
		}
		$services{ $unit->{name} }{description} = $unit->{description};
	}

	my @sorted_services;
	foreach my $name ( sort( keys(%services) ) ) {
		push( @sorted_services, $services{$name} );
	}

	return \@sorted_services;
} ## end sub list

=head2 enabled

Via C<systemctl list-unit-files --state=enabled,enabled-runtime>,
leaving out templates.

=cut

sub enabled {
	my ( $class, $target ) = @_;

	my $output = System::InvAndConf::Util::run_command( 'systemctl', _machine($target), '--no-pager', '--no-legend',
		'list-unit-files', '--type=service', '--state=enabled,enabled-runtime' );
	return undef if !defined($output);

	# Templates, such as getty@.service, are left out.
	my @names;
	foreach my $file ( @{ parse_unit_files($output) } ) {
		if ( $file->{name} !~ /\@\.service\z/ ) {
			push( @names, $file->{name} );
		}
	}

	return [ sort(@names) ];
} ## end sub enabled

=head2 running

Via C<systemctl list-units --state=running>.

=cut

sub running {
	my ( $class, $target ) = @_;

	my $output = System::InvAndConf::Util::run_command( 'systemctl', _machine($target), '--no-pager', '--no-legend',
		'list-units', '--type=service', '--state=running', '--plain' );
	return undef if !defined($output);

	my @names;
	foreach my $unit ( @{ parse_list_units($output) } ) {
		push( @names, $unit->{name} );
	}

	return [ sort(@names) ];
} ## end sub running

=head2 status

Checks each name via C<systemctl show>.

=cut

sub status {
	my ( $class, $target, $names ) = @_;

	my %status;
	foreach my $name ( @{$names} ) {
		my $output = System::InvAndConf::Util::run_command(
			'systemctl', _machine($target), '--no-pager', 'show',          '-p', 'LoadState',
			'-p',        'ActiveState',     '-p',         'UnitFileState', '--', $name
		);
		$status{$name} = undef;
		if ( defined($output) ) {
			$status{$name} = status_from_show( parse_show($output) );
		}
	} ## end foreach my $name ( @{$names} )

	return \%status;
} ## end sub status

=head2 steps

    System::InvAndConf::Services::backends::Linux::systemd->steps( 'start', 'nginx', { machine => 'web' }, $status );
    # ( { command => [ 'systemctl', '-M', 'web', '--no-ask-password', 'start', '--', 'nginx' ] } )

=cut

sub steps {
	my ( $class, $action, $name, $target ) = @_;

	return ( { command => [ 'systemctl', _machine($target), '--no-ask-password', $action, '--', $name ] } );
}

=head2 var_facts

Finds where a unit's vars are kept. If its C<EnvironmentFiles>, from
C<systemctl show>, include one under C</etc/default> or
C</etc/sysconfig>, the last of them, kind C<file>, as the unit already
reads it and a later file's var wins. A var set only in an earlier one
is not seen, so can not be unset. Otherwise a drop-in of its own,
C</etc/systemd/system/UNIT.d/NAME-vars.conf>, kind C<dropin>, NAME
being L<System::InvAndConf::Util/tool_name>.
A name without a suffix is taken as a C<.service> unit.

=cut

sub var_facts {
	my ( $class, $target, $name ) = @_;

	my $unit = _unit($name);

	my $files
		= System::InvAndConf::Util::run_command( 'systemctl', 'show', '-p', 'EnvironmentFiles', '--value', '--',
			$unit );
	# the last, as a later file's var wins
	my $env_file = env_files($files)->[-1];
	if ( defined($env_file) ) {
		my $path    = $System::InvAndConf::Services::Vars::ROOT . $env_file;
		my $current = read_file( $path, err_mode => 'quiet' );
		return {
			kind    => 'file',
			path    => $path,
			current => $current,
			vars    => System::InvAndConf::Services::Vars::parse_shell_vars($current),
		};
	} ## end if ( defined($env_file) )

	my $path
		= $System::InvAndConf::Services::Vars::ROOT
		. '/etc/systemd/system/'
		. $unit . '.d/'
		. System::InvAndConf::Util::tool_name()
		. '-vars.conf';
	my $current = read_file( $path, err_mode => 'quiet' );

	return {
		kind    => 'dropin',
		path    => $path,
		current => $current,
		vars    => System::InvAndConf::Services::Vars::parse_dropin($current),
	};
} ## end sub var_facts

=head2 vars

One C<systemctl show -p Id -p EnvironmentFiles> for all the units,
C<$SHOW_BATCH> at a time, then each unit's env files under
C</etc/default> or C</etc/sysconfig>, read in order, a later file's var
winning, as systemd takes them, over those of the drop-in
L</var_steps> writes, C</etc/systemd/system/UNIT.d/NAME-vars.conf>,
as C<EnvironmentFile=> wins over C<Environment=>. A unit with none gives
an empty hash ref. One is undef if systemctl fails, or an env file or the
drop-in of its is there but can not be read. An env file not there is
passed over. Machines are not supported, their files being inside the
machine.

=cut

sub vars {
	my ( $class, $target, $names ) = @_;

	my @names_left = @{$names};
	my %vars;
	while ( defined( $names_left[0] ) ) {
		my @batch_names = splice( @names_left, 0, $SHOW_BATCH );
		my @batch_units;
		foreach my $name (@batch_names) {
			push( @batch_units, _unit($name) );
		}
		my $output = System::InvAndConf::Util::run_command( 'systemctl', '--no-pager', 'show', '-p', 'Id', '-p',
			'EnvironmentFiles', '--', @batch_units );
		if ( !defined($output) ) {
			foreach my $name (@batch_names) {
				$vars{$name} = undef;
			}
			next;
		}
		# A block per unit, in the order asked. Id is the unit an alias
		# points at, so blocks are only picked out by it when the count is
		# not what was asked.
		my $shown = parse_show_all($output);
		if ( @{$shown} != @batch_units ) {
			my %block_of;
			foreach my $block ( @{$shown} ) {
				$block_of{ $block->{Id} // '' } = $block;
			}
			$shown = [];
			foreach my $unit (@batch_units) {
				push( @{$shown}, $block_of{$unit} );
			}
		} ## end if ( @{$shown} != @batch_units )
		foreach my $index ( 0 .. $#batch_names ) {
			my $block = $shown->[$index];
			$vars{ $batch_names[$index] } = undef;
			next if !defined($block);
			my $env_vars = _env_file_vars( env_files( $block->{EnvironmentFiles} ) );
			next if !defined($env_vars);
			# the drop-in var_steps writes, its Environment= lines below the env
			# files, as EnvironmentFile= wins over Environment=
			my $dropin_path
				= $System::InvAndConf::Services::Vars::ROOT
				. '/etc/systemd/system/'
				. $batch_units[$index] . '.d/'
				. System::InvAndConf::Util::tool_name()
				. '-vars.conf';
			my $dropin_text = read_file( $dropin_path, err_mode => 'quiet' );
			next if -e $dropin_path && !defined($dropin_text);
			$vars{ $batch_names[$index] }
				= { %{ System::InvAndConf::Services::Vars::parse_dropin($dropin_text) }, %{$env_vars} };
		} ## end foreach my $index ( 0 .. $#batch_names )
	} ## end while ( defined( $names_left[0] ) )

	return \%vars;
} ## end sub vars

=head2 var_steps

For an env file, edits it. For a drop-in, rewrites it, deleting it once
empty, then runs C<systemctl daemon-reload>. Only vars in the drop-in
can be unset, not those set by the unit itself.

=cut

sub var_steps {
	my ( $class, $target, $name, $facts, $set, $unset ) = @_;

	if ( $facts->{kind} eq 'file' ) {
		return System::InvAndConf::Steps::file_step(
			path    => $facts->{path},
			current => $facts->{current},
			content => System::InvAndConf::Services::Vars::set_shell_vars( $facts->{current} // '', $set, $unset ),
		);
	}

	my %vars = %{ $facts->{vars} };
	foreach my $name ( keys( %{$set} ) ) {
		$vars{$name} = $set->{$name};
	}
	foreach my $name ( @{$unset} ) {
		delete( $vars{$name} );
	}
	my @steps = System::InvAndConf::Steps::file_step(
		path         => $facts->{path},
		current      => $facts->{current},
		content      => System::InvAndConf::Services::Vars::dropin_content( \%vars ),
		delete_empty => 1,
	);
	if ( defined( $steps[0] ) ) {
		push( @steps, { command => [ 'systemctl', 'daemon-reload' ] } );
	}

	return @steps;
} ## end sub var_steps

=head1 FUNCTIONS

=head2 parse_show

Parses C<systemctl show> output for one unit into a hash ref of its
properties.

    parse_show("LoadState=loaded\nActiveState=active\n");
    # { LoadState => 'loaded', ActiveState => 'active' }

=cut

sub parse_show {
	my ($output) = @_;

	my %properties;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A([A-Za-z]+)=(.*)\z/ ) {
			my $property = $1;
			my $value    = $2;
			$properties{$property} = $value;
		}
	}

	return \%properties;
} ## end sub parse_show

=head2 parse_show_all

Parses C<systemctl show> output for several units, the properties of
each in a block, blank line separated, in the order the units were
given, into an array ref of hash refs of each unit's properties. A
property printed more than once, as C<EnvironmentFiles> is with a line a
file, has its values joined with newlines.

    parse_show_all("Id=cron.service\nEnvironmentFiles=/etc/default/cron (ignore_errors=yes)\n\nId=web.service\n");
    # [ { Id => 'cron.service', EnvironmentFiles => '/etc/default/cron (ignore_errors=yes)' },
    #   { Id => 'web.service' } ]

=cut

sub parse_show_all {
	my ($output) = @_;

	my @units;
	my $properties;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line !~ /\S/ ) {
			$properties = undef;
			next;
		}
		if ( !defined($properties) ) {
			$properties = {};
			push( @units, $properties );
		}
		if ( $line =~ /\A([A-Za-z]+)=(.*)\z/ ) {
			my $property = $1;
			my $value    = $2;
			if ( defined( $properties->{$property} ) ) {
				$properties->{$property} .= "\n" . $value;
			} else {
				$properties->{$property} = $value;
			}
		}
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@units;
} ## end sub parse_show_all

=head2 env_files

Picks the env files a unit reads out of its C<EnvironmentFiles>, as
C<systemctl show> prints them, one a line with C<(ignore_errors=...)>
after each, keeping those under C</etc/default> or C</etc/sysconfig>, in
order. Returns an array ref of their paths.

    env_files("/etc/default/cron (ignore_errors=yes)\n/run/cron.env (ignore_errors=no)\n");
    # [ '/etc/default/cron' ]

=cut

sub env_files {
	my ($text) = @_;

	my @paths;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ m{\A(/etc/(?:default|sysconfig)/[A-Za-z0-9_.\@:+\-]+)} ) {
			push( @paths, $1 );
		}
	}

	return \@paths;
} ## end sub env_files

=head2 status_from_show

Turns the properties from L</parse_show> into a status hash ref, as for
L<System::InvAndConf::Services/status>.

    status_from_show( { LoadState => 'masked', ActiveState => 'inactive', UnitFileState => 'masked' } );
    # { exists => 1, enabled => 0, running => 0, masked => 1, enable_state => 'masked' }

=cut

sub status_from_show {
	my ($properties) = @_;

	my $load_state   = $properties->{LoadState}     // '';
	my $enable_state = $properties->{UnitFileState} // '';

	my %status = (
		exists       => 1,
		enabled      => $ENABLED{$enable_state},
		running      => 0,
		masked       => 0,
		enable_state => $enable_state,
	);
	if ( $load_state eq 'not-found' ) {
		$status{exists} = 0;
	}
	if ( $RUNNING{ $properties->{ActiveState} // '' } ) {
		$status{running} = 1;
	}
	if ( $load_state eq 'masked' || $enable_state =~ /\Amasked/ ) {
		$status{masked} = 1;
	}
	if ( $enable_state eq '' ) {
		$status{enable_state} = undef;
	}

	return \%status;
} ## end sub status_from_show

=head2 parse_list_units

Parses C<systemctl list-units --plain --no-legend> output into an array
ref of hash refs of C<name>, C<load>, C<active>, C<sub>, and
C<description>.

=cut

sub parse_list_units {
	my ($output) = @_;

	my @units;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		$line =~ s/\A\s+//;
		my @fields = split( /\s+/, $line, 5 );
		next if !defined( $fields[3] );
		push(
			@units,
			{
				name        => $fields[0],
				load        => $fields[1],
				active      => $fields[2],
				sub         => $fields[3],
				description => $fields[4],
			}
		);
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@units;
} ## end sub parse_list_units

=head2 parse_unit_files

Parses C<systemctl list-unit-files --no-legend> output into an array ref
of hash refs of C<name> and C<state>, and C<preset>, the vendor preset,
or undef where there is none, as before systemd 245 or for C<->.

=cut

sub parse_unit_files {
	my ($output) = @_;

	my @files;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A\s*(\S+)\s+(\S+)(?:\s+(\S+))?/ ) {
			my $name   = $1;
			my $state  = $2;
			my $preset = $3;
			if ( defined($preset) && $preset eq q{-} ) {
				$preset = undef;
			}
			push( @files, { name => $name, state => $state, preset => $preset } );
		}
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@files;
} ## end sub parse_unit_files

# _unit
#
# Gives the unit name of a service, a name without a suffix being a
# .service unit, as systemctl takes it.
#
# Args...
#   - name :: The service name, such as 'nginx' or 'getty@tty1.service'.
#
# Returns the unit name as a string.
#
# Example...
#   _unit('nginx');    # 'nginx.service'
sub _unit {
	my ($name) = @_;

	my $unit = $name;
	if ( $unit !~ /\./ ) {
		$unit .= '.service';
	}

	return $unit;
} ## end sub _unit

# _env_file_vars
#
# Reads a unit's env files, in order, a later file's var winning, as
# systemd takes them.
#
# Args...
#   - paths :: Array ref of the files, as from env_files, without
#     $System::InvAndConf::Services::Vars::ROOT.
#
# Returns a hash ref of var names to values, empty if there are no files
# or none are there, or undef if one is there but can not be read.
#
# Example...
#   _env_file_vars( ['/etc/default/cron'] );    # { EXTRA_OPTS => '-L 15' }
sub _env_file_vars {
	my ($paths) = @_;

	my %vars;
	foreach my $path ( @{$paths} ) {
		my $file_vars
			= System::InvAndConf::Services::Vars::read_shell_vars( $System::InvAndConf::Services::Vars::ROOT . $path );
		return undef if !defined($file_vars);
		foreach my $name ( keys( %{$file_vars} ) ) {
			$vars{$name} = $file_vars->{$name};
		}
	}

	return \%vars;
} ## end sub _env_file_vars

# _machine
#
# Gives the systemctl args for a target.
#
# Args...
#   - target :: A normalized target hash ref.
#
# Returns ( '-M', $machine ) for a machine, else an empty list.
#
# Example...
#   _machine( { machine => 'web' } );    # ( '-M', 'web' )
sub _machine {
	my ($target) = @_;

	return ( '-M', $target->{machine} ) if defined( $target->{machine} );

	return ();
}

1;
