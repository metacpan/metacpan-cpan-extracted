package System::InvAndConf::Shares::NFS;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(dirname);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Shares::NFS - NFS exports, from the exports files, exportfs, and ZFS

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The main exports file, on both OSes.
our $EXPORTS_FILE = '/etc/exports';

# Linux's dir of extra exports files, read after it.
our $EXPORTS_DIR = '/etc/exports.d';

# mountd flags taking a value, so the value is not taken as an exports file.
our %MOUNTD_VALUE_FLAGS = map { $_ => 1 } qw(-h -p);

=head1 SYNOPSIS

    use System::InvAndConf::Shares::NFS;

    my $nfs = System::InvAndConf::Shares::NFS->collect;

=head1 DESCRIPTION

Reads what is exported over NFS.

- Linux :: C</etc/exports> and C</etc/exports.d/*.exports>, then
C<exportfs -v> for exports not in either, such as those made with
C<exportfs -o>. Default options given as C<-opts> after the path are
added to each client's.

- FreeBSD :: The exports files mountd reads, those given in
C<mountd_flags> in C</etc/rc.conf> or C</etc/rc.conf.local>, else
C</etc/exports>. A line may list several paths on one filesystem, and a
path may be on several lines, each with its own options and clients,
either hosts or one C<-network>. C<V4:> lines are reported with the
name C<V4:>.

- ZFS :: Datasets with C<sharenfs> set, at their mountpoint, with a
source of C<zfs:DATASET>.

Each path and client is reported once, with its options. A client is a
host or netgroup as written, a network as CIDR where it can be told,
such as C<-network 131.104.48 -mask 255.255.255.0> as
C<131.104.48.0/24>, or C<*> for anyone, a FreeBSD line without hosts.

Paths go through L<System::InvAndConf::Util/root_path>, for tests.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- shares :: Array ref of hash refs of C<name>, the path, or C<V4:>,
C<path>, C<source>, the file it was first found in, C<exportfs>, or
C<zfs:DATASET>, C<filesystem>, the mount point the path is on, or
undef if it is not there, and C<options>, a hash ref, C<sharenfs> for
ZFS, else empty.

- clients :: Array ref of hash refs of C<name>, C<client>, C<kind>,
C<any>, C<host>, C<netgroup>, or C<network>, C<options>, an array ref,
C<exported_with>, the other paths on its line, and C<source>, such as
C</etc/exports:3>.

- errors :: Array ref of what is wrong, such as a client given twice
for a path.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $nfs = System::InvAndConf::Shares::NFS->collect( os => 'freebsd' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os        = $opts{os} // $OSNAME;
	my %collected = ( shares => [], clients => [], errors => [] );
	my %share_index;
	my %client_index;
	my $add = sub {
		my ( $line, $source ) = @_;
		foreach my $dir ( @{ $line->{dirs} } ) {
			my $name = $line->{v4} ? 'V4:' : $dir;
			if ( !exists( $share_index{$name} ) ) {
				$share_index{$name} = scalar( @{ $collected{shares} } );
				push(
					@{ $collected{shares} },
					{
						name       => $name,
						path       => $dir,
						source     => $source,
						filesystem => filesystem_of($dir),
						options    => $line->{share_options} // {},
					}
				);
			} ## end if ( !exists( $share_index{$name} ) )
			my @exported_with = grep { $_ ne $dir } @{ $line->{dirs} };
			foreach my $client ( @{ $line->{clients} } ) {
				my $row = {
					name          => $name,
					client        => $client->{client},
					kind          => $client->{kind},
					options       => $client->{options},
					exported_with => \@exported_with,
					source        => $source . ( defined( $line->{line} ) ? ':' . $line->{line} : '' ),
				};
				my $key = $name . "\0" . $client->{client};
				if ( exists( $client_index{$key} ) ) {
					my $old = $collected{clients}[ $client_index{$key} ];
					push(
						@{ $collected{errors} },
						$name . ' '
							. $client->{client}
							. ' is given more than once, in '
							. $old->{source} . ' and '
							. $row->{source}
					) if !$line->{v4};
					$collected{clients}[ $client_index{$key} ] = $row;
					next;
				} ## end if ( exists( $client_index{$key} ) )
				$client_index{$key} = scalar( @{ $collected{clients} } );
				push( @{ $collected{clients} }, $row );
			} ## end foreach my $client ( @{ $line->{clients} } )
		} ## end foreach my $dir ( @{ $line->{dirs} } )
	}; ## end $add = sub

	foreach my $path ( exports_files($os) ) {
		my $text = System::InvAndConf::Util::read_root($path);
		next if !defined($text);
		my $parsed = $os eq 'freebsd' ? parse_freebsd_exports($text) : parse_linux_exports($text);
		push( @{ $collected{errors} }, map { $path . ': ' . $_ } @{ $parsed->{errors} } );
		$add->( $_, $path ) foreach @{ $parsed->{lines} };
	}

	if ( $os ne 'freebsd' && defined( System::InvAndConf::Util::find_in_path('exportfs') ) ) {
		foreach my $line ( @{ parse_exportfs( System::InvAndConf::Util::run_command( 'exportfs', '-v' ) ) } ) {
			my $name = $line->{dirs}[0];
			my @new  = grep { !exists( $client_index{ $name . "\0" . $_->{client} } ) } @{ $line->{clients} };
			$add->( { %{$line}, clients => \@new }, 'exportfs' ) if @new;
		}
	}

	foreach my $line ( @{ zfs_exports($os) } ) {
		$add->( $line, 'zfs:' . $line->{dataset} );
	}

	# mountd allows a host once per filesystem, not just once per path.
	if ( $os eq 'freebsd' ) {
		my %filesystem_of = map { $_->{name} => $_->{filesystem} } @{ $collected{shares} };
		my %seen;
		foreach my $client ( @{ $collected{clients} } ) {
			next if $client->{name} eq 'V4:';
			my $filesystem = $filesystem_of{ $client->{name} } // next;
			my $key        = $filesystem . "\0" . $client->{client};
			my ($line)     = $client->{source} =~ /\A(.*:\d+)\z/;
			if ( defined( $seen{$key} ) && defined($line) && $seen{$key}{line} ne $line ) {
				my @lines = sort { ( $a =~ /(\d+)\z/ )[0] <=> ( $b =~ /(\d+)\z/ )[0] } ( $seen{$key}{line}, $line );
				push(
					@{ $collected{errors} },
					$client->{client}
						. ' is exported more than once on the filesystem '
						. $filesystem . ', in '
						. join( ' and ', @lines )
				);
			} ## end if ( defined( $seen{$key} ) && defined($line...))
			$seen{$key} //= { line => $line // '' };
		} ## end foreach my $client ( @{ $collected{clients} } )
	} ## end if ( $os eq 'freebsd' )

	return \%collected;
} ## end sub collect

=head1 FUNCTIONS

=head2 exports_files

Returns the exports files read, in order. On Linux, C</etc/exports> then
C</etc/exports.d/*.exports>. On FreeBSD, those given in
C<mountd_flags>, else C</etc/exports>.

    exports_files('linux');    # ( '/etc/exports', '/etc/exports.d/backup.exports' )

=cut

sub exports_files {
	my ($os) = @_;

	if ( $os eq 'freebsd' ) {
		my @files = mountd_files();
		return @files ? @files : ($EXPORTS_FILE);
	}

	my @files = ($EXPORTS_FILE);
	if ( opendir( my $dir_handle, System::InvAndConf::Util::root_path($EXPORTS_DIR) ) ) {
		push( @files, map { $EXPORTS_DIR . '/' . $_ } sort( grep { /\.exports\z/ } readdir($dir_handle) ) );
		closedir($dir_handle);
	}

	return @files;
} ## end sub exports_files

=head2 mountd_files

Returns the exports files given in FreeBSD's C<mountd_flags>, from
C</etc/rc.conf> then C</etc/rc.conf.local>, the last winning, or an
empty list if none are given, in which case mountd reads
C</etc/exports>.

    mountd_files();    # ( '/etc/exports', '/etc/exports.extra' )

=cut

sub mountd_files {
	my $flags;
	foreach my $path ( '/etc/rc.conf', '/etc/rc.conf.local' ) {
		foreach my $line ( split( /\n/, System::InvAndConf::Util::read_root($path) // '' ) ) {
			next if $line !~ /\A\s*mountd_flags=(?:"([^"]*)"|'([^']*)'|(\S*))/;
			$flags = $1 // $2 // $3;
		}
	}
	return () if !defined($flags);

	my @files;
	my @words = grep { $_ ne '' } split( /\s+/, $flags );
	while (@words) {
		my $word = shift(@words);
		if ( $MOUNTD_VALUE_FLAGS{$word} ) {
			shift(@words);
			next;
		}
		next if $word =~ /\A-/;
		push( @files, $word );
	}

	return @files;
} ## end sub mountd_files

=head2 logical_lines

Splits an exports file into its lines, comments and blank lines dropped,
lines ending in C<\> joined with the next. Returns an array ref of hash
refs of C<text>, C<line>, the line it starts on, and C<last>, the line
it ends on.

    logical_lines("/a \\\n  host\n");    # [ { text => '/a    host', line => 1, last => 2 } ]

=cut

sub logical_lines {
	my ($text) = @_;

	my @logical;
	my $pending;
	my $number = 0;
	foreach my $raw ( split( /\n/, $text // '' ) ) {
		$number++;
		my $line = $raw;
		$line =~ s/(?:\A|\s)#.*\z//;
		my $continued = $line =~ s/\\\s*\z//;
		if ( defined($pending) ) {
			$pending->{text} .= ' ' . $line;
			$pending->{last} = $number;
		} else {
			$pending = { text => $line, line => $number, last => $number };
		}
		next                       if $continued;
		push( @logical, $pending ) if $pending->{text} =~ /\S/;
		$pending = undef;
	} ## end foreach my $raw ( split( /\n/, $text // '' ) )
	push( @logical, $pending ) if defined($pending) && $pending->{text} =~ /\S/;

	return \@logical;
} ## end sub logical_lines

=head2 parse_linux_exports

Parses a Linux exports file. Returns a hash ref of C<lines>, an array ref
of hash refs of C<dirs>, an array ref of the one path, C<line>, C<last>,
and C<clients>, an array ref of hash refs of C<client>, C<kind>, and
C<options>, and C<errors>.

    parse_linux_exports("/srv -sync 10.0.0.0/24(rw) host(ro)\n");
    # { lines => [ { dirs => ['/srv'], line => 1, last => 1, clients => [
    #     { client => '10.0.0.0/24', kind => 'network', options => [ 'sync', 'rw' ] },
    #     { client => 'host', kind => 'host', options => [ 'sync', 'ro' ] } ] } ], errors => [] }

=cut

sub parse_linux_exports {
	my ($text) = @_;

	my %parsed = ( lines => [], errors => [] );
	foreach my $logical ( @{ logical_lines($text) } ) {
		my $rest = $logical->{text};
		$rest =~ s/\A\s+//;
		my $dir;
		if ( $rest =~ s/\A"([^"]*)"\s*// ) {
			$dir = $1;
		} elsif ( $rest =~ s/\A(\S+)\s*// ) {
			$dir = $1;
		}
		if ( !defined($dir) || $dir !~ m{\A/} ) {
			push( @{ $parsed{errors} }, 'line ' . $logical->{line} . ' does not start with a path' );
			next;
		}
		my @words = grep { $_ ne '' } split( /\s+/, $rest );
		my @defaults;
		if ( @words && $words[0] =~ /\A-(.*)\z/ ) {
			@defaults = grep { $_ ne '' } split( /,/, $1 );
			shift(@words);
		}
		my @clients;
		foreach my $word (@words) {
			if ( $word !~ /\A([^()]*)(?:\(([^()]*)\))?\z/ ) {
				push(
					@{ $parsed{errors} },
					'line ' . $logical->{line} . ' has a client that can not be read, ' . $word
				);
				next;
			}
			my ( $client, $options ) = ( $1, $2 );
			$client = normalize_client( $client eq '' ? '*' : $client );
			push(
				@clients,
				{
					client  => $client,
					kind    => client_kind($client),
					options => [ @defaults, grep { $_ ne '' } split( /,/, $options // '' ) ],
				}
			);
		} ## end foreach my $word (@words)
		# A path without clients is exported to anyone.
		@clients = ( { client => '*', kind => 'any', options => [@defaults] } ) if !@clients;
		push(
			@{ $parsed{lines} },
			{ dirs => [$dir], line => $logical->{line}, last => $logical->{last}, clients => \@clients }
		);
	} ## end foreach my $logical ( @{ logical_lines($text) })

	return \%parsed;
} ## end sub parse_linux_exports

=head2 parse_freebsd_exports

Parses a FreeBSD exports file, as L</parse_linux_exports>, but a line
may have several C<dirs>, C<v4>, 1 for a C<V4:> line, and C<options>,
the line's options, which apply to each of its clients, its hosts, its
one network, or C<*> if it has neither.

    parse_freebsd_exports("/usr /usr/local -maproot=0:10 friends\n");
    # { lines => [ { dirs => [ '/usr', '/usr/local' ], v4 => 0, line => 1, last => 1, options => ['maproot=0:10'],
    #     clients => [ { client => 'friends', kind => 'host', options => ['maproot=0:10'] } ] } ], errors => [] }

=cut

sub parse_freebsd_exports {
	my ($text) = @_;

	my %parsed = ( lines => [], errors => [] );
	foreach my $logical ( @{ logical_lines($text) } ) {
		my $line = parse_freebsd_line( $logical->{text} );
		if ( defined( $line->{error} ) ) {
			push( @{ $parsed{errors} }, 'line ' . $logical->{line} . ' ' . $line->{error} );
			next if !@{ $line->{dirs} };
		}
		delete( $line->{error} );
		push( @{ $parsed{lines} }, { %{$line}, line => $logical->{line}, last => $logical->{last} } );
	}

	return \%parsed;
} ## end sub parse_freebsd_exports

=head2 parse_freebsd_line

Parses one FreeBSD exports line, continuations already joined. Returns
a hash ref of C<dirs>, C<v4>, C<options>, the line's options without
their C<->, C<clients>, as for L</parse_freebsd_exports>, and C<error>,
what is wrong with it, or undef.

    parse_freebsd_line('/a -ro -network 192.168.0/24');
    # { dirs => ['/a'], v4 => 0, options => ['ro'], error => undef,
    #   clients => [ { client => '192.168.0.0/24', kind => 'network', options => ['ro'] } ] }

=cut

sub parse_freebsd_line {
	my ($text) = @_;

	my @words = grep { $_ ne '' } split( /\s+/, $text // '' );
	my %line  = ( dirs => [], v4 => 0, options => [], clients => [], error => undef );
	if ( @words && $words[0] eq 'V4:' ) {
		$line{v4} = 1;
		shift(@words);
	}
	while ( @words && $words[0] =~ m{\A/} ) {
		push( @{ $line{dirs} }, shift(@words) );
	}
	if ( !@{ $line{dirs} } ) {
		$line{error} = 'does not start with a path';
		return \%line;
	}

	my ( $network, $mask );
	my @hosts;
	while (@words) {
		my $word = shift(@words);
		if ( $word =~ /\A-(network|mask)(?:=(.*))?\z/ ) {
			my $value = $2 // shift(@words);
			if ( $1 eq 'network' ) {
				$network = $value;
			} else {
				$mask = $value;
			}
		} elsif ( $word =~ /\A-(.+)\z/ ) {
			push( @{ $line{options} }, grep { $_ ne '' } split( /,/, $1 ) );
		} else {
			push( @hosts, $word );
		}
	} ## end while (@words)

	my @options = @{ $line{options} };
	if ( defined($network) ) {
		my $client = freebsd_network( $network, $mask );
		push( @{ $line{clients} }, { client => $client, kind => 'network', options => [@options] } );
		$line{error} = 'has both hosts and a network' if @hosts;
	}
	foreach my $host (@hosts) {
		push( @{ $line{clients} }, { client => $host, kind => client_kind($host), options => [@options] } );
	}
	push( @{ $line{clients} }, { client => '*', kind => 'any', options => [@options] } ) if !@{ $line{clients} };

	return \%line;
} ## end sub parse_freebsd_line

=head2 freebsd_network

Turns a FreeBSD C<-network> and C<-mask> into CIDR where it can, the
missing octets of an IPv4 network filled in as 0, and without a mask or
prefix, one taken from how many octets are given. A named network or
mask is kept as C<NETWORK/MASK>.

    freebsd_network( '131.104.48', '255.255.255.0' );    # '131.104.48.0/24'
    freebsd_network('192.168.0/24');                     # '192.168.0.0/24'

=cut

sub freebsd_network {
	my ( $network, $mask ) = @_;

	return $network . ( defined($mask) ? '/' . $mask : '' ) if $network =~ /:/;
	my ( $address, $prefix ) = split( m{/}, $network, 2 );
	return $network . ( defined($mask) ? '/' . $mask : '' ) if $address !~ /\A\d{1,3}(?:\.\d{1,3}){0,3}\z/;
	my @octets = split( /\./, $address );
	my $given  = scalar(@octets);
	push( @octets, 0 ) while @octets < 4;
	if ( !defined($prefix) && defined($mask) ) {
		$prefix = mask_prefix($mask);
		return join( '.', @octets ) . '/' . $mask if !defined($prefix);
	}
	$prefix //= $given < 4 ? $given * 8 : undef;

	return join( '.', @octets ) . ( defined($prefix) ? '/' . $prefix : '' );
} ## end sub freebsd_network

=head2 mask_prefix

Returns the prefix length of a dotted IPv4 netmask, or undef if it is not
one.

    mask_prefix('255.255.255.0');    # 24

=cut

sub mask_prefix {
	my ($mask) = @_;

	return undef if ( $mask // '' ) !~ /\A(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\z/;
	my @octets = ( $1, $2, $3, $4 );
	return undef if grep { $_ > 255 } @octets;
	my $bits = join( '', map { sprintf( '%08b', $_ ) } @octets );
	return undef if $bits !~ /\A(1*)0*\z/;

	return length($1);
} ## end sub mask_prefix

=head2 normalize_client

Returns a Linux client as reported, an C<ADDRESS/NETMASK> as CIDR, else as
given.

    normalize_client('10.0.0.0/255.255.255.0');    # '10.0.0.0/24'

=cut

sub normalize_client {
	my ($client) = @_;

	if ( $client =~ m{\A([\d.]+)/(\d+\.\d+\.\d+\.\d+)\z} ) {
		my $prefix = mask_prefix($2);
		return $1 . '/' . $prefix if defined($prefix);
	}

	return $client;
} ## end sub normalize_client

=head2 client_kind

Returns what a client is, C<any> for C<*>, C<netgroup> for C<@NAME>,
C<network> for one with a C</>, else C<host>, which on FreeBSD includes
netgroups, as they are written the same.

    client_kind('@trusted');    # 'netgroup'

=cut

sub client_kind {
	my ($client) = @_;

	return 'any'      if $client eq '*';
	return 'netgroup' if $client =~ /\A@/;
	return 'network'  if $client =~ m{/};

	return 'host';
}

=head2 parse_exportfs

Parses C<exportfs -v>, each path followed by its clients, a long path
putting them on the next line, C<< <world> >> being C<*>. Returns an array
ref of lines, as for L</parse_linux_exports>.

    parse_exportfs("/srv\t10.0.0.0/24(rw,sync)\n");
    # [ { dirs => ['/srv'], clients => [ { client => '10.0.0.0/24', kind => 'network', options => [ 'rw', 'sync' ] } ] } ]

=cut

sub parse_exportfs {
	my ($text) = @_;

	my @lines;
	my $current;
	foreach my $raw ( split( /\n/, $text // '' ) ) {
		next if $raw !~ /\S/;
		my @words = grep { $_ ne '' } split( /\s+/, $raw );
		if ( $raw =~ m{\A/} ) {
			$current = { dirs => [ shift(@words) ], clients => [] };
			push( @lines, $current );
		}
		next if !defined($current);
		foreach my $word (@words) {
			next if $word !~ /\A([^()]*)\(([^()]*)\)\z/;
			my $client = $1 eq '<world>' ? '*' : normalize_client($1);
			push(
				@{ $current->{clients} },
				{ client => $client, kind => client_kind($client), options => [ split( /,/, $2 ) ] }
			);
		}
	} ## end foreach my $raw ( split( /\n/, $text // '' ) )

	return \@lines;
} ## end sub parse_exportfs

=head2 zfs_exports

Returns the datasets with C<sharenfs> set, as lines for L</collect>,
each with C<dataset>, its mountpoint as the one dir, C<share_options>,
C<sharenfs> to its value, and its clients. On FreeBSD the value is
exports options and hosts. On Linux it is comma separated, with
C<rw=> and C<ro=> giving colon separated clients, the rest options for
each. C<on> is anyone with no options.

    zfs_exports('linux');
    # [ { dataset => 'tank/srv', dirs => ['/tank/srv'], share_options => { sharenfs => 'rw=@10.0.0.0/24' },
    #     clients => [ { client => '10.0.0.0/24', kind => 'network', options => ['rw'] } ] } ]

=cut

sub zfs_exports {
	my ($os) = @_;

	return [] if !defined( System::InvAndConf::Util::find_in_path('zfs') );
	my $output = System::InvAndConf::Util::run_command( 'zfs', 'get', '-H', '-o', 'name,property,value', '-t',
		'filesystem', 'sharenfs,mountpoint' );
	my %datasets;
	foreach my $raw ( split( /\n/, $output // '' ) ) {
		my ( $dataset, $property, $value ) = split( /\t/, $raw );
		next if !defined($value);
		$datasets{$dataset}{$property} = $value;
	}

	my @lines;
	foreach my $dataset ( sort( keys(%datasets) ) ) {
		my $sharenfs   = $datasets{$dataset}{sharenfs}   // 'off';
		my $mountpoint = $datasets{$dataset}{mountpoint} // '';
		next if $sharenfs eq 'off' || $sharenfs eq '-' || $mountpoint !~ m{\A/};
		my @clients;
		if ( $sharenfs eq 'on' ) {
			@clients = ( { client => '*', kind => 'any', options => [] } );
		} elsif ( $os eq 'freebsd' ) {
			@clients = @{ parse_freebsd_line( $mountpoint . ' ' . $sharenfs )->{clients} };
		} else {
			@clients = @{ parse_zfs_linux($sharenfs) };
		}
		push(
			@lines,
			{
				dataset       => $dataset,
				dirs          => [$mountpoint],
				share_options => { sharenfs => $sharenfs },
				clients       => \@clients
			}
		);
	} ## end foreach my $dataset ( sort( keys(%datasets) ) )

	return \@lines;
} ## end sub zfs_exports

=head2 parse_zfs_linux

Parses a Linux C<sharenfs> value into clients, as for L</zfs_exports>.
A C<@> before a network is dropped.

    parse_zfs_linux('rw=@10.0.0.0/24:host,no_root_squash');
    # [ { client => '10.0.0.0/24', kind => 'network', options => [ 'rw', 'no_root_squash' ] },
    #   { client => 'host', kind => 'host', options => [ 'rw', 'no_root_squash' ] } ]

=cut

sub parse_zfs_linux {
	my ($value) = @_;

	my @options;
	my @lists;
	foreach my $item ( grep { $_ ne '' } split( /,/, $value // '' ) ) {
		if ( $item =~ /\A(rw|ro)=(.+)\z/ ) {
			push( @lists, [ $1, $2 ] );
		} else {
			push( @options, $item );
		}
	}
	return [ { client => '*', kind => 'any', options => \@options } ] if !@lists;

	my @clients;
	foreach my $list (@lists) {
		my ( $access, $hosts ) = @{$list};
		foreach my $host ( grep { $_ ne '' } split( /:/, $hosts ) ) {
			$host =~ s{\A@(?=[\d.]+/)}{};
			push( @clients, { client => $host, kind => client_kind($host), options => [ $access, @options ] } );
		}
	}

	return \@clients;
} ## end sub parse_zfs_linux

=head2 filesystem_of

Returns the mount point a path is on, found by walking up from it while
the device stays the same, or undef if it is not there. The path goes
through L<System::InvAndConf::Util/root_path>.

    filesystem_of('/usr/local');    # '/usr'

=cut

sub filesystem_of {
	my ($path) = @_;

	my @path_stat = stat( System::InvAndConf::Util::root_path($path) );
	return undef if !@path_stat;
	my $dir = $path;
	while ( $dir ne '/' ) {
		my $parent      = dirname($dir);
		my @parent_stat = stat( System::InvAndConf::Util::root_path($parent) );
		last if !@parent_stat || $parent_stat[0] != $path_stat[0];
		$dir = $parent;
	}

	return $dir;
} ## end sub filesystem_of

1;
