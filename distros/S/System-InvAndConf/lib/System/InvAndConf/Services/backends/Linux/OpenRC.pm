package System::InvAndConf::Services::backends::Linux::OpenRC;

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

System::InvAndConf::Services::backends::Linux::OpenRC - services under OpenRC

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The runlevel services are enabled in.
our $RUNLEVEL = 'default';

# Where OpenRC keeps an entry for each started service.
our $STARTED_DIR = '/run/openrc/started';

=head1 DESCRIPTION

Via C<rc-service> and C<rc-update>, as on Alpine and Gentoo. Enabling
adds the service to the C<default> runlevel, and disabling removes it
from every runlevel it is in, so it no longer starts at boot. There is
no mask, and no targets but the host.

See L<System::InvAndConf::Services::backends::Linux> for what each method is for.

=head1 METHODS

=head2 can_manage

Returns 1.

=cut

sub can_manage {
	return 1;
}

=head2 actions

Returns every action but mask and unmask, plus set and unset.

=cut

sub actions {
	return qw(start stop restart reload enable disable set unset);
}

=head2 targets

Returns none.

=cut

sub targets {
	return ();
}

=head2 list

Lists via C<rc-service -l>, with enabled from C<rc-update show> and
running from L</running>.

=cut

sub list {
	my ( $class, $target ) = @_;

	my $names     = System::InvAndConf::Util::run_command( 'rc-service', '-l' );
	my $runlevels = _runlevels();
	return undef if !defined($names);
	return undef if !defined($runlevels);
	my $running_names = $class->running($target);
	if ( !defined($running_names) ) {
		$running_names = [];
	}
	my %running;
	foreach my $name ( @{$running_names} ) {
		$running{$name} = 1;
	}

	my @service_names;
	foreach my $line ( split( /\n/, $names ) ) {
		if ( $line =~ /\S/ ) {
			push( @service_names, $line );
		}
	}

	my @services;
	foreach my $name ( sort(@service_names) ) {
		my %service = (
			name            => $name,
			enabled         => 0,
			default_enabled => undef,
			running         => 0,
			description     => undef,
			rcvar           => undef
		);
		if ( defined( $runlevels->{$name} ) ) {
			$service{enabled} = 1;
		}
		if ( $running{$name} ) {
			$service{running} = 1;
		}
		push( @services, \%service );
	} ## end foreach my $name ( sort(@service_names) )

	return \@services;
} ## end sub list

=head2 enabled

The services in any runlevel, via C<rc-update show>.

=cut

sub enabled {
	my $runlevels = _runlevels();

	return undef if !defined($runlevels);

	return [ sort( keys( %{$runlevels} ) ) ];
}

=head2 running

The services with an entry in C</run/openrc/started>, or undef if it can
not be read.

=cut

sub running {
	my $dir_fh;
	if ( !opendir( $dir_fh, $STARTED_DIR ) ) {
		return undef;
	}
	my @names = grep { !/\A\./ } readdir($dir_fh);
	closedir($dir_fh);

	return [ sort(@names) ];
} ## end sub running

=head2 status

Checks each name via C<rc-service -e> and C<rc-service $name status>,
with enabled from C<rc-update show>. Each status also has C<runlevels>,
an array ref of the runlevels it is in.

=cut

sub status {
	my ( $class, $target, $names ) = @_;

	my $runlevels = _runlevels();
	my %status;
	foreach my $name ( @{$names} ) {
		# run_command_status returns the output and the exit code. The exit
		# is -1 if it could not be run, 0 if it exists or is running.
		my @exists_result = System::InvAndConf::Util::run_command_status( 'rc-service', '-e', $name );
		my $exists_exit   = $exists_result[1];
		if ( !defined($runlevels) || $exists_exit < 0 ) {
			$status{$name} = undef;
			next;
		}
		my $status_exit = 1;
		if ( $exists_exit == 0 ) {
			my @status_result = System::InvAndConf::Util::run_command_status( 'rc-service', $name, 'status' );
			$status_exit = $status_result[1];
		}
		my %service_status = (
			exists    => 0,
			enabled   => 0,
			running   => 0,
			masked    => 0,
			runlevels => $runlevels->{$name} // [],
		);
		if ( $exists_exit == 0 ) {
			$service_status{exists} = 1;
		}
		if ( defined( $runlevels->{$name} ) ) {
			$service_status{enabled} = 1;
		}
		if ( $status_exit == 0 ) {
			$service_status{running} = 1;
		}
		$status{$name} = \%service_status;
	} ## end foreach my $name ( @{$names} )

	return \%status;
} ## end sub status

=head2 steps

    System::InvAndConf::Services::backends::Linux::OpenRC->steps( 'disable', 'sshd', {}, { runlevels => [ 'boot', 'default' ] } );
    # ( { command => [ 'rc-update', 'del', 'sshd', 'boot' ] },
    #   { command => [ 'rc-update', 'del', 'sshd', 'default' ] } )

=cut

sub steps {
	my ( $class, $action, $name, $target, $status ) = @_;

	if ( $action eq 'enable' ) {
		return ( { command => [ 'rc-update', 'add', $name, $RUNLEVEL ] } );
	}
	if ( $action eq 'disable' ) {
		my $runlevels = $status->{runlevels};
		if ( !defined($runlevels) ) {
			$runlevels = [$RUNLEVEL];
		}
		my @steps;
		foreach my $runlevel ( @{$runlevels} ) {
			push( @steps, { command => [ 'rc-update', 'del', $name, $runlevel ] } );
		}
		return @steps;
	} ## end if ( $action eq 'disable' )

	return ( { command => [ 'rc-service', $name, $action ] } );
} ## end sub steps

=head2 var_facts

Returns kind C<file>, C</etc/conf.d/NAME>, which the service's init
script reads.

=cut

sub var_facts {
	my ( $class, $target, $name ) = @_;

	my $path    = $System::InvAndConf::Services::Vars::ROOT . '/etc/conf.d/' . $name;
	my $current = read_file( $path, err_mode => 'quiet' );

	return {
		kind    => 'file',
		path    => $path,
		current => $current,
		vars    => System::InvAndConf::Services::Vars::parse_shell_vars($current),
	};
} ## end sub var_facts

=head2 vars

Reads C</etc/conf.d/NAME> for each service. One not there gives an empty
hash ref, no vars being set, and one that can not be read undef.

=cut

sub vars {
	my ( $class, $target, $names ) = @_;

	my %vars;
	foreach my $name ( @{$names} ) {
		$vars{$name} = System::InvAndConf::Services::Vars::read_shell_vars(
			$System::InvAndConf::Services::Vars::ROOT . '/etc/conf.d/' . $name );
	}

	return \%vars;
} ## end sub vars

=head2 var_steps

Edits C</etc/conf.d/NAME>, or writes it if not there.

=cut

sub var_steps {
	my ( $class, $target, $name, $facts, $set, $unset ) = @_;

	return System::InvAndConf::Steps::file_step(
		path    => $facts->{path},
		current => $facts->{current},
		content => System::InvAndConf::Services::Vars::set_shell_vars( $facts->{current} // '', $set, $unset ),
	);
}

=head1 FUNCTIONS

=head2 parse_rc_update

Parses C<rc-update show> output into a hash ref of service names to
array refs of the runlevels each is in.

    parse_rc_update("                sshd |      default\n           hwclock | boot\n");
    # { sshd => ['default'], hwclock => ['boot'] }

=cut

sub parse_rc_update {
	my ($output) = @_;

	my %runlevels;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A\s*(\S+)\s*\|\s*(.*?)\s*\z/ ) {
			my $name   = $1;
			my $levels = $2;
			my @levels = split( /\s+/, $levels );
			$runlevels{$name} = \@levels if defined( $levels[0] );
		}
	}

	return \%runlevels;
} ## end sub parse_rc_update

# _runlevels
#
# Reads which runlevels each service is in.
#
# Returns the hash ref from parse_rc_update, or undef if rc-update could
# not be run.
#
# Example...
#   my $runlevels = _runlevels();    # { sshd => ['default'] }
sub _runlevels {
	my $output = System::InvAndConf::Util::run_command( 'rc-update', 'show' );

	return undef if !defined($output);

	return parse_rc_update($output);
}

1;
