package System::InvAndConf::Services::Stale;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Slurp              qw(read_file);
use System::InvAndConf::Area qw();
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Services::Stale - processes running binaries or libraries an upgrade replaced

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Put in front of /proc, so tests can point it at a fake tree.
our $ROOT = '';

# Globs of the deleted files not counted, as they are not binaries or
# libraries an upgrade replaces, such as shared memory and temp files.
our @IGNORE = ( '/tmp/*', '/var/tmp/*', '/dev/*', '/run/*', '/proc/*', '/sys/*', '/memfd:*', '/SYSV*', '*/.cache/*' );

# How many files of a process are kept.
our $MAX_FILES = 10;

# How far up the parents of a process are followed to find its service.
our $MAX_DEPTH = 64;

# The p_flag bit of a kernel process, P_KPROC in sys/proc.h, which ps
# gives as part of flags.
our $P_KPROC = 0x4;

=head1 SYNOPSIS

    use System::InvAndConf::Services::Stale;

    my $stale = System::InvAndConf::Services::Stale->find;
    # [ { pid => 812, command => 'nginx', user => 'www-data', files => [ '/usr/lib/x86_64-linux-gnu/libssl.so.3' ],
    #     service => 'nginx.service', jail => undef } ]

=head1 DESCRIPTION

Finds the processes still running a binary or library that was replaced
or removed since they started, as after an upgrade, so only their
services need restarting.

- Linux :: A process is stale if C</proc/PID/exe> or one of its
executable mappings in C</proc/PID/maps> is marked C<(deleted)>. Its
service is the systemd unit, or OpenRC service, its cgroup is in.
Processes in C<machine.slice>, those of containers, are left out, and
those in C<user.slice> are listed with no service, as they are not
services.

- FreeBSD :: A process is stale if C<procstat -b> has no path for its
binary, or C<procstat -v> has an executable vnode mapping without one.
Kernel processes, which have no binary, are left out.
As the names of deleted files are gone, the files are given as
C<(deleted binary)> and C<(deleted library)>. A file whose name the
kernel's name cache dropped looks the same, so a long running process
may be listed even if nothing changed. Its service is the one whose pid,
from L<System::InvAndConf::Services/list>, it is or descends from. Jails
share the host's pids, so their processes are found too, with C<jail>
set.

=head1 METHODS

=head2 find

Finds the stale processes. Returns an array ref of hash refs, sorted by
pid, of:

- pid :: The pid.

- command :: Its command name.

- user :: The user it runs as.

- files :: Array ref of the deleted files it has mapped, sorted, up to
C<$MAX_FILES>.

- service :: The name of its service, as
L<System::InvAndConf::Services/list> names it, or undef if it is not one's.

- jail :: FreeBSD only, the name of the jail it is in, else undef.

Returns undef if it can not be told, such as on another OS, without
C</proc>, or if C<procstat> fails.

- os :: The OS, as C<$OSNAME>. Default :: C<$OSNAME>

- ignore :: Array ref of globs, with C<*> and C<?>, of the deleted files
not counted. Linux only, as FreeBSD does not give their names. Default
:: C<@IGNORE>

- services :: FreeBSD only. Array ref of the services of the host and
its jails, hash refs of C<name>, C<pid>, and C<jail>, as from
L<System::InvAndConf::Services/list> with C<jail> added by the caller,
the jail's name or undef for the host.

    my $stale = System::InvAndConf::Services::Stale->find( os => 'freebsd',
        services => [ { name => 'nginx', pid => 812, jail => undef } ] );

=cut

sub find {
	my ( $class, %opts ) = @_;

	my $os     = lc( $opts{os}              // $OSNAME );
	my $ignore = _glob_regex( $opts{ignore} // \@IGNORE );

	return _linux($ignore)                            if $os eq 'linux';
	return _freebsd( $opts{services} // [], $ignore ) if $os eq 'freebsd';

	return undef;
} ## end sub find

=head2 inventory

Returns the stale processes as the rows of an inventory, as
C<services.stale_processes> of the report, a late part, see
L<System::InvAndConf/Late parts>, each a hash ref of C<pid>,
C<command>, C<username>, C<files>, comma separated, C<service>, and
C<oslvm>, C<jail/NAME> for one in a FreeBSD jail, else undef.

It also marks each row of C<services.rows>, of the host and of each
jail collected, with C<stale>, 1 if one of its processes is stale, else
0, and C<stale_files>, the files of those, sorted and comma separated,
or undef. The rows of other OSLVMs, such as nspawn containers, are left
without, as their processes are not looked at.

Takes C<collected>, the report, and C<ignore> and C<os>, as L</find>.
Returns undef if it can not be told, leaving the rows as they were, as
when the host's services were not collected.

    my $stale = System::InvAndConf::Services::Stale->inventory( collected => $report );
    # [ { pid => 812, command => 'nginx', username => 'www', files => '/usr/local/lib/libssl.so.12',
    #     service => 'nginx', oslvm => 'jail/www' } ]

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	require System::InvAndConf::Services;
	System::InvAndConf::Area::needed( $opts{collected}, 'services.rows' ) // return undef;
	my @rows  = @{ System::InvAndConf::Services::rows_in( $opts{collected} ) };
	my $found = eval {
		$class->find(
			services => [ map { { name => $_->{row}{name}, pid => $_->{row}{pid}, jail => $_->{jail} } } @rows ],
			( defined( $opts{ignore} ) ? ( ignore => $opts{ignore} ) : () ),
			( defined( $opts{os} )     ? ( os     => $opts{os} )     : () ),
		);
	};
	return undef if ref($found) ne 'ARRAY';

	# The stale files of each service, by the jail it is in, '' for the host.
	my ( @processes, %files_of );
	foreach my $process ( @{$found} ) {
		push(
			@processes,
			{
				pid      => $process->{pid},
				command  => $process->{command},
				username => $process->{user},
				files    => join( ',', @{ $process->{files} } ),
				service  => $process->{service},
				oslvm    => defined( $process->{jail} ) ? 'jail/' . $process->{jail} : undef,
			}
		);
		next if !defined( $process->{service} );
		$files_of{ $process->{jail} // '' }{ $process->{service} }{$_} = 1 foreach @{ $process->{files} };
	} ## end foreach my $process ( @{$found} )
	foreach my $entry (@rows) {
		my $files = $files_of{ $entry->{jail} // '' }{ $entry->{row}{name} };
		$entry->{row}{stale}       = $files ? 1                                      : 0;
		$entry->{row}{stale_files} = $files ? join( ',', sort( keys( %{$files} ) ) ) : undef;
	}

	return \@processes;
} ## end sub inventory

=head1 FUNCTIONS

=head2 parse_maps

Gives the deleted files of the executable mappings in the text of a
C</proc/PID/maps>, as an array ref, sorted and unique. Mappings of
inode 0 are left out, as they are not files.

- maps :: The text.

- ignore :: Optional regex of the files not counted.

    parse_maps("7f00-7f10 r-xp 00000000 08:01 1234 /usr/lib/libssl.so.3 (deleted)\n");    # [ '/usr/lib/libssl.so.3' ]

=cut

sub parse_maps {
	my ( $maps, $ignore ) = @_;

	my %files;
	foreach my $line ( split( /\n/, $maps // '' ) ) {
		next if $line !~ /\A\S+\s+(\S+)\s+\S+\s+\S+\s+([0-9]+)\s+(\/.*) \(deleted\)\z/;
		my ( $perms, $inode, $path ) = ( $1, $2, $3 );
		next if $perms                    !~ /x/ || $inode == 0;
		next if defined($ignore) && $path =~ $ignore;
		$files{$path} = 1;
	}

	return [ sort( keys(%files) ) ];
} ## end sub parse_maps

=head2 parse_cgroup

Says whose a process is from the text of its C</proc/PID/cgroup>.
Returns a hash ref of C<service>, the systemd unit, such as
C<nginx.service>, or OpenRC service, or undef, and C<container>, 1 if it
is in C<machine.slice>, else 0.

    parse_cgroup("0::/system.slice/nginx.service\n");    # { service => 'nginx.service', container => 0 }

=cut

sub parse_cgroup {
	my ($cgroup) = @_;

	my %owner = ( service => undef, container => 0 );
	foreach my $line ( split( /\n/, $cgroup // '' ) ) {
		my $path = ( split( /:/, $line, 3 ) )[2] // '';
		if ( $path =~ m{(?:\A|/)machine\.slice(?:/|\z)} ) {
			$owner{container} = 1;
			next;
		}
		next if $path =~ m{(?:\A|/)user\.slice(?:/|\z)};
		if ( $path =~ m{.*/([^/]+\.service)(?:/|\z)} ) {
			$owner{service} = $1;
		} elsif ( $path =~ m{(?:\A|/)openrc\.([^/]+)} ) {
			$owner{service} = $1;
		}
	} ## end foreach my $line ( split( /\n/, $cgroup // '' ))
	$owner{service} = undef if $owner{container};

	return \%owner;
} ## end sub parse_cgroup

=head2 parse_procstat_vm

Gives the pids with an executable vnode mapping without a path, from the
decoded C<procstat --libxo json -a -v>, as a hash ref of pids to 1.

    parse_procstat_vm( { procstat => { vm => { 812 => { vm => [
        { kve_type => 'vnode', kve_protection => { exec => 1 }, kve_path => '' } ] } } } } );
    # { 812 => 1 }

=cut

sub parse_procstat_vm {
	my ($data) = @_;

	my $listed = ref( $data->{procstat} ) eq 'HASH' ? $data->{procstat}{vm} : undef;
	return {} if ref($listed) ne 'HASH';

	my %pids;
	foreach my $pid ( keys( %{$listed} ) ) {
		my $entries = ref( $listed->{$pid} ) eq 'HASH' ? $listed->{$pid}{vm} : undef;
		next if ref($entries) ne 'ARRAY';
		foreach my $entry ( grep { ref($_) eq 'HASH' } @{$entries} ) {
			next if ( $entry->{kve_type} // '' ) ne 'vnode' || !$entry->{kve_protection}{exec};
			next if ( $entry->{kve_path} // '' ) ne '';
			$pids{$pid} = 1;
			last;
		}
	}

	return \%pids;
} ## end sub parse_procstat_vm

=head2 parse_procstat_binary

Gives the pids whose binary has a path, from the decoded C<procstat
--libxo json -a -b>, as a hash ref of pids to 1. Kernel processes have
C<-> and a process whose binary was deleted an empty entry, so neither is
in it.

    parse_procstat_binary(
        { procstat => { binary => { 0 => { pathname => '-' }, 813 => { pathname => '/usr/sbin/cron' }, 830 => {} } } }
    );
    # { 813 => 1 }

=cut

sub parse_procstat_binary {
	my ($data) = @_;

	my $listed = ref( $data->{procstat} ) eq 'HASH' ? $data->{procstat}{binary} : undef;
	return {} if ref($listed) ne 'HASH';

	my %pids;
	foreach my $pid ( keys( %{$listed} ) ) {
		my $path = ref( $listed->{$pid} ) eq 'HASH' ? $listed->{$pid}{pathname} : undef;
		$pids{$pid} = 1 if defined($path) && $path =~ m{\A/};
	}

	return \%pids;
} ## end sub parse_procstat_binary

# _linux
#
# Finds the stale processes on Linux, via /proc.
#
# Args...
#   - ignore :: Regex of the deleted files not counted.
#
# Returns the array ref find returns, or undef without /proc.
#
# Example...
#   _linux(qr/\A\/tmp\//);    # [ { pid => 812, command => 'nginx', ... } ]
sub _linux {
	my ($ignore) = @_;

	my $proc = $ROOT . '/proc';
	opendir( my $proc_dir, $proc ) or return undef;
	my @pids = sort { $a <=> $b } grep { /\A[0-9]+\z/ } readdir($proc_dir);
	closedir($proc_dir);

	my @stale;
	foreach my $pid (@pids) {
		my $maps = read_file( $proc . '/' . $pid . '/maps', err_mode => 'quiet' );
		next if !defined($maps);
		my %files = map { $_ => 1 } @{ parse_maps( $maps, $ignore ) };
		my $exe   = readlink( $proc . '/' . $pid . '/exe' );
		if ( defined($exe) && $exe =~ /\A(\/.*) \(deleted\)\z/ && $1 !~ $ignore ) {
			$files{$1} = 1;
		}
		next if !%files;
		my $owner = parse_cgroup( scalar( read_file( $proc . '/' . $pid . '/cgroup', err_mode => 'quiet' ) ) );
		next if $owner->{container};
		my $command = read_file( $proc . '/' . $pid . '/comm', err_mode => 'quiet' ) // '';
		chomp($command);
		my $status = read_file( $proc . '/' . $pid . '/status', err_mode => 'quiet' ) // '';
		my $user;

		if ( $status =~ /^Uid:\s+([0-9]+)/m ) {
			$user = getpwuid($1) // $1;
		}
		my @files = sort( keys(%files) );
		splice( @files, $MAX_FILES ) if @files > $MAX_FILES;
		push(
			@stale,
			{
				pid     => $pid + 0,
				command => $command,
				user    => $user,
				files   => \@files,
				service => $owner->{service},
				jail    => undef,
			}
		);
	} ## end foreach my $pid (@pids)

	return \@stale;
} ## end sub _linux

# _freebsd
#
# Finds the stale processes on FreeBSD, via procstat and ps.
#
# Args...
#   - services :: Array ref of hash refs of name, pid, and jail, as find
#     takes them.
#   - ignore :: Not used, as procstat does not name deleted files.
#
# Returns the array ref find returns, or undef if ps or procstat fail.
#
# Example...
#   _freebsd( [ { name => 'nginx', pid => 812, jail => undef } ] );
#   # [ { pid => 813, command => 'nginx', user => 'www', files => [ '(deleted library)' ], service => 'nginx',
#   #     jail => undef } ]
sub _freebsd {
	my ($services) = @_;

	# procstat before ps, so a process started in between is not in the
	# procstat -v output and one that exited is not in ps, either way not
	# taken for one whose binary is gone.
	my $vm = System::InvAndConf::Util::libxo_json( 'procstat', '-h', '-a', '-v' );
	return undef if !defined($vm) || ref( $vm->{procstat} ) ne 'HASH' || ref( $vm->{procstat}{vm} ) ne 'HASH';
	my $binaries = System::InvAndConf::Util::libxo_json( 'procstat', '-h', '-a', '-b' );
	return undef if !defined($binaries) || ref( $binaries->{procstat} ) ne 'HASH';
	return undef if ref( $binaries->{procstat}{binary} ) ne 'HASH';
	my $listed = System::InvAndConf::Util::freebsd_processes(qw(pid ppid jid user comm flags));
	return undef if !defined($listed);

	my %processes;
	foreach my $process ( @{$listed} ) {
		# Kernel processes, P_KPROC, have no binary.
		next if hex( $process->{flags} // 0 ) & $P_KPROC;
		$processes{ $process->{pid} } = {
			ppid    => $process->{ppid},
			jid     => $process->{jid},
			user    => $process->{user},
			command => $process->{comm},
		};
	}
	my $jails = System::InvAndConf::Util::freebsd_jails();
	my %service_of;
	foreach my $service ( @{$services} ) {
		next if !defined( $service->{pid} ) || !defined( $service->{name} );
		$service_of{ $service->{pid} } = $service;
	}

	my $libraries  = parse_procstat_vm($vm);
	my $has_binary = parse_procstat_binary($binaries);
	my %in_vm      = map { $_ => 1 } keys( %{ $vm->{procstat}{vm} } );
	my %no_binaries = map { $_ => 1 } grep { $in_vm{$_} && !$has_binary->{$_} } keys(%processes);
	my @stale;
	foreach my $pid ( sort { $a <=> $b } grep { $processes{$_} } keys( %{ { %{$libraries}, %no_binaries } } ) ) {
		my $process = $processes{$pid};
		my @files;
		push( @files, '(deleted binary)' )  if $no_binaries{$pid};
		push( @files, '(deleted library)' ) if $libraries->{$pid};
		# Its service is the first one up its parents.
		my ( $service, $at, $depth ) = ( undef, $pid, 0 );
		while ( defined($at) && $at > 1 && $depth++ < $MAX_DEPTH ) {
			if ( $service_of{$at} ) {
				$service = $service_of{$at};
				last;
			}
			$at = $processes{$at} ? $processes{$at}{ppid} : undef;
		}
		my $jail = $process->{jid} ? $jails->{ $process->{jid} }{name} // $process->{jid} : undef;
		push(
			@stale,
			{
				pid     => $pid + 0,
				command => $process->{command},
				user    => $process->{user},
				files   => \@files,
				service => defined($service) ? $service->{name} : undef,
				jail    => $jail,
			}
		);
	} ## end foreach my $pid ( sort { $a <=> $b } grep { $processes...})

	return \@stale;
} ## end sub _freebsd

# _glob_regex
#
# Turns globs into one regex matching any of them as a whole.
#
# Args...
#   - globs :: Array ref of globs, with * and ?.
#
# Returns the regex, or one matching nothing for no globs.
#
# Example...
#   _glob_regex( [ '/tmp/*', '/memfd:*' ] );    # qr/\A(?:\/tmp\/.*|\/memfd\:.*)\z/
sub _glob_regex {
	my ($globs) = @_;

	my @patterns;
	foreach my $glob ( @{$globs} ) {
		my $pattern = quotemeta($glob);
		$pattern =~ s/\\\*/.*/g;
		$pattern =~ s/\\\?/./g;
		push( @patterns, $pattern );
	}
	return qr/(?!)/ if !@patterns;
	my $joined = join( '|', @patterns );

	return qr/\A(?:$joined)\z/;
} ## end sub _glob_regex

1;
