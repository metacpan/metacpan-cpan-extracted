package System::InvAndConf::Packages::Inventory::Security::scanners::Trivy;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use File::Spec;
use File::Slurp              qw(read_file write_file);
use POSIX                    qw(_exit setsid);
use Time::Local              qw(timegm);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::scanners::Trivy - vulnerabilities found by Trivy

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Dirs not scanned unless told otherwise.
our @SKIP_DIRS = qw(/proc /sys /dev /run /tmp /var/tmp);

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Security::scanners::Trivy;

    my $T = 'System::InvAndConf::Packages::Inventory::Security::scanners::Trivy';

    my $scan   = $T->host( state_dir => '/var/db/myapp' );
    my $roots  = $T->roots( state_dir => '/var/db/myapp', targets => { 'lxc/web' => '/proc/1234/root' } );
    my $images = $T->images( state_dir => '/var/db/myapp', images => { 'sha256:1a2b...' => 'docker' } );

=head1 DESCRIPTION

Runs L<Trivy|https://trivy.dev/>, if installed, for the vulnerabilities
of language packages, such as jars, Python and Node packages, and Go
and Rust binaries, which OS package tools never see, and of OS packages
where asked.

A scan can take minutes, so scans run in the background, detached, at
most once every C<interval> seconds, and the last result is kept in
C<state_dir>. Each call returns the last result, so nothing waits on a
scan, and findings do not look gone between scans. A scan that fails
keeps the last good result.

- L</host> :: C<trivy rootfs> on C</>, kept in C<trivy.json>.

- L</roots> :: C<trivy rootfs> on other roots, such as running system
containers, one after another in a single background run, kept in
C<trivy-oslvms.json>.

- L</images> :: C<trivy image> on the images Docker and Podman
containers are made from, kept in C<trivy-images.json>.

Trivy's database comes from where it normally does, from a mirror via
C<db_repository>, or is not needed at all with C<server> pointing at a
C<trivy server>.

=head2 Options

Each method takes these.

- state_dir :: A directory, which must exist and be writable, where
results are kept, in the files above, along with the temporary image
tars L</images> makes when Trivy can not scan an image by its ID, each as
large as its image. Required, as without it Trivy is not used.

- enabled :: C<auto>, use it if installed, true, or false. Default ::
auto

- interval :: Seconds between scans. Default :: 86400

- timeout :: Seconds a scan may take. Default :: 1800

- skip_dirs :: Array ref of dirs not to scan, inside each root, not used
for images. Default :: C</proc>, C</sys>, C</dev>, C</run>, C</tmp>,
and C</var/tmp>

- server :: URL of a C<trivy server>, such as
C<http://trivy.example.org:4954>, to scan against. Trivy then needs no
local vulnerability database, so nothing is downloaded on this machine.
Default :: none

- db_repository :: The OCI repository to download the vulnerability
database from, as for C<trivy --db-repository>, such as
C<registry.example.org/trivy-db>, for a mirror or a machine that can
not reach Trivy's own. Ignored with C<server>. Default :: Trivy's own

=head1 METHODS

=head2 host

Returns the last scan of C</>, a hash ref of...

- items :: The vulnerabilities, as in
L<System::InvAndConf::Packages::Inventory::Security>.

- scanned_at :: When it was scanned, in seconds since the epoch.

- db_time :: When Trivy's database was built, if known, the same way.

A new scan is started in the background if there is none, the last is
too old, or it was asked for different package types. Returns undef if
Trivy is off, not installed, or has not finished a scan yet.

Takes the L</Options>, plus C<os>, if true OS packages are scanned
along with language packages.

    my $scan = System::InvAndConf::Packages::Inventory::Security::scanners::Trivy->host( state_dir => $dir, os => 1 );

=cut

sub host {
	my ( $class, %opts ) = @_;

	my $trivy = _trivy(%opts);
	return undef if !defined($trivy);

	my $cache_file = File::Spec->catfile( $opts{state_dir}, 'trivy.json' );
	my $cache      = _read_json($cache_file);
	my $types      = 'library';
	if ( $opts{os} ) {
		$types = 'os,library';
	}
	my $interval = $opts{interval} // 86400;

	my $cached_types = '';
	if ( defined($cache) && defined( $cache->{pkg_types} ) ) {
		$cached_types = $cache->{pkg_types};
	}

	# fresh if the last try, good or not, was for these types and recent
	my $fresh = 0;
	if ( defined($cache) && $cached_types eq $types ) {
		my $last_try = $cache->{attempted_at} // $cache->{scanned_at} // 0;
		if ( time - $last_try < $interval ) {
			$fresh = 1;
		}
	}
	if ( !$fresh ) {
		_start_scan( $trivy, $types, $cache_file, $cache, %opts );
	}

	return undef if !defined($cache);
	return undef if !defined( $cache->{scanned_at} );
	return undef if $cached_types ne $types;

	return { items => $cache->{items} // [], scanned_at => $cache->{scanned_at}, db_time => $cache->{db_time} };
} ## end sub host

=head2 roots

Like L</host>, for other roots, such as running LXC, Incus, and nspawn
containers, always scanning OS packages along with language ones, as
nothing else checks them from outside. Takes the L</Options>, plus
C<targets>, a hash ref of names, such as C<lxc/web>, to their roots,
such as C</proc/1234/root>.

If any target has no scan newer than C<interval>, one background run
scans every such target in turn, so only one scan runs at a time.
Targets no longer given are dropped from the state.

Returns undef if Trivy is off or not installed, else a hash ref of
names to hash refs of C<items>, C<scanned_at>, and C<db_time>, for
those scanned at least once. Findings in files have C<target> as found
under the root.

    my $scans = System::InvAndConf::Packages::Inventory::Security::scanners::Trivy->roots( state_dir => $dir,
        targets => { 'lxc/web' => '/proc/1234/root' } );
    # { 'lxc/web' => { items => [ ... ], scanned_at => 1761300000, db_time => 1761200000 } }

=cut

sub roots {
	my ( $class, %opts ) = @_;

	my $trivy = _trivy(%opts);
	return undef if !defined($trivy);

	my $targets    = $opts{targets} // {};
	my $cache_file = File::Spec->catfile( $opts{state_dir}, 'trivy-oslvms.json' );
	my $cache      = _read_json($cache_file) // {};
	my @stale      = _stale( $cache, [ keys( %{$targets} ) ], $opts{interval} );
	my $scan_root  = sub {
		my ($name) = @_;
		my %scan_opts = %opts;
		$scan_opts{target} = $targets->{$name};
		my @scan_result = _scan( $trivy, 'os,library', %scan_opts );
		my %result;
		$result{vulns}    = $scan_result[0];
		$result{packages} = undef;
		$result{error}    = $scan_result[1];
		return \%result;
	}; ## end $scan_root = sub
	if ( defined( $stale[0] ) ) {
		_start_batch( $cache_file, $targets, \@stale, $scan_root, $trivy, %opts );
	}

	my %results;
	foreach my $name ( keys( %{$targets} ) ) {
		my $entry = $cache->{$name};
		next if ref($entry) ne 'HASH';
		next if !defined( $entry->{scanned_at} );
		$results{$name}
			= { items => $entry->{items} // [], scanned_at => $entry->{scanned_at}, db_time => $entry->{db_time} };
	}

	return \%results;
} ## end sub roots

=head2 images

Like L</roots>, for the images Docker and Podman containers are made
from, scanned with C<trivy image> against the local engine, so nothing
is pulled, and C<--list-all-pkgs>, so the scan gives the image's OS
packages too. Takes the L</Options>, plus C<images>, a hash ref of local
image IDs, such as C<sha256:...>, to the engine, C<docker> or
C<podman>.

If an image can not be scanned by ID, it is exported with C<image save>
to a temp file in C<state_dir>, scanned from that, and removed.

Returns undef if Trivy is off or not installed, else a hash ref of
image IDs to hash refs of C<items>, C<packages>, as from
L</parse_trivy_packages>, C<scanned_at>, and C<db_time>, for those
scanned at least once.

    my $scans = System::InvAndConf::Packages::Inventory::Security::scanners::Trivy->images( state_dir => $dir,
        images => { 'sha256:1a2b...' => 'docker' } );
    # { 'sha256:1a2b...' => { items => [ ... ], packages => [ { name => 'libssl3', ... }, ... ],
    #                         scanned_at => 1761300000, db_time => 1761200000 } }

=cut

sub images {
	my ( $class, %opts ) = @_;

	my $trivy = _trivy(%opts);
	return undef if !defined($trivy);

	my $images     = $opts{images} // {};
	my $cache_file = File::Spec->catfile( $opts{state_dir}, 'trivy-images.json' );
	my $cache      = _read_json($cache_file) // {};
	my @stale      = _stale( $cache, [ keys( %{$images} ) ], $opts{interval} );
	my $scan_image = sub {
		my ($id) = @_;
		my @scan_result = _scan_image( $trivy, $id, $images->{$id}, %opts );
		my %result;
		$result{vulns}    = $scan_result[0];
		$result{packages} = $scan_result[1];
		$result{error}    = $scan_result[2];
		return \%result;
	};
	if ( defined( $stale[0] ) ) {
		_start_batch( $cache_file, $images, \@stale, $scan_image, $trivy, %opts );
	}

	my %results;
	foreach my $id ( keys( %{$images} ) ) {
		my $entry = $cache->{$id};
		next if ref($entry) ne 'HASH';
		next if !defined( $entry->{scanned_at} );
		$results{$id} = {
			items      => $entry->{items}    // [],
			packages   => $entry->{packages} // [],
			scanned_at => $entry->{scanned_at},
			db_time    => $entry->{db_time},
		};
	} ## end foreach my $id ( keys( %{$images} ) )

	return \%results;
} ## end sub images

=head1 FUNCTIONS

=head2 parse_trivy

Parses the JSON from C<trivy rootfs --format json> or C<trivy image>.
Returns an array ref of vulnerabilities, or undef if it is not Trivy's
JSON. Language package findings have C<target>, the file they were found
in.

    my $vulns = parse_trivy($json);
    # [ { package => 'libcrypto3', version => '3.3.2-r0', fixed_version => '3.3.2-r1', vuln_id => 'CVE-2024-9143',
    #     cves => 'CVE-2024-9143', severity => 'low', summary => 'openssl: low-level invalid GF(2^m) parameters',
    #     url => 'https://avd.aquasec.com/nvd/cve-2024-9143', source => 'trivy', target => undef },
    #   { package => 'org.apache.logging.log4j:log4j-core', version => '2.14.1', ...,
    #     target => 'opt/app/lib/log4j-core-2.14.1.jar' } ]

=cut

sub parse_trivy {
	my ($output) = @_;

	my $data = eval { JSON->new->decode( $output // '' ) };
	return undef if ref($data) ne 'HASH';

	my @vulns;
	my $results = [];
	if ( ref( $data->{Results} ) eq 'ARRAY' ) {
		$results = $data->{Results};
	}
	foreach my $result ( @{$results} ) {
		next if ref($result) ne 'HASH';
		my $language = 0;
		if ( defined( $result->{Class} ) && $result->{Class} eq 'lang-pkgs' ) {
			$language = 1;
		}
		my $vulnerabilities = [];
		if ( ref( $result->{Vulnerabilities} ) eq 'ARRAY' ) {
			$vulnerabilities = $result->{Vulnerabilities};
		}
		foreach my $vuln ( @{$vulnerabilities} ) {
			next if ref($vuln) ne 'HASH';
			next if !defined( $vuln->{VulnerabilityID} );
			my $id   = $vuln->{VulnerabilityID};
			my %item = (
				package       => $vuln->{PkgName},
				version       => $vuln->{InstalledVersion},
				vuln_id       => $id,
				cves          => undef,
				summary       => $vuln->{Title},
				url           => $vuln->{PrimaryURL},
				severity      => undef,
				fixed_version => undef,
				source        => 'trivy',
				target        => undef,
			);
			if ( $id =~ /\ACVE-/ ) {
				$item{cves} = $id;
			}
			if ( defined( $vuln->{Severity} ) ) {
				$item{severity} = lc( $vuln->{Severity} );
			}
			if ( defined( $vuln->{FixedVersion} ) && $vuln->{FixedVersion} ne '' ) {
				$item{fixed_version} = $vuln->{FixedVersion};
			}
			if ($language) {
				$item{target} = $vuln->{PkgPath} // $result->{Target};
			}
			push( @vulns, \%item );
		} ## end foreach my $vuln ( @{$vulnerabilities} )
	} ## end foreach my $result ( @{$results} )

	return \@vulns;
} ## end sub parse_trivy

=head2 parse_trivy_packages

Parses the JSON from C<trivy image --list-all-pkgs --format json> for
the OS packages, those of C<os-pkgs> results. Returns an array ref of
packages as in L<System::InvAndConf::Packages::Inventory::Installed>, the version with any
epoch and release, and C<manager> the OS type, such as C<debian> or
C<alpine>, and C<repo> and C<automatic> undef, as Trivy does not know
them, or undef if it is not Trivy's JSON.

    my $packages = parse_trivy_packages($json);
    # [ { name => 'libssl3', version => '3.0.15-1~deb12u1', arch => 'amd64', origin => 'openssl', manager => 'debian',
    #     repo => undef, automatic => undef } ]

=cut

sub parse_trivy_packages {
	my ($output) = @_;

	my $data = eval { JSON->new->decode( $output // '' ) };
	return undef if ref($data) ne 'HASH';

	my @packages;
	my $results = [];
	if ( ref( $data->{Results} ) eq 'ARRAY' ) {
		$results = $data->{Results};
	}
	foreach my $result ( @{$results} ) {
		next if ref($result) ne 'HASH';
		next if !defined( $result->{Class} );
		next if $result->{Class} ne 'os-pkgs';
		my $result_packages = [];
		if ( ref( $result->{Packages} ) eq 'ARRAY' ) {
			$result_packages = $result->{Packages};
		}
		foreach my $package ( @{$result_packages} ) {
			next if ref($package) ne 'HASH';
			next if !defined( $package->{Name} );
			# [epoch:]version[-release]
			my $version = $package->{Version} // '';
			if ( $package->{Epoch} ) {
				$version = $package->{Epoch} . ':' . $version;
			}
			if ( defined( $package->{Release} ) && $package->{Release} ne '' ) {
				$version = $version . '-' . $package->{Release};
			}
			push(
				@packages,
				{
					name      => $package->{Name},
					version   => $version,
					arch      => $package->{Arch},
					origin    => $package->{SrcName},
					manager   => $result->{Type},
					repo      => undef,
					automatic => undef,
				}
			);
		} ## end foreach my $package ( @{$result_packages} )
	} ## end foreach my $result ( @{$results} )

	return \@packages;
} ## end sub parse_trivy_packages

=head2 parse_db_time

Gets when Trivy's vulnerability database was built from the JSON of
C<trivy version --format json>. Returns seconds since the epoch, or
undef if not found.

    parse_db_time('{"VulnerabilityDB":{"UpdatedAt":"2026-10-22T06:13:01.123Z"}}');    # 1792649581

=cut

sub parse_db_time {
	my ($output) = @_;

	my $data = eval { JSON->new->decode( $output // '' ) };
	return undef if ref($data) ne 'HASH';
	return undef if ref( $data->{VulnerabilityDB} ) ne 'HASH';
	my $updated = $data->{VulnerabilityDB}{UpdatedAt} // '';
	return undef if $updated !~ /\A([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})/;
	my $year   = $1;
	my $month  = $2;
	my $day    = $3;
	my $hour   = $4;
	my $minute = $5;
	my $second = $6;

	# timegm wants the month zero based
	return eval { timegm( $second, $minute, $hour, $day, $month - 1, $year ) };
} ## end sub parse_db_time

# _trivy
#
# Finds trivy if it is to be used.
#
# Args...
#   - opts :: The options given to host, roots, or images.
#
# Returns the path to trivy, or undef if it is off, there is no
# state_dir, or it is not installed.
#
# Example...
#   my $trivy = _trivy( state_dir => $dir, enabled => 'auto' );    # '/usr/local/bin/trivy'
sub _trivy {
	my (%opts) = @_;

	my $enabled = $opts{enabled} // 'auto';
	return undef if !$enabled;
	return undef if $enabled eq 'false';
	return undef if !defined( $opts{state_dir} );

	return System::InvAndConf::Util::find_in_path('trivy');
} ## end sub _trivy

# _stale
#
# Picks the names whose last scan is older than the interval, or that
# have none.
#
# Args...
#   - cache :: Hash ref of names to entries with scanned_at and attempted_at.
#   - names :: Array ref of the current names.
#   - interval :: Seconds between scans, undef for the default of 86400.
#
# Returns the sorted list of stale names.
#
# Example...
#   my @stale = _stale( $cache, [ 'lxc/web', 'lxc/db' ], 86400 );    # ( 'lxc/db' )
sub _stale {
	my ( $cache, $names, $interval ) = @_;

	$interval //= 86400;

	my @stale;
	foreach my $name ( sort( @{$names} ) ) {
		my $entry = $cache->{$name};
		if ( !defined($entry) ) {
			push( @stale, $name );
			next;
		}
		my $last_try = $entry->{attempted_at} // $entry->{scanned_at} // 0;
		if ( time - $last_try >= $interval ) {
			push( @stale, $name );
		}
	} ## end foreach my $name ( sort( @{$names} ) )

	return @stale;
} ## end sub _stale

# _detach
#
# Forks a process detached from the caller, unless one is already
# running per the pid file, so the caller never waits on it. Its
# stdin, stdout, and stderr are /dev/null, so a caller reading the
# output of the one it was forked from is not held open.
#
# Args...
#   - pid_file :: Where the running scan's pid is kept.
#
# Returns 1 in the detached process, which has written its pid, and 0
# in the caller, or if one is already running or fork failed.
#
# Example...
#   if ( _detach( $cache_file . '.pid' ) ) { ...scan...; _exit(0) }
sub _detach {
	my ($pid_file) = @_;

	my $running = read_file( $pid_file, err_mode => 'quiet' );
	if ( defined($running) && $running =~ /\A([0-9]+)/ ) {
		my $running_pid = $1;
		my $is_alive    = kill( 0, $running_pid );
		return 0 if $is_alive;
	}

	my $child = fork();
	return 0 if !defined($child);
	if ($child) {
		waitpid( $child, 0 );
		return 0;
	}

	# Detach twice, so the scan is not the caller's child to wait on.
	setsid();
	my $scanner = fork();
	# the parent of the second fork, or fork failed, leaves at once
	if ( !defined($scanner) || $scanner ) {
		_exit(0);
	}
	# Off the caller's stdin, stdout, and stderr, so one capturing them,
	# such as a run_command parent, gets EOF now, not when the scan ends.
	open( STDIN,  '<', '/dev/null' );
	open( STDOUT, '>', '/dev/null' );
	open( STDERR, '>', '/dev/null' );
	write_file( $pid_file, { perms => oct('0600'), err_mode => 'quiet' }, $PID );

	return 1;
} ## end sub _detach

# _start_scan
#
# Scans / in the background, writing the cache when done.
#
# Args...
#   - trivy :: Path to trivy.
#   - types :: Package types to scan, 'library' or 'os,library'.
#   - cache_file :: Where the result goes.
#   - cache :: The last result, kept on failure, or undef.
#   - opts :: The options given to host.
#
# Returns nothing.
#
# Example...
#   _start_scan( '/usr/local/bin/trivy', 'library', $cache_file, $cache, %opts );
sub _start_scan {
	my ( $trivy, $types, $cache_file, $cache, %opts ) = @_;

	my $pid_file = $cache_file . '.pid';
	return if !_detach($pid_file);

	my %new;
	if ( defined($cache) ) {
		%new = %{$cache};
	}
	my $old_types = '';
	if ( defined( $new{pkg_types} ) ) {
		$old_types = $new{pkg_types};
	}
	$new{attempted_at} = time;
	$new{pkg_types}    = $types;
	my @scan_result = _scan( $trivy, $types, %opts );
	my $vulns       = $scan_result[0];
	my $error       = $scan_result[1];
	if ( defined($vulns) ) {
		$new{items}      = $vulns;
		$new{scanned_at} = time;
		$new{db_time}    = undef;
		$new{error}      = undef;
		if ( !defined( $opts{server} ) ) {
			$new{db_time} = _db_time($trivy);
		}
	} else {
		$new{error} = $error;
		# Asked for other package types, the old result does not count.
		if ( $old_types ne $types ) {
			delete( $new{items} );
			delete( $new{scanned_at} );
		}
	}
	_write_json( $cache_file, \%new );
	unlink($pid_file);
	_exit(0);
} ## end sub _start_scan

# _start_batch
#
# Scans names one after another in the background, saving each to the
# cache as it finishes, dropping names no longer current. A scan that
# fails keeps the last good result.
#
# Args...
#   - cache_file :: Where results are kept, a hash of names to hash refs
#     of items, packages for images, scanned_at, attempted_at, db_time,
#     and error.
#   - current :: Hash ref of every current name.
#   - stale :: Array ref of the names to scan.
#   - scan :: Code ref called with a name, returning a hash ref of vulns,
#     the array ref of vulnerabilities or undef, packages, the array ref
#     of packages for images or undef, and error, why it failed or undef.
#   - trivy :: Path to trivy.
#   - opts :: The options given to roots or images.
#
# Returns nothing.
#
# Example...
#   _start_batch( $cache_file, $targets, ['lxc/web'], sub { _scan( ... ) }, $trivy, %opts );
sub _start_batch {
	my ( $cache_file, $current, $stale, $scan, $trivy, %opts ) = @_;

	my $pid_file = $cache_file . '.pid';
	return if !_detach($pid_file);

	my $db_time;
	if ( !defined( $opts{server} ) ) {
		$db_time = _db_time($trivy);
	}
	foreach my $name ( @{$stale} ) {
		my $result   = $scan->($name);
		my $vulns    = $result->{vulns};
		my $packages = $result->{packages};
		my $error    = $result->{error};
		# Read again before each write, keeping what is newer.
		my $cache = _read_json($cache_file) // {};
		foreach my $cached_name ( keys( %{$cache} ) ) {
			next if exists( $current->{$cached_name} );
			delete( $cache->{$cached_name} );
		}
		my %entry;
		if ( defined( $cache->{$name} ) ) {
			%entry = %{ $cache->{$name} };
		}
		$entry{attempted_at} = time;
		if ( defined($vulns) ) {
			$entry{items}      = $vulns;
			$entry{scanned_at} = time;
			$entry{db_time}    = $db_time;
			$entry{error}      = undef;
			if ( defined($packages) ) {
				$entry{packages} = $packages;
			}
		} else {
			$entry{error} = $error;
		}
		$cache->{$name} = \%entry;
		_write_json( $cache_file, $cache );
	} ## end foreach my $name ( @{$stale} )
	unlink($pid_file);
	_exit(0);
} ## end sub _start_batch

# _scan_image
#
# Runs trivy image on a local image, by ID against the engine, or if
# that fails, from an export of it made by the engine's image save.
#
# Args...
#   - trivy :: Path to trivy.
#   - id :: The local image ID, such as 'sha256:1a2b...'.
#   - engine :: 'docker' or 'podman'.
#   - opts :: The options given to images.
#
# Returns a list of an array ref of vulnerabilities, an array ref of
# packages, and undef, or undef, undef, and why it failed.
#
# Example...
#   my ( $vulns, $packages, $error ) = _scan_image( $trivy, 'sha256:1a2b...', 'docker', %opts );
sub _scan_image {
	my ( $trivy, $id, $engine, %opts ) = @_;

	my $hex;
	if ( defined($id) && $id =~ /\A(?:sha256:)?([0-9a-f]{12,64})\z/ ) {
		$hex = $1;
	} else {
		return ( undef, undef, 'bad image ID' );
	}
	return ( undef, undef, 'bad engine' ) if !defined($engine);
	return ( undef, undef, 'bad engine' ) if $engine !~ /\A(?:docker|podman)\z/;

	my @args = ( 'image', '--quiet', '--format', 'json', '--scanners', 'vuln', '--list-all-pkgs', _source_args(%opts) );

	local $System::InvAndConf::Util::TIMEOUT = $opts{timeout} // 1800;
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( $trivy, @args, '--image-src', $engine, $hex );
	if ( !defined($output) || $exit != 0 ) {
		# Not every Trivy takes a bare ID, but every one takes an export.
		my $tar = File::Spec->catfile( $opts{state_dir}, 'trivy-image-' . $hex . '.tar' );
		my ( $save_output, $save_exit )
			= System::InvAndConf::Util::run_command_status( $engine, 'image', 'save', '-o', $tar, $hex );
		if ( $save_exit != 0 ) {
			unlink($tar);
			return ( undef, undef, $engine . ' image save exited ' . $save_exit );
		}
		( $output, $exit ) = System::InvAndConf::Util::run_command_status( $trivy, @args, '--input', $tar );
		unlink($tar);
	} ## end if ( !defined($output) || $exit != 0 )
	return ( undef, undef, 'trivy did not finish' )  if !defined($output);
	return ( undef, undef, 'trivy exited ' . $exit ) if $exit != 0;

	my $vulns = parse_trivy($output);
	return ( undef, undef, 'trivy gave no JSON' ) if !defined($vulns);

	return ( $vulns, parse_trivy_packages($output), undef );
} ## end sub _scan_image

# _scan
#
# Runs trivy rootfs on / or another root.
#
# Args...
#   - trivy :: Path to trivy.
#   - types :: Package types, 'library' or 'os,library'.
#   - opts :: The options given to host or roots, plus optional target,
#     the root to scan, default /. The skip dirs are skipped inside it.
#
# Returns a list of an array ref of vulnerabilities and undef, or undef
# and why it failed.
#
# Example...
#   my ( $vulns, $error ) = _scan( $trivy, 'library', %opts );
#   my ( $vulns, $error ) = _scan( $trivy, 'os,library', %opts, target => '/proc/1234/root' );
sub _scan {
	my ( $trivy, $types, %opts ) = @_;

	my $target = $opts{target} // '/';
	my @skip   = @{ $opts{skip_dirs} // \@SKIP_DIRS };
	# Given both inside the root and relative to it, as Trivy versions
	# differ in which they match for a root other than /.
	if ( $target ne '/' ) {
		my @both_skips;
		foreach my $skip_dir (@skip) {
			push( @both_skips, $target . $skip_dir );
			my $relative_dir = $skip_dir;
			$relative_dir =~ s/\A\///;
			push( @both_skips, $relative_dir );
		}
		@skip = @both_skips;
	} ## end if ( $target ne '/' )
	my @args = (
		'rootfs',      '--quiet',          '--format',          'json',
		'--scanners',  'vuln',             '--pkg-types',       $types,
		'--skip-dirs', join( ',', @skip ), _source_args(%opts), $target
	);

	local $System::InvAndConf::Util::TIMEOUT = $opts{timeout} // 1800;
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( $trivy, @args );
	return ( undef, 'trivy did not finish' )  if !defined($output);
	return ( undef, 'trivy exited ' . $exit ) if $exit != 0;
	my $vulns = parse_trivy($output);

	return ( $vulns, undef ) if defined($vulns);
	return ( undef,  'trivy gave no JSON' );
} ## end sub _scan

# _source_args
#
# The args saying where Trivy's database comes from.
#
# Args...
#   - opts :: The options, for server and db_repository.
#
# Returns a list of args, --server if given, else --db-repository if
# given, else none.
#
# Example...
#   _source_args( server => 'http://trivy.example.org:4954' );    # ( '--server', 'http://trivy.example.org:4954' )
sub _source_args {
	my (%opts) = @_;

	return ( '--server',        $opts{server} )        if defined( $opts{server} );
	return ( '--db-repository', $opts{db_repository} ) if defined( $opts{db_repository} );

	return ();
}

# _db_time
#
# Asks trivy when its database was built.
#
# Args...
#   - trivy :: Path to trivy.
#
# Returns seconds since the epoch, or undef.
#
# Example...
#   my $time = _db_time('/usr/local/bin/trivy');
sub _db_time {
	my ($trivy) = @_;

	return parse_db_time( System::InvAndConf::Util::run_command( $trivy, 'version', '--format', 'json' ) );
}

# _read_json
#
# Reads a JSON file holding a hash.
#
# Args...
#   - path :: The file.
#
# Returns the hash ref, or undef if it can not be read or is not a hash.
#
# Example...
#   my $cache = _read_json('/var/db/myapp/trivy-oslvms.json');
sub _read_json {
	my ($path) = @_;

	my $raw = read_file( $path, err_mode => 'quiet' );
	return undef if !defined($raw);
	my $data = eval { JSON->new->decode($raw) };
	return undef if ref($data) ne 'HASH';

	return $data;
} ## end sub _read_json

# _write_json
#
# Writes a hash ref as JSON, mode 0600, atomically, via a temp file
# renamed into place.
#
# Args...
#   - path :: The file.
#   - data :: The hash ref.
#
# Returns true if written.
#
# Example...
#   _write_json( '/var/db/myapp/trivy.json', \%cache );
sub _write_json {
	my ( $path, $data ) = @_;

	return write_file(
		$path,
		{ atomic => 1, perms => oct('0600'), err_mode => 'quiet' },
		JSON->new->canonical(1)->encode($data)
	);
}

1;
