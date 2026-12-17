package System::InvAndConf::Storage::Inventory::ZFS;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::ZFS - ZFS datasets and their properties

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Properties whose values are sizes, compared as bytes.
our %SIZE_PROPERTIES = (
	recordsize           => 1,
	volsize              => 1,
	volblocksize         => 1,
	quota                => 1,
	refquota             => 1,
	reservation          => 1,
	refreservation       => 1,
	special_small_blocks => 1,
);

# Properties that can only be set when a dataset is made.
our %CREATE_ONLY = (
	casesensitivity => 1,
	normalization   => 1,
	utf8only        => 1,
	volblocksize    => 1,
	encryption      => 1,
	keyformat       => 1,
	pbkdf2iters     => 1,
);

# Properties left out for now, as encrypted datasets need their keys
# handled.
our %LATER = (
	encryption  => 1,
	keyformat   => 1,
	keylocation => 1,
	pbkdf2iters => 1,
);

# Where a dataset's property may have been set, to it counting as set
# on it, rather than inherited or a default.
our %OWN_SOURCES = (
	local    => 1,
	received => 1,
);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::ZFS;

    # every dataset, with the properties set on it, for an inventory
    my $all = System::InvAndConf::Storage::Inventory::ZFS->collect( ignore => ['zroot/iocage/**'] );

    # some, with every property, for planning
    my $some = System::InvAndConf::Storage::Inventory::ZFS->collect( names => [ 'zroot/srv', 'zroot/srv/pg' ] );

=head1 DESCRIPTION

Lists datasets via C<zfs list> and C<zfs get>, the same on Linux and
FreeBSD. Nothing is run unless ZFS is loaded, as running C<zfs> can load
it. Snapshots are left out.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- loaded :: 1 if ZFS is loaded, else 0. Nothing else is filled in if 0.

- pools :: Array ref of the imported pools' names.

- datasets :: Hash ref of dataset names to hash refs of C<type>,
C<filesystem> or C<volume>, C<mountpoint>, the C<mountpoint>
property's value, C<properties>, names to values, and C<sources>,
names to where each was set, such as C<local>, C<default>, or
C<inherited from zroot>.

Takes...

- names :: Array ref of datasets to get every property of, for planning.
Those not there are left out. Without it, every dataset is listed with
only the properties set on it, C<local> or C<received>.

- ignore :: Array ref of globs of datasets to leave out, see
L</glob_regex>. Only without C<names>.

- inherited :: Without C<names>, also give the properties inherited from
a parent, so what is in effect is known for all but defaults.

- os :: The OS, for tests. Default :: C<$OSNAME>

Dies if C<zpool list>, C<zfs list>, or C<zfs get> fails while ZFS is
loaded, so a caller does not take every dataset as gone.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %collected = ( loaded => 0, pools => [], datasets => {} );
	return \%collected if !loaded( $opts{os} );
	$collected{loaded} = 1;

	my $pools = System::InvAndConf::Util::run_command( 'zpool', 'list', '-H', '-o', 'name' );
	die("zpool list failed\n") if !defined($pools);
	my @pool_names;
	foreach my $pool_name ( split( /\n/, $pools ) ) {
		next if $pool_name eq '';
		push( @pool_names, $pool_name );
	}
	$collected{pools} = \@pool_names;

	my $list_output = System::InvAndConf::Util::run_command( 'zfs', 'list', '-H', '-p', '-o', 'name,type,mountpoint',
		'-t', 'filesystem,volume' );
	die("zfs list failed\n") if !defined($list_output);
	my $datasets = parse_list($list_output);

	my @get_command;
	if ( defined( $opts{names} ) ) {
		my %wanted;
		foreach my $name ( @{ $opts{names} } ) {
			$wanted{$name} = 1;
		}
		my %wanted_datasets;
		foreach my $name ( keys( %{$datasets} ) ) {
			if ( $wanted{$name} ) {
				$wanted_datasets{$name} = $datasets->{$name};
			}
		}
		$datasets = \%wanted_datasets;
		if ( !%{$datasets} ) {
			$collected{datasets} = $datasets;
			return \%collected;
		}
		@get_command = ( 'zfs', 'get', '-H', '-p', '-o', 'name,property,value,source', 'all' );
		push( @get_command, sort( keys( %{$datasets} ) ) );
	} else {
		my @regexes = map { glob_regex($_) } @{ $opts{ignore} // [] };
		my $sources = 'local,received';
		$sources .= ',inherited' if $opts{inherited};
		foreach my $name ( keys( %{$datasets} ) ) {
			foreach my $regex (@regexes) {
				if ( $name =~ $regex ) {
					delete( $datasets->{$name} );
					last;
				}
			}
		}
		@get_command = (
			'zfs', 'get', '-H', '-p', '-o', 'name,property,value,source', '-s', $sources, '-t',
			'filesystem,volume', 'all'
		);
	} ## end else [ if ( defined( $opts{names} ) ) ]
	my $get_output = System::InvAndConf::Util::run_command(@get_command);
	die("zfs get failed\n") if !defined($get_output);
	my $properties = parse_get($get_output);
	foreach my $name ( keys( %{$datasets} ) ) {
		$datasets->{$name}{properties} = $properties->{$name}{values}  // {};
		$datasets->{$name}{sources}    = $properties->{$name}{sources} // {};
	}
	$collected{datasets} = $datasets;

	return \%collected;
} ## end sub collect

=head2 inventory

Returns what L</collect> gives, taking the same options, with C<items>,
the datasets as the rows of an inventory, sorted by name, each a hash ref
of C<name>, C<type>, C<mountpoint>, and C<raw>, a hash ref of its
C<properties> and C<sources>. Empty if ZFS is not loaded.

    my $zfs = System::InvAndConf::Storage::Inventory::ZFS->inventory( inherited => 1 );
    # { loaded => 1, pools => ['zroot'], datasets => { ... },
    #   items => [ { name => 'zroot/srv', type => 'filesystem', mountpoint => '/srv',
    #                raw => { properties => { compression => 'zstd' }, sources => { compression => 'local' } } } ] }

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $collected = $class->collect(%opts) // return undef;
	my $datasets  = $collected->{datasets};
	$collected->{items} = [
		map {
			{
				name       => $_,
				type       => $datasets->{$_}{type},
				mountpoint => $datasets->{$_}{mountpoint},
				raw        => {
					properties => $datasets->{$_}{properties} // {},
					sources    => $datasets->{$_}{sources}    // {},
				},
			}
		} sort( keys( %{$datasets} ) )
	];

	return $collected;
} ## end sub inventory

=head1 FUNCTIONS

=head2 loaded

Returns 1 if ZFS is loaded, else 0, without loading it, via
C</sys/module/zfs> on Linux and C<kldstat -q -m zfs> on FreeBSD. Takes
the OS, default C<$OSNAME>.

=cut

sub loaded {
	my ($os) = @_;

	$os //= $OSNAME;
	if ( $os eq 'freebsd' ) {
		my @status    = System::InvAndConf::Util::run_command_status( 'kldstat', '-q', '-m', 'zfs' );
		my $exit_code = $status[1];
		return 1 if $exit_code == 0;
		return 0;
	}
	return 1 if -d System::InvAndConf::Util::root_path('/sys/module/zfs');
	return 0;
} ## end sub loaded

=head2 dependents

Returns the children and snapshots of a dataset, an array ref of their
names, from C<zfs list -r -t all>, or undef if that fails.

    my $dependents = dependents('zroot/srv/old');    # [ 'zroot/srv/old@daily', 'zroot/srv/old/sub' ]

=cut

sub dependents {
	my ($name) = @_;

	my $list = System::InvAndConf::Util::run_command( 'zfs', 'list', '-H', '-o', 'name', '-r', '-t', 'all', $name );
	return undef if !defined($list);

	my @dependents;
	foreach my $listed_name ( split( /\n/, $list ) ) {
		next if $listed_name eq '';
		# the list starts with the dataset itself
		next if $listed_name eq $name;
		push( @dependents, $listed_name );
	}

	return \@dependents;
} ## end sub dependents

=head2 parse_list

Parses C<zfs list -H -p -o name,type,mountpoint>. Returns a hash ref of
names to hash refs of C<type> and C<mountpoint>.

    parse_list("zroot/srv\tfilesystem\t/srv\n");    # { 'zroot/srv' => { type => 'filesystem', mountpoint => '/srv' } }

=cut

sub parse_list {
	my ($text) = @_;

	my %datasets;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields     = split( /\t/, $line );
		my $name       = $fields[0];
		my $type       = $fields[1];
		my $mountpoint = $fields[2];
		next if !defined($mountpoint);
		$datasets{$name} = { type => $type, mountpoint => $mountpoint };
	}

	return \%datasets;
} ## end sub parse_list

=head2 parse_get

Parses C<zfs get -H -p -o name,property,value,source>. Returns a hash
ref of names to hash refs of C<values> and C<sources>, each property
names to theirs.

    parse_get("zroot/srv\tcompression\tzstd\tlocal\n");
    # { 'zroot/srv' => { values => { compression => 'zstd' }, sources => { compression => 'local' } } }

=cut

sub parse_get {
	my ($text) = @_;

	my %properties;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields   = split( /\t/, $line );
		my $name     = $fields[0];
		my $property = $fields[1];
		my $value    = $fields[2];
		my $source   = $fields[3];
		next if !defined($source);
		$properties{$name}{values}{$property}  = $value;
		$properties{$name}{sources}{$property} = $source;
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%properties;
} ## end sub parse_get

=head2 size_bytes

Returns a size, such as C<16K>, C<1.5G>, C<40GiB>, C<16384>, or
C<none>, as bytes, or undef if it is not a size. C<none> is 0, as C<zfs
get -p> gives it. Else as L<System::InvAndConf::Util/size_bytes>, a
number alone being bytes, and nothing after it allowed.

    size_bytes('16K');    # 16384

=cut

sub size_bytes {
	my ($size) = @_;

	return 0 if defined($size) && !ref($size) && lc($size) eq 'none';

	return System::InvAndConf::Util::size_bytes( $size, unit => 'B', whole => 1 );
}

=head2 same_value

Returns 1 if a property's value now is the one wanted, else 0. Sizes
are compared as bytes, C<on> and C<off> without case, the rest exactly.
A C<refreservation> of C<auto> is the same as any set, as ZFS shows the
size it worked out, not C<auto>, and keeps it in step with the volsize.
Takes the property, the value now, and the one wanted.

    same_value( 'recordsize', '16384', '16K' );    # 1

=cut

sub same_value {
	my ( $property, $have, $want ) = @_;

	return 0 if !defined($have);
	if ( $property eq 'refreservation' && $want eq 'auto' ) {
		my $have_bytes = size_bytes($have);
		return ( defined($have_bytes) && $have_bytes > 0 ) ? 1 : 0;
	}
	if ( $SIZE_PROPERTIES{$property} ) {
		my $have_bytes = size_bytes($have);
		my $want_bytes = size_bytes($want);
		return 0 if !defined($have_bytes);
		return 0 if !defined($want_bytes);
		return 1 if $have_bytes == $want_bytes;
		return 0;
	}
	if ( $want =~ /\A(?:on|off)\z/i ) {
		return 1 if lc($have) eq lc($want);
	}
	return 1 if $have eq $want;
	return 0;
} ## end sub same_value

=head2 valid_name

Returns 1 if a dataset name is safe, a pool then C</> separated parts of
letters, digits, and C<_ . : ->, else 0. Snapshots and bookmarks are
not datasets.

    valid_name('zroot/srv/pg');    # 1

=cut

sub valid_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 255;
	my $name_regex = qr{
		\A
		[A-Za-z][A-Za-z0-9_.:\-]*            # the pool
		(?: / [A-Za-z0-9_][A-Za-z0-9_.:\-]* )*  # then any number of /parts
		\z
	}x;
	return 0 if $name !~ $name_regex;
	# no part that is . or ..
	return 0 if $name =~ m{(?:\A|/)\.\.?(?:/|\z)};
	return 1;
} ## end sub valid_name

=head2 valid_property

Returns 1 if a property name is a native one, lowercase letters, digits,
and C<_>, or a user property, with a C<:>, else 0.

    valid_property('com.example:backup');    # 1

=cut

sub valid_property {
	my ($property) = @_;

	return 0 if !defined($property);
	return 0 if ref($property);
	return 0 if length($property) > 256;
	return 1 if $property =~ /\A[a-z][a-z0-9_]*\z/;
	return 1 if $property =~ /\A[a-z0-9][a-z0-9_.\-]*:[a-z0-9_.:\-]+\z/;
	return 0;
} ## end sub valid_property

=head2 valid_value

Returns 1 if a property value is a string or number without control
characters, at most 8192 long, and not starting with C<->, else 0.

    valid_value('zstd');    # 1

=cut

sub valid_value {
	my ($value) = @_;

	return 0 if !defined($value);
	return 0 if ref($value);
	return 0 if $value eq '';
	return 0 if length($value) > 8192;
	return 0 if $value =~ /[\x00-\x1f\x7f]/;
	return 0 if $value =~ /\A-/;
	return 1;
} ## end sub valid_value

=head2 glob_regex

Returns a regex for a dataset glob. C<*> matches within a part, C<**>
any number of parts, and C<?> one character other than C</>.

    'zroot/iocage/jails/www' =~ glob_regex('zroot/iocage/**');    # true

=cut

sub glob_regex {
	my ($glob) = @_;

	my $regex = '';
	foreach my $piece ( split( /(\*\*|\*|\?)/, $glob // '' ) ) {
		if ( $piece eq '**' ) {
			$regex .= '.*';
		} elsif ( $piece eq '*' ) {
			$regex .= '[^/]*';
		} elsif ( $piece eq '?' ) {
			$regex .= '[^/]';
		} else {
			$regex .= quotemeta($piece);
		}
	} ## end foreach my $piece ( split( /(\*\*|\*|\?)/, $glob...))

	return qr/\A$regex\z/;
} ## end sub glob_regex

1;
