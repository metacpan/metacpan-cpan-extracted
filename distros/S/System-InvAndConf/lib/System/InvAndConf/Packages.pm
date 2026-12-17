package System::InvAndConf::Packages;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                              qw(-no_match_vars);
use parent                               qw(System::InvAndConf::Area);
use System::InvAndConf::Target           qw();
use System::InvAndConf::Packages::Target qw();

=head1 NAME

System::InvAndConf::Packages - package listing, updates, holds, vulnerabilities, and changes for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	packages => {
		index  => ['name'],
		path   => 'packages.installed',
		oslvm  => { skipped_list => 'skipped_oslvms', max => 200000 },
		fields => {
			name             => 'text',
			version          => 'text',
			arch             => 'text',
			origin           => 'text',
			manager          => 'text',
			update_version   => 'text_empty',
			repo             => 'text',
			automatic        => 'boolean',
			language         => 'text',
			language_version => 'text',
			module           => 'text',
		},
		key => [qw(name arch)],
		max => 50000,
	},
	vulnerabilities => {
		index     => ['vuln_id'],
		transient => 1,
		path      => 'packages.security.items',
		oslvm     => { skipped_list => 'skipped_oslvms', max => 200000 },
		fields    => {
			package       => 'text',
			version       => 'text',
			vuln_id       => 'text',
			cves          => 'text',
			summary       => 'text',
			url           => 'text',
			severity      => 'text',
			fixed_version => 'text',
			source        => 'text',
			target        => 'text',
		},
		# A file is part of it, as the same flaw in two apps is two problems.
		key => [qw(package vuln_id target)],
		max => 50000,
	},
	interpreters => {
		path   => 'packages.interpreters',
		oslvm  => { skipped_list => 'skipped_oslvm_interpreters', max => 50000 },
		fields => {
			name             => 'text',
			path             => 'text',
			target           => 'text',
			version          => 'text',
			language         => 'text',
			language_version => 'text',
		},
		key => ['name'],
	},
	language_modules => {
		path   => 'packages.language_modules',
		oslvm  => { skipped_list => 'skipped_oslvm_interpreters', max => 50000 },
		fields => {
			language         => 'text',
			language_version => 'text',
			module           => 'text',
			version          => 'text',
			source           => 'text',
			path             => 'text',
		},
		key => [qw(language language_version module)],
		max => 50000,
	},
	package_proxies => {
		path   => 'packages.proxy',
		find   => ['proxy'],
		fields => {
			tool       => 'text',
			scheme     => 'text',
			applies_to => 'text',
			proxy      => 'text',
			file       => 'text',
		},
		key => [qw(tool applies_to scheme)],
		max => 1024,
	},
	holds => {
		index  => ['name'],
		path   => 'packages.holds',
		oslvm  => { skipped_list => 'skipped_oslvm_holds', max => 50000 },
		fields => { name         => 'text' },
		key    => ['name'],
	},
	repos => {
		path   => 'packages.repos',
		find   => ['url'],
		oslvm  => { skipped_list => 'skipped_oslvm_repos', max => 50000 },
		fields => {
			name        => 'text',
			url         => 'text',
			enabled     => 'boolean',
			signed      => 'boolean',
			signing_key => 'text',
			priority    => 'bigint',
			file        => 'text',
			managed     => 'boolean',
		},
		key => ['name'],
	},
	auto_updates => {
		path   => 'packages.auto_updates',
		fields => {
			tool    => 'text',
			enabled => 'boolean',
			policy  => 'text',
			apply   => 'text',
			reboot  => 'text',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
	running_packages => {
		index  => ['package'],
		path   => 'packages.running',
		find   => ['package'],
		oslvm  => { skipped_list => 'skipped_oslvm_running_packages', max => 50000 },
		fields => {
			package  => 'text',
			commands => 'list',
			services => 'list',
		},
		key => ['package'],
		max => 20000,
	},
);

# How a part reaches an OSLVM, see System::InvAndConf::Packages::Target/of_oslvm:
# through its root, for jails and containers, through its root, for jails
# only, or by being run inside it, for jails only.
my $by_root      = \&System::InvAndConf::Packages::Target::of_oslvm;
my $by_jail_root = sub { return System::InvAndConf::Packages::Target::of_oslvm( $_[0], 'jail_root' ) };
my $in_jail      = sub { return System::InvAndConf::Packages::Target::of_oslvm( $_[0], 'jail' ) };

# The parts of the area, each a key of its tree, with the module that
# collects it, the method doing so, and how it reaches an OSLVM, if it
# does, in the order they are collected.
our @PARTS = (
	{ key => 'updates', module => 'System::InvAndConf::Packages::Inventory::Updates', oslvm => $in_jail },
	{
		key    => 'installed',
		module => 'System::InvAndConf::Packages::Inventory::Installed',
		method => 'inventory',
		oslvm  => $by_root
	},
	{
		key    => 'holds',
		module => 'System::InvAndConf::Packages::Inventory::Holds',
		method => 'inventory',
		oslvm  => $by_root
	},
	{
		key    => 'repos',
		module => 'System::InvAndConf::Packages::Inventory::Repos',
		method => 'inventory',
		oslvm  => $by_root
	},
	{ key => 'security',     module => 'System::InvAndConf::Packages::Inventory::Security', oslvm => $by_jail_root },
	{ key => 'auto_updates', module => 'System::InvAndConf::Packages::Inventory::AutoUpdates' },
	{ key => 'interpreters', module => 'System::InvAndConf::Packages::Inventory::Interpreters', oslvm => $in_jail },
	{
		key    => 'language_modules',
		module => 'System::InvAndConf::Packages::Inventory::LanguageModules',
		oslvm  => $in_jail
	},
	{ key => 'proxy',  module => 'System::InvAndConf::Packages::Inventory::Proxy' },
	{ key => 'totals', module => 'System::InvAndConf::Packages', method => 'totals' },
);

# What of the area is collected last, needing the processes and services
# of the host and its OSLVMs, see System::InvAndConf/Late parts.
our @LATE_PARTS = (
	{ key => 'oslvm_scans', module => 'System::InvAndConf::Packages', method => 'oslvm_scans' },
	{ key => 'running',     module => 'System::InvAndConf::Packages', method => 'running' },
);

# What this area adds to the system section, see
# System::InvAndConf/System row.
our %SYSTEM = (
	'packages.totals'   => { pending_updates => [ pending_updates => 'bigint' ] },
	'packages.security' => {
		source  => [ vuln_source  => 'str' ],
		db_time => [ vuln_db_time => 'bigint' ],
	},
	'packages.security.scanners.trivy' => {
		db_time    => [ trivy_db_time   => 'bigint' ],
		scanned_at => [ trivy_scan_time => 'bigint' ],
	},
);

=head1 SYNOPSIS

    use System::InvAndConf::Packages;

    # what is installed, pending, held, and vulnerable, and the repos
    my $packages = System::InvAndConf::Packages->collect;

    # the same, with Trivy too, keeping its results in /var/db/myapp
    my $packages = System::InvAndConf::Packages->collect( state_dir => '/var/db/myapp' );

    # the same for a container, via the host's tools
    my $packages = System::InvAndConf::Packages->collect(
        target => { root => '/proc/1234/root' },
        want   => ['packages.installed']
    );

    # refreshing the package database
    System::InvAndConf::Packages->update_package_db;

    # changing packages
    use System::InvAndConf::Packages::Config;
    my $plan   = System::InvAndConf::Packages::Config->plan( action => 'upgrade', packages => ['openssl'] );
    my $result = System::InvAndConf::Packages::Config->apply($plan);

=head1 DESCRIPTION

Works with packages using each OS's own package manager, picked by
family, with Trivy for what those can not check. It is the entry point
of the packages area, C<packages> in the report of
L<System::InvAndConf/collect>.

Each part is a type with its own module, done by a backend for the OS,
and where it differs, the distro family, as
C<System::InvAndConf::Packages::Inventory::$type::backends::$os_type::$distro>. The family goes
by the target, so a container is handled by its own family's backend.
See L<System::InvAndConf::Packages::Type> and L<System::InvAndConf::Packages::Target>.

=head2 Parts

- updates :: L<System::InvAndConf::Packages::Inventory::Updates>, pending updates.

- installed :: L<System::InvAndConf::Packages::Inventory::Installed/inventory>,
the installed packages, each with the update pending for it. Uses
C<packages.updates>, if collected.

- holds :: L<System::InvAndConf::Packages::Inventory::Holds/inventory>, held and locked
packages, each a row.

- repos :: L<System::InvAndConf::Packages::Inventory::Repos/inventory>, the package repos
configured, each a row.

- security :: L<System::InvAndConf::Packages::Inventory::Security>, known vulnerabilities,
natively and via scanners such as
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy>.
Uses C<packages.installed>, if collected, so they are not listed twice.

- auto_updates :: L<System::InvAndConf::Packages::Inventory::AutoUpdates>, whether
updates are installed automatically, and with what policy.

- interpreters :: L<System::InvAndConf::Packages::Inventory::Interpreters>, what
perl, python3, python, and php point to, and their versions.

- language_modules :: L<System::InvAndConf::Packages::Inventory::LanguageModules>,
the perl, python, and php modules not installed by a package. Uses
C<packages.interpreters>, if collected.

- proxy :: L<System::InvAndConf::Packages::Inventory::Proxy>, the proxies
the package tools are set to use. Host only.

- totals :: L</totals>, how many updates are pending. Skipped if
C<packages.updates> was.

- oslvm_scans :: L</oslvm_scans>, the vulnerabilities of containers, and
the packages of those made from images, from Trivy. A late part, see
L<System::InvAndConf/Late parts>.

- running :: L</running>, the packages something is running, and those
behind what listens. A late part, see
L<System::InvAndConf/Late parts>.

- owners :: L<System::InvAndConf::Packages::Inventory::Owners>, which package
installed each of a list of files. Not collected on its own, as it needs
the files, see L<System::InvAndConf::Packages::Processes>.

=head2 Related modules

- manage :: L<System::InvAndConf::Packages::Config>, installing, removing,
upgrading, refreshing, holding, and unholding.

- names :: L<System::InvAndConf::Packages::Names>, one name for every OS,
and language modules named by language, such as C<python:requests>.

- repo changes :: L<System::InvAndConf::Packages::Config::Repos>, adding, removing,
enabling, and disabling repos.

=head2 Families

FreeBSD, and on Linux, Debian, RHEL, SUSE, Arch, Gentoo, Alpine, and
OpenWrt, as from L<System::InvAndConf::OSRelease>, so Ubuntu is Debian
and Rocky is RHEL. OpenWrt can only be inventoried so far, not changed.

=head2 Helpers

L<System::InvAndConf::Packages::Target> and L<System::InvAndConf::Packages::RPM>. Commands are
run via L<System::InvAndConf::Util>.

L<System::InvAndConf::Packages::Processes> finds the packages running
processes use, from their binaries and libraries, so it can be told,
for example, which vulnerable packages a listening service uses.

=head1 METHODS

=head2 collect

Collects the parts that report, for a target, and returns the area's
tree, a hash ref with a key for each part collected, holding what its
module gives. A part that could not be collected is left out and its
path, such as C<packages.security>, put in C<skipped> of C<collected>,
if given, see L<System::InvAndConf::Area/collect_parts>.

Takes these options, and passes them along to each part:

- want :: Array ref of paths to collect, such as C<packages.installed>.
Default :: all of them

- target :: See L<System::InvAndConf::Packages::Target>. Default :: the host

- os, family :: See L<System::InvAndConf::Type/backend>.

- state_dir :: A directory, which must exist and be writable, where
scanners such as Trivy keep their last results between runs, as their
scans run in the background. Only used by security, and only for the
host. Without it, scanners are not used and security has only the
native tool's findings. See
L<System::InvAndConf::Packages::Inventory::Security/collect>.

- unfixed :: If true, Debian and Arch also report vulnerabilities
without a fix out yet, which are many and can not be acted on. Ignored
for other families. Default :: 0

- scanners :: Array ref of the scanners to use, such as C<['trivy']>.
Only used for the host, and only with C<state_dir>. Default ::
C<['trivy']>

- scanner_os :: If true, scanners check OS packages too where there is
a native tool, merged with its findings by CVE. Where there is none,
such as Alpine or Debian without debsecan, they check OS packages
anyway. Default :: 0

- trivy :: Hash ref of options for Trivy, such as C<interval> and
C<server>, see
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy/Options>.
Only used with C<state_dir>.

These are for security, see
L<System::InvAndConf::Packages::Inventory::Security/collect>.

    my $packages = System::InvAndConf::Packages->collect(
        want      => [qw(packages.installed packages.security)],
        state_dir => $dir
    );
    # { installed => [ ... ], security => { items => [ ... ], sources => ['debsecan'], ... } }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	$opts{target} = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );

	return $class->SUPER::collect(%opts);
}

=head2 totals

Returns a hash ref of C<pending_updates>, how many updates are pending,
as C<packages.totals> of the report, from C<packages.updates> of
C<collected>, the report so far. Without it, dies with the error it was
skipped for, or returns undef if there was none, see
L<System::InvAndConf::Area/needed>.

    my $totals = System::InvAndConf::Packages->totals( collected => $report );    # { pending_updates => 3 }

=cut

sub totals {
	my ( $class, %opts ) = @_;

	my $updates = System::InvAndConf::Area::needed( $opts{collected}, 'packages.updates' ) // return undef;

	return { pending_updates => scalar( @{$updates} ) };
}

=head2 oslvm_scans

Adds what Trivy finds to the trees of the OSLVMs of a report, see
L<System::InvAndConf/OSLVMs>, as C<packages.oslvm_scans>, a late part,
see L<System::InvAndConf/Late parts>, as each kind is scanned in one
run for all of them, see
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy>.

- system containers :: Running LXC, Incus, LXD, and nspawn containers
whose C<packages.installed> was collected. Each gets
C<packages.security>, the findings of a scan of its root, with files as
seen inside it. One not scanned yet has none. Without Trivy, it is
skipped for each.

- Docker and Podman containers :: Running or not. Each gets
C<packages.installed>, the packages of its image, and
C<packages.security>, the findings in it, with C<source> as C<trivy
image>, as fixing them means rebuilding the image, so containers from
the same image share one scan. One without an image ID, whose image has
not been scanned yet, or without Trivy, is skipped for both, with why.

Takes C<collected>, the report, C<oslvms>, the paths asked for inside
OSLVMs, doing nothing unless C<packages.security> is one, and...

- state_dir :: Where Trivy keeps the last results of its scans. Without
it, Trivy is not used.

- trivy :: Hash ref of options for Trivy, see
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy/Options>.

Returns a hash ref of C<roots> and C<images>, how many of each were
asked of Trivy, or undef if there are no OSLVM trees or
C<packages.security> is not asked for in them.

    my $scans = System::InvAndConf::Packages->oslvm_scans( collected => $report, oslvms => ['packages'],
        state_dir => '/var/db/myapp' );
    # { roots => 2, images => 5 }

=cut

sub oslvm_scans {
	my ( $class, %opts ) = @_;

	my $inside = ( $opts{collected} // {} )->{oslvm};
	return undef if ref($inside) ne 'HASH';
	return undef if !System::InvAndConf::Area::wanted( $opts{oslvms} // [], 'packages.security' );
	require System::InvAndConf::Packages::Inventory::Security::scanners::Trivy;
	my $trivy  = 'System::InvAndConf::Packages::Inventory::Security::scanners::Trivy';
	my %trivy  = ( %{ $opts{trivy} // {} }, state_dir => $opts{state_dir} );
	my @oslvms = grep { defined( $_->{name} ) && defined( $_->{kind} ) }
		@{ System::InvAndConf::Area::found( $opts{collected}, 'virtualization.oslvms' ) // [] };

	# The roots of the containers whose packages were read, by OSLVM.
	my %roots;
	foreach my $oslvm ( grep { $_->{running} && defined( $_->{pid} ) && $_->{kind} =~ /\A(?:lxc|incus|lxd|nspawn)\z/ }
		@oslvms )
	{
		my $label = $oslvm->{kind} . '/' . $oslvm->{name};
		next if ref( System::InvAndConf::Area::found( $inside->{$label}, 'packages.installed' ) ) ne 'ARRAY';
		$roots{$label} = '/proc/' . $oslvm->{pid} . '/root';
	}
	my $root_scans = %roots ? $trivy->roots( %trivy, targets => \%roots ) : {};
	foreach my $label ( sort( keys(%roots) ) ) {
		my $tree = $inside->{$label};
		if ( !defined($root_scans) ) {
			push( @{ $tree->{skipped} }, 'packages.security' );
			$tree->{errors}{'packages.security'} = 'trivy is off or not installed';
			next;
		}
		# Files are kept as seen inside the container, as the pid in the
		# root changes each time it starts, so the root is taken from the
		# front of each, with or without its leading slash, as Trivy
		# gives both.
		( my $root_without_slash = $roots{$label} ) =~ s{\A/}{};
		my @items;
		foreach my $found ( @{ ( $root_scans->{$label} // {} )->{items} // [] } ) {
			my %item = ( source => 'trivy', %{$found} );
			$item{target} =~ s{\A/?\Q$root_without_slash\E(?=/|\z)}{} if defined( $item{target} );
			push( @items, \%item );
		}
		$tree->{packages}{security} = { items => \@items, sources => ['trivy'], source => 'trivy' };
	} ## end foreach my $label ( sort( keys(%roots) ) )

	# The images of the Docker and Podman containers, by ID, to their engine.
	my @engine_made = grep { $_->{kind} =~ /\A(?:docker|podman)\z/ } @oslvms;
	my %images      = map  { $_->{raw}{image_id} => $_->{kind} }
		grep { ref( $_->{raw} ) eq 'HASH' && defined( $_->{raw}{image_id} ) } @engine_made;
	my $image_scans = @engine_made ? $trivy->images( %trivy, images => \%images ) : undef;
	foreach my $oslvm (@engine_made) {
		my $tree = $inside->{ $oslvm->{kind} . '/' . $oslvm->{name} } // next;
		my $id   = ref( $oslvm->{raw} ) eq 'HASH'        ? $oslvm->{raw}{image_id} : undef;
		my $scan = defined($id) && defined($image_scans) ? $image_scans->{$id}     : undef;
		if ( !defined($scan) ) {
			my $why = 'its image has not been scanned yet';
			$why = 'trivy is off or not installed' if !defined($image_scans);
			$why = 'no image ID'                   if !defined($id);
			push( @{ $tree->{skipped} }, 'packages.installed', 'packages.security' );
			$tree->{errors}{$_} = $why foreach qw(packages.installed packages.security);
			next;
		}
		$tree->{packages}{installed} = $scan->{packages};
		$tree->{packages}{security}  = {
			items => [
				map {
					{ %{$_}, source => 'trivy image' }
				} @{ $scan->{items} }
			],
			sources => ['trivy image'],
			source  => 'trivy image',
		};
	} ## end foreach my $oslvm (@engine_made)

	return { roots => scalar( keys(%roots) ), images => scalar( keys(%images) ) };
} ## end sub oslvm_scans

=head2 running

Returns the packages something on the host is running, as
C<packages.running> of the report, a late part, see
L<System::InvAndConf/Late parts>, as
L<System::InvAndConf::Packages::Processes/running> gives them, each a
hash ref of C<package>, and C<commands> and C<services>, array refs of
what uses it.

It also sets C<packages> on each row of C<network.listening>, an array
ref of the packages the processes holding it use, or undef if none of
them could be looked up. And with C<packages.running> in C<oslvms>, it
does both for each OSLVM collected, putting what its processes run in
its tree, for FreeBSD jails, and on Linux, the containers whose C<pid>
is known. Processes in other containers are left out.

Takes C<collected>, the report, C<oslvms>, the paths asked for inside
OSLVMs, and...

- libraries :: If false, only the binaries count, not the libraries
they have loaded. Default :: 1

- os :: The OS, as C<$OSNAME>. Default :: C<$OSNAME>

Dies if the processes can not be listed, with why, each OSLVM's tree
then having it skipped too.

    my $running = System::InvAndConf::Packages->running( collected => $report, oslvms => ['packages.running'] );
    # [ { package => 'openssh-server', commands => ['sshd'], services => ['ssh.service'] } ]

=cut

sub running {
	my ( $class, %opts ) = @_;

	require System::InvAndConf::Packages::Processes;
	require System::InvAndConf::Services;
	require System::InvAndConf::Util;
	my $collected = $opts{collected} // {};
	my %lookup    = ( libraries => $opts{libraries} // 1, ( defined( $opts{os} ) ? ( os => $opts{os} ) : () ) );
	my $inside    = {};
	if ( System::InvAndConf::Area::wanted( $opts{oslvms} // [], 'packages.running' ) ) {
		$inside = $collected->{oslvm} // {};
	}

	# the packages behind what listens, on the host and in each OSLVM
	foreach my $tree ( $collected, values( %{$inside} ) ) {
		my $listening = System::InvAndConf::Area::found( $tree, 'network.listening' );
		next if ref($listening) ne 'ARRAY';
		my @pids     = map { @{ $_->{pids} // [] } } @{$listening};
		my $packages = eval { System::InvAndConf::Packages::Processes::packages( %lookup, pids => \@pids ) } // {};
		foreach my $listener ( @{$listening} ) {
			my @known = grep { defined( $packages->{$_} ) } @{ $listener->{pids} // [] };
			my %names = map  { $_ => 1 } map { @{ $packages->{$_} } } @known;
			$listener->{packages} = @known ? [ sort( keys(%names) ) ] : undef;
		}
	} ## end foreach my $tree ( $collected, values( %{$inside...}))

	my @services = map { { name => $_->{row}{name}, pid => $_->{row}{pid}, jail => $_->{jail} } }
		@{ System::InvAndConf::Services::rows_in($collected) };
	my $listed = eval { System::InvAndConf::Packages::Processes::processes( %lookup, services => \@services ) };
	if ( ref($listed) ne 'ARRAY' ) {
		# not known inside the OSLVMs either
		push( @{ $_->{skipped} }, 'packages.running' ) foreach values( %{$inside} );
		( my $error = $EVAL_ERROR || 'the processes could not be listed' ) =~ s/\s+\z//;
		die( $error . "\n" );
	}

	# Which OSLVM a process is in, by its jail's name or the mount
	# namespace of its container.
	my %label_of;
	foreach my $oslvm ( @{ System::InvAndConf::Area::found( $collected, 'virtualization.oslvms' ) // [] } ) {
		next if !$oslvm->{running} || !defined( $oslvm->{name} ) || !defined( $oslvm->{kind} );
		my $label = $oslvm->{kind} . '/' . $oslvm->{name};
		if ( $oslvm->{kind} eq 'jail' ) {
			$label_of{ 'jail ' . $oslvm->{name} } = $label;
			next;
		}
		next if !defined( $oslvm->{pid} );
		my $mnt_ns = readlink( System::InvAndConf::Util::root_path( '/proc/' . $oslvm->{pid} . '/ns/mnt' ) );
		$label_of{ 'mnt ' . $mnt_ns } = $label if defined($mnt_ns);
	} ## end foreach my $oslvm ( @{ System::InvAndConf::Area::found...})

	my ( @host, %in_oslvm );
	foreach my $process ( @{$listed} ) {
		if ( !defined( $process->{jail} ) && !$process->{other_root} ) {
			push( @host, $process );
			next;
		}
		my $where = defined( $process->{jail} ) ? 'jail ' . $process->{jail} : 'mnt ' . ( $process->{mnt_ns} // '' );
		my $label = $label_of{$where} // next;
		push( @{ $in_oslvm{$label} }, $process );
	}
	foreach my $label ( grep { ref( $inside->{$_} ) eq 'HASH' } keys(%in_oslvm) ) {
		$inside->{$label}{packages}{running}
			= System::InvAndConf::Packages::Processes::running( %lookup, processes => $in_oslvm{$label} );
	}

	return System::InvAndConf::Packages::Processes::running( %lookup, processes => \@host );
} ## end sub running

=head2 update_package_db

Refreshes the package database. Dies if it fails. See
L<System::InvAndConf::Packages::Config/update_package_db>.

    System::InvAndConf::Packages->update_package_db;

=cut

sub update_package_db {
	my ( $class, %opts ) = @_;

	require System::InvAndConf::Packages::Config;

	return System::InvAndConf::Packages::Config->update_package_db(%opts);
}

1;
