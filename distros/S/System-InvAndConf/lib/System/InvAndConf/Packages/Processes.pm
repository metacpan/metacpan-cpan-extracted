package System::InvAndConf::Packages::Processes;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use File::Slurp                                     qw(read_file);
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Packages::Inventory::Owners qw();
use System::InvAndConf::Packages::Target            qw();

=head1 NAME

System::InvAndConf::Packages::Processes - the packages running processes use, their binaries and libraries

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# How far up the parents of a process are followed to find its service.
our $MAX_DEPTH = 64;

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Processes;

    # what the processes holding a socket use
    my $packages = System::InvAndConf::Packages::Processes::packages( pids => [ 812, 901 ] );
    # { 812 => [ 'libc6', 'libssl3t64', 'openssh-server' ], 901 => [ 'libc6', 'libssl3t64', 'nginx' ] }

    # every package something on the host is running
    my $processes = System::InvAndConf::Packages::Processes::processes();
    my $host      = [ grep { !defined( $_->{jail} ) && !$_->{other_root} } @{$processes} ];
    my $running   = System::InvAndConf::Packages::Processes::running( processes => $host );
    # [ { package => 'nginx', commands => ['nginx'], services => ['nginx.service'] }, ... ]

=head1 DESCRIPTION

Finds the files a process runs, its binary and, unless told not to, the
libraries it has mapped executable, then which packages installed them,
via L<System::InvAndConf::Packages::Inventory::Owners>.

Each process is looked up where its files are. On Linux, one in another
mount namespace, such as a container's, is looked up under its
C</proc/PID/root> with that root's own package database. On FreeBSD, a
jailed one is looked up in its jail via C<pkg -j>, with the jail's path
taken off its files.

- Linux :: C</proc/PID/exe> and the executable file mappings of
C</proc/PID/maps>.

- FreeBSD :: C<procstat -b> and the executable vnode mappings of
C<procstat -v>, both as libxo JSON.

Other OSes give nothing.

=head1 FUNCTIONS

=head2 packages

Returns a hash ref of pids to array refs of the packages their files
came from, sorted. A pid that is gone, or whose files could not be
looked up, is left out. One whose files no package has gets an empty
array ref.

- pids :: Array ref of pids, as the host sees them.

- libraries :: If false, only the binary counts. Default :: 1

- os :: The OS, as C<$OSNAME>. Default :: C<$OSNAME>

    packages( pids => [812], libraries => 0 );    # { 812 => ['openssh-server'] }

=cut

sub packages {
	my (%opts) = @_;

	my $os        = lc( $opts{os} // $OSNAME );
	my $libraries = $opts{libraries} // 1;
	my %pids      = map { $_ => 1 } grep { defined($_) && /\A[0-9]+\z/ } @{ $opts{pids} // [] };
	return {} if !%pids;

	my $where;
	if ( $os eq 'linux' ) {
		$where = _linux_files( [ sort { $a <=> $b } keys(%pids) ], $libraries );
	} elsif ( $os eq 'freebsd' ) {
		$where = _freebsd_files( [ sort { $a <=> $b } keys(%pids) ], $libraries );
	} else {
		return {};
	}

	my %packages;
	foreach my $group ( @{$where} ) {
		my %paths  = map { $_ => 1 } map { @{$_} } values( %{ $group->{files} } );
		my $owners = eval {
			System::InvAndConf::Packages::Inventory::Owners->collect(
				paths  => [ keys(%paths) ],
				target => $group->{target},
				os     => $os
			);
		};
		next if !defined($owners);
		foreach my $pid ( keys( %{ $group->{files} } ) ) {
			my %pid_packages = map { $_ => 1 } grep { defined($_) } map { $owners->{$_} } @{ $group->{files}{$pid} };
			$packages{$pid} = [ sort( keys(%pid_packages) ) ];
		}
	} ## end foreach my $group ( @{$where} )

	return \%packages;
} ## end sub packages

=head2 processes

Lists the processes, as an array ref of hash refs sorted by pid, of:

- pid :: The pid.

- command :: Its command name.

- service :: Its service, as from L<System::InvAndConf::Services/list>, or undef.
On Linux, the systemd unit or OpenRC service of its cgroup.

- mnt_ns :: Its mount namespace on Linux, such as C<mnt:[4026531841]>,
else undef.

- other_root :: 1 if on Linux its mount namespace is not this
process's and its root is not / either, as for a container's, else 0. A
service with PrivateTmp, a namespace of its own on the host's root, is
0.

- jail :: On FreeBSD, the name of the jail it is in, else undef.

Kernel threads are left out. Returns undef if it can not be told, such
as on another OS or if C<ps> fails. Takes...

- os :: The OS, as C<$OSNAME>. Default :: C<$OSNAME>

- services :: FreeBSD only. Array ref of hash refs of C<name>, C<pid>,
and C<jail>, the services of the host and each jail as from
L<System::InvAndConf::Services/list>, with C<jail> added by the caller,
the jail's name or undef for the host. A process's service is the first
found up its parents.

    processes();
    # [ { pid => 812, command => 'sshd', service => 'ssh.service', mnt_ns => 'mnt:[4026531841]', other_root => 0,
    #     jail => undef } ]

=cut

sub processes {
	my (%opts) = @_;

	my $os = lc( $opts{os} // $OSNAME );
	return _linux_processes()                          if $os eq 'linux';
	return _freebsd_processes( $opts{services} // [] ) if $os eq 'freebsd';

	return undef;
}

=head2 running

Returns an array ref of the packages some of the processes use, sorted,
as hash refs of C<package>, and C<commands> and C<services>, sorted
array refs of the commands and services using it.

- processes :: Array ref of processes, as from L</processes>.

- libraries, os :: As for L</packages>.

    running( processes => [ { pid => 812, command => 'sshd', service => 'ssh.service' } ], libraries => 0 );
    # [ { package => 'openssh-server', commands => ['sshd'], services => ['ssh.service'] } ]

=cut

sub running {
	my (%opts) = @_;

	my @processes = @{ $opts{processes} // [] };
	my $packages  = packages( %opts, pids => [ map { $_->{pid} } @processes ] );

	my %using;
	foreach my $process (@processes) {
		foreach my $package ( @{ $packages->{ $process->{pid} } // [] } ) {
			$using{$package}{commands}{ $process->{command} } = 1 if defined( $process->{command} );
			$using{$package}{services}{ $process->{service} } = 1 if defined( $process->{service} );
			$using{$package}{commands} //= {};
			$using{$package}{services} //= {};
		}
	}

	return [
		map {
			{
				package  => $_,
				commands => [ sort( keys( %{ $using{$_}{commands} } ) ) ],
				services => [ sort( keys( %{ $using{$_}{services} } ) ) ],
			}
		} sort( keys(%using) )
	];
} ## end sub running

=head2 parse_maps

Gives the files of the executable mappings in the text of a
C</proc/PID/maps>, as an array ref, sorted and unique, any C<(deleted)>
taken off. Mappings of inode 0 are left out, as they are not files.

    parse_maps("7f00-7f10 r-xp 00000000 08:01 1234 /usr/lib/libssl.so.3\n");    # [ '/usr/lib/libssl.so.3' ]

=cut

sub parse_maps {
	my ($maps) = @_;

	my %files;
	foreach my $line ( split( /\n/, $maps // '' ) ) {
		next if $line !~ /\A\S+\s+(\S+)\s+\S+\s+\S+\s+([0-9]+)\s+(\/.*?)(?: \(deleted\))?\z/;
		my ( $perms, $inode, $path ) = ( $1, $2, $3 );
		next if $perms !~ /x/ || $inode == 0;
		$files{$path} = 1;
	}

	return [ sort( keys(%files) ) ];
} ## end sub parse_maps

=head2 parse_procstat_binaries

Gives the binary of each pid from the decoded C<procstat --libxo json
-a -b>, as a hash ref of pids to paths. Kernel processes, a C<->, and
deleted binaries, an empty entry, are left out.

    parse_procstat_binaries( { procstat => { binary => { 812 => { pathname => '/usr/local/sbin/nginx' } } } } );
    # { 812 => '/usr/local/sbin/nginx' }

=cut

sub parse_procstat_binaries {
	my ($data) = @_;

	my $listed = ref( $data->{procstat} ) eq 'HASH' ? $data->{procstat}{binary} : undef;
	return {} if ref($listed) ne 'HASH';

	my %binaries;
	foreach my $pid ( keys( %{$listed} ) ) {
		my $path = ref( $listed->{$pid} ) eq 'HASH' ? $listed->{$pid}{pathname} : undef;
		$binaries{$pid} = $path if defined($path) && $path =~ m{\A/};
	}

	return \%binaries;
} ## end sub parse_procstat_binaries

=head2 parse_procstat_mappings

Gives the files of the executable vnode mappings of each pid from the
decoded C<procstat --libxo json -a -v>, as a hash ref of pids to sorted
array refs.

    parse_procstat_mappings(
        { procstat => { vm => { 812 => { vm => [
            { kve_type => 'vnode', kve_protection => { exec => 1 }, kve_path => '/lib/libc.so.7' } ] } } } }
    );
    # { 812 => ['/lib/libc.so.7'] }

=cut

sub parse_procstat_mappings {
	my ($data) = @_;

	my $listed = ref( $data->{procstat} ) eq 'HASH' ? $data->{procstat}{vm} : undef;
	return {} if ref($listed) ne 'HASH';

	my %mappings;
	foreach my $pid ( keys( %{$listed} ) ) {
		my $entries = ref( $listed->{$pid} ) eq 'HASH' ? $listed->{$pid}{vm} : undef;
		next if ref($entries) ne 'ARRAY';
		my %files;
		foreach my $entry ( grep { ref($_) eq 'HASH' } @{$entries} ) {
			next if ( $entry->{kve_type} // '' ) ne 'vnode' || !$entry->{kve_protection}{exec};
			$files{ $entry->{kve_path} } = 1 if ( $entry->{kve_path} // '' ) =~ m{\A/};
		}
		$mappings{$pid} = [ sort( keys(%files) ) ] if %files;
	}

	return \%mappings;
} ## end sub parse_procstat_mappings

=head2 service_of_cgroup

Returns the systemd unit or OpenRC service of a process from the text of
its C</proc/PID/cgroup>, the innermost, so one inside a container gives
the container's own, or undef for none, such as for C<user.slice>.

    service_of_cgroup("0::/system.slice/nginx.service\n");    # 'nginx.service'

=cut

sub service_of_cgroup {
	my ($cgroup) = @_;

	my $service;
	foreach my $line ( split( /\n/, $cgroup // '' ) ) {
		my $path = ( split( /:/, $line, 3 ) )[2] // '';
		next if $path =~ m{(?:\A|/)user\.slice(?:/|\z)};
		if ( $path =~ m{.*/([^/]+\.service)(?:/|\z)} ) {
			$service = $1;
		} elsif ( $path =~ m{(?:\A|/)openrc\.([^/]+)} ) {
			$service = $1;
		}
	}

	return $service;
} ## end sub service_of_cgroup

# _linux_files
#
# Finds the files of processes on Linux, grouped by where they are looked
# up, the host or the root of a process in another mount namespace.
#
# Args...
#   - pids :: Array ref of pids.
#   - libraries :: If true, the executable mappings count too.
#
# Returns an array ref of hash refs of target, as for
# System::InvAndConf::Packages::Target, and files, a hash ref of pids to
# array refs of their files. Pids that are gone are left out.
#
# Example...
#   _linux_files( [ 812, 4242 ], 1 );
#   # [ { target => {}, files => { 812 => [ '/usr/sbin/sshd', ... ] } },
#   #   { target => { root => '/proc/4242/root' }, files => { 4242 => [ '/usr/sbin/nginx', ... ] } } ]
sub _linux_files {
	my ( $pids, $libraries ) = @_;

	my $ours = readlink( System::InvAndConf::Util::root_path('/proc/self/ns/mnt') ) // '';
	my ( %groups, @order );
	foreach my $pid ( @{$pids} ) {
		my $proc = System::InvAndConf::Util::root_path( '/proc/' . $pid );
		my %files;
		my $exe = readlink( $proc . '/exe' );
		next if !defined($exe);
		$exe =~ s/ \(deleted\)\z//;
		$files{$exe} = 1 if $exe =~ m{\A/};
		if ($libraries) {
			my $maps = read_file( $proc . '/maps', err_mode => 'quiet' );
			$files{$_} = 1 foreach ( @{ parse_maps($maps) } );
		}
		my $mnt_ns = readlink( $proc . '/ns/mnt' ) // $ours;
		# the host's root in a namespace of its own, as with PrivateTmp
		$mnt_ns = $ours if $mnt_ns ne $ours && System::InvAndConf::Packages::Target::same_root( $proc . '/root' );
		if ( !$groups{$mnt_ns} ) {
			my $target = $mnt_ns eq $ours ? {} : { root => '/proc/' . $pid . '/root' };
			$groups{$mnt_ns} = { target => $target, files => {} };
			push( @order, $mnt_ns );
		}
		$groups{$mnt_ns}{files}{$pid} = [ sort( keys(%files) ) ];
	} ## end foreach my $pid ( @{$pids} )

	return [ map { $groups{$_} } @order ];
} ## end sub _linux_files

# _freebsd_files
#
# Finds the files of processes on FreeBSD, grouped by jail, the jail's
# path taken off those of its processes.
#
# Args...
#   - pids :: Array ref of pids.
#   - libraries :: If true, the executable mappings count too.
#
# Returns the array ref _linux_files does, a jail's target being
# { jail => NAME }. Empty if ps fails.
#
# Example...
#   _freebsd_files( [ 812, 3000 ], 1 );
#   # [ { target => {}, files => { 812 => [ '/usr/sbin/sshd', ... ] } },
#   #   { target => { jail => 'www' }, files => { 3000 => [ '/usr/local/sbin/nginx', ... ] } } ]
sub _freebsd_files {
	my ( $pids, $libraries ) = @_;

	my $listed = System::InvAndConf::Util::freebsd_processes(qw(pid jid));
	return [] if !defined($listed);
	my %jid_of = map { $_->{pid} => $_->{jid} } @{$listed};
	my $jails = System::InvAndConf::Util::freebsd_jails();

	# -a, as a pid list stops at the first that has exited.
	my $binaries = parse_procstat_binaries( System::InvAndConf::Util::libxo_json( 'procstat', '-h', '-a', '-b' ) );
	my $mappings = {};
	if ($libraries) {
		$mappings = parse_procstat_mappings( System::InvAndConf::Util::libxo_json( 'procstat', '-h', '-a', '-v' ) );
	}

	my ( %groups, @order );
	foreach my $pid ( @{$pids} ) {
		next if !defined( $jid_of{$pid} );
		my %files = map { $_ => 1 } @{ $mappings->{$pid} // [] };
		$files{ $binaries->{$pid} } = 1 if defined( $binaries->{$pid} );
		my $jid  = $jid_of{$pid};
		my $jail = $jid ? $jails->{$jid} : undef;
		next if $jid && !defined($jail);
		my $key = $jid ? $jail->{name} : '';
		if ( !$groups{$key} ) {
			$groups{$key} = { target => $jid ? { jail => $jail->{name} } : {}, files => {} };
			push( @order, $key );
		}
		my @files = sort( keys(%files) );
		if ( $jid && $jail->{path} ne '/' ) {
			my $prefix = $jail->{path};
			@files = map { index( $_, $prefix . '/' ) == 0 ? substr( $_, length($prefix) ) : $_ } @files;
		}
		$groups{$key}{files}{$pid} = \@files;
	} ## end foreach my $pid ( @{$pids} )

	return [ map { $groups{$_} } @order ];
} ## end sub _freebsd_files

# _linux_processes
#
# Lists the processes on Linux, via /proc.
#
# Args...
#   None.
#
# Returns the array ref processes does, or undef without /proc.
#
# Example...
#   _linux_processes();    # [ { pid => 812, command => 'sshd', service => 'ssh.service', ... } ]
sub _linux_processes {
	my $proc = System::InvAndConf::Util::root_path('/proc');
	opendir( my $proc_dir, $proc ) or return undef;
	my @pids = sort { $a <=> $b } grep { /\A[0-9]+\z/ } readdir($proc_dir);
	closedir($proc_dir);

	my $ours = readlink( $proc . '/self/ns/mnt' ) // '';
	my @processes;
	foreach my $pid (@pids) {
		# Kernel threads have no binary.
		next if !defined( readlink( $proc . '/' . $pid . '/exe' ) );
		my $command = read_file( $proc . '/' . $pid . '/comm', err_mode => 'quiet' ) // '';
		chomp($command);
		my $mnt_ns = readlink( $proc . '/' . $pid . '/ns/mnt' ) // $ours;
		# A namespace of its own with the host's root, as PrivateTmp gives,
		# is still the host.
		my $other_root = 0;
		if ( $mnt_ns ne $ours && !System::InvAndConf::Packages::Target::same_root( $proc . '/' . $pid . '/root' ) ) {
			$other_root = 1;
		}
		push(
			@processes,
			{
				pid     => $pid + 0,
				command => $command,
				service =>
					service_of_cgroup( scalar( read_file( $proc . '/' . $pid . '/cgroup', err_mode => 'quiet' ) ) ),
				mnt_ns     => $mnt_ns,
				other_root => $other_root,
				jail       => undef,
			}
		);
	} ## end foreach my $pid (@pids)

	return \@processes;
} ## end sub _linux_processes

# _freebsd_processes
#
# Lists the processes on FreeBSD, via System::InvAndConf::Util::freebsd_processes.
#
# Args...
#   - services :: Array ref of hash refs of name, pid, and jail, as
#     processes takes them.
#
# Returns the array ref processes does, or undef if ps fails.
#
# Example...
#   _freebsd_processes( [ { name => 'nginx', pid => 812, jail => undef } ] );
#   # [ { pid => 813, command => 'nginx', service => 'nginx', jail => undef, ... } ]
sub _freebsd_processes {
	my ($services) = @_;

	my $listed = System::InvAndConf::Util::freebsd_processes(qw(pid ppid jid comm));
	return undef if !defined($listed);
	my %processes = map { $_->{pid} => { ppid => $_->{ppid}, jid => $_->{jid}, command => $_->{comm} } } @{$listed};
	my $jails = System::InvAndConf::Util::freebsd_jails();
	my %service_of;
	foreach my $service ( @{$services} ) {
		next if !defined( $service->{pid} ) || !defined( $service->{name} );
		$service_of{ $service->{pid} } = $service->{name};
	}

	my @found;
	foreach my $pid ( sort { $a <=> $b } keys(%processes) ) {
		my $process = $processes{$pid};
		# Kernel processes are children of the swapper, pid 0, as is init.
		next if $pid == 0 || ( $process->{ppid} == 0 && $pid != 1 );
		my ( $service, $at, $depth ) = ( undef, $pid, 0 );
		while ( defined($at) && $at > 1 && $depth++ < $MAX_DEPTH ) {
			if ( defined( $service_of{$at} ) ) {
				$service = $service_of{$at};
				last;
			}
			$at = $processes{$at} ? $processes{$at}{ppid} : undef;
		}
		push(
			@found,
			{
				pid        => $pid + 0,
				command    => $process->{command},
				service    => $service,
				mnt_ns     => undef,
				other_root => 0,
				jail       => $process->{jid} ? $jails->{ $process->{jid} }{name} // $process->{jid} : undef,
			}
		);
	} ## end foreach my $pid ( sort { $a <=> $b } keys(%processes...))

	return \@found;
} ## end sub _freebsd_processes

1;
