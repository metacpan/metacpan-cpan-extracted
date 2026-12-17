package System::InvAndConf::Area;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Area - collecting the parts of an area into its part of the report

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    package System::InvAndConf::Storage;
    use parent qw(System::InvAndConf::Area);

    our @PARTS = (
        { key => 'block_devices', module => 'System::InvAndConf::Storage::Inventory::BlockDevices' },
        { key => 'raid',          module => 'System::InvAndConf::Storage::Inventory::RAID' },
    );

    # elsewhere, by the collect it inherits
    my $storage = System::InvAndConf::Storage->collect( want => ['storage.raid'] );

=head1 DESCRIPTION

The report is a tree, each area a key holding its parts, such as
C<storage.raid>. An area made of parts lists them in its C<@PARTS>, and
its entry point has this as its parent, so inherits L</collect>, which
collects them with L</collect_parts>. That keeps C<skipped> and
C<errors> of the report by path, so C<storage.san> failing is told apart
from it being empty.

An area that needs to do more, such as leave itself out in some cases,
overrides C<collect> and calls this one via C<SUPER::collect>. One that
is not made of parts has its own C<collect> and need not have this as
its parent.

Paths are joined with C<.>, as C<AREA> or C<AREA.PART>.

=head1 METHODS

=head2 collect

Collects the area's C<@PARTS> via L</collect_parts>, under its key, see
L</area_key>, and returns its tree, a hash ref with a key for each part
collected.

Takes the options of L</collect_parts>, such as C<want>, C<os>, and
C<family>, and options for a part under its key. A part that could not
be collected is left out and its path put in C<skipped> of
C<collected>, if given.

    my $storage = System::InvAndConf::Storage->collect( want => ['storage.raid'] );
    # { raid => { controllers => [ ... ], volumes => [ ... ], disks => [ ... ] } }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return collect_parts( area_key($class), declaration($class)->{parts}, %opts );
}

=head1 FUNCTIONS

=head2 wanted

Returns 1 if a path is to be collected, given the paths asked for,
else 0. A path is wanted if nothing was asked for, if it was asked for,
if an area it is in was, or if something in it was, so asking for
C<storage.san> collects the C<storage> area, but only its C<san>.

- want :: Array ref of paths asked for, or undef for all.

- path :: The path to check, such as C<storage> or C<storage.san>.

    System::InvAndConf::Area::wanted( ['storage.san'], 'storage' );         # 1
    System::InvAndConf::Area::wanted( ['storage.san'], 'storage.raid' );    # 0
    System::InvAndConf::Area::wanted( ['storage'],     'storage.raid' );    # 1
    System::InvAndConf::Area::wanted( undef,           'packages' );        # 1

=cut

sub wanted {
	my ( $want, $path ) = @_;

	return 1 if !defined($want);
	foreach my $wanted_path ( @{$want} ) {
		return 1 if $wanted_path eq $path;
		# asked for the area or part this path is in
		return 1 if index( $path, $wanted_path . '.' ) == 0;
		# asked for something in this path
		return 1 if index( $wanted_path, $path . '.' ) == 0;
	}

	return 0;
} ## end sub wanted

=head2 skipped

Returns 1 if a path is to be left out, given the paths not to collect,
else 0. A path is left out if it is one of them, or in one, so leaving
out C<storage.san> leaves C<storage.san.fc> out too, but not the rest
of C<storage>.

- skip :: Array ref of paths not to collect, or undef for none.

- path :: The path to check, such as C<storage> or C<storage.san>.

    System::InvAndConf::Area::skipped( ['storage.san'], 'storage.san' );       # 1
    System::InvAndConf::Area::skipped( ['storage.san'], 'storage.san.fc' );    # 1
    System::InvAndConf::Area::skipped( ['storage.san'], 'storage' );           # 0
    System::InvAndConf::Area::skipped( undef,           'storage' );           # 0

=cut

sub skipped {
	my ( $skip, $path ) = @_;

	foreach my $skipped_path ( @{ $skip // [] } ) {
		return 1 if $skipped_path eq $path || index( $path, $skipped_path . '.' ) == 0;
	}

	return 0;
}

=head2 found

Returns what is at a path of a report, or undef if the report is undef
or the path is not in it. For parts looking at what was collected
before them.

- collected :: The report so far, as given to a part, may be undef.

- path :: The path, such as C<storage.controllers>.

    my $controllers = System::InvAndConf::Area::found( $opts{collected}, 'storage.controllers' );
    # [ { name => 'mpt0', driver => 'mpt', ... } ], or undef

=cut

sub found {
	my ( $collected, $path ) = @_;

	my $node = $collected;
	foreach my $key ( split( /\./, $path ) ) {
		return undef if ref($node) ne 'HASH';
		$node = $node->{$key};
	}

	return $node;
} ## end sub found

=head2 needed

Returns what is at a path of a report, as L</found>, for a part built
from others collected before it, such as C<boot.summary> from
C<boot.firmware> and C<boot.loader>. If it is not there, dies with the
error it was skipped for, so the part is skipped for the same reason,
or returns undef if there was none, so it is skipped without one.

- collected :: The report so far, as given to a part.

- path :: The path, such as C<boot.loader>.

    my $loader = System::InvAndConf::Area::needed( $opts{collected}, 'boot.loader' ) // return undef;

=cut

sub needed {
	my ( $collected, $path ) = @_;

	my $found = found( $collected, $path );
	return $found if defined($found);

	my $error = ( ref($collected) eq 'HASH' ? $collected->{errors} // {} : {} )->{$path};
	die( $error . "\n" ) if defined($error);

	return undef;
} ## end sub needed

=head2 part_entry

Checks an entry of an area's C<@PARTS> or C<@LATE_PARTS> and returns
it filled in, so what reads one need not check it again. Dies saying
what is wrong if it is not as below.

An entry is a hash ref of...

- key :: The part's key, such as C<raid>, put in the tree as
C<< AREA->{raid} >> and collected by the path C<AREA.raid>. Letters,
digits, and C<_>. Required unless C<keys> is given.

- keys :: Array ref of keys, for a part whose module gives a hash ref of
several, each put in the tree under its own key and skipped by its own
path, as Network::Inventory::Links does for C<interfaces>,
C<addresses>, and the rest. Not with C<key>.

- module :: The module, loaded when the part is wanted. Required.

- method :: The method to call, as a class method. Default :: C<collect>

- oslvm :: Code ref saying how the part reaches an OSLVM, see
L<System::InvAndConf/OSLVMs>. Default :: as its module says

Returns a new hash ref of...

- key :: As given, or undef for a part of several.

- keys :: Array ref of its keys, the one of C<key>, or those of C<keys>.

- module :: As given.

- method :: As given, or C<collect>.

- oslvm :: As given, or undef.

    System::InvAndConf::Area::part_entry( { key => 'raid', module => 'System::InvAndConf::Storage::Inventory::RAID' } );
    # { key => 'raid', keys => ['raid'], module => 'System::InvAndConf::Storage::Inventory::RAID',
    #   method => 'collect', oslvm => undef }

    System::InvAndConf::Area::part_entry( { key => 'raid', methd => 'inventory', module => '...' } );
    # dies: part raid has an unknown key "methd", only key, keys, module, method, and oslvm

=cut

sub part_entry {
	my ($entry) = @_;

	die("a part is not a hash ref\n") if ref($entry) ne 'HASH';
	my $name_ok = sub { return defined( $_[0] ) && !ref( $_[0] ) && $_[0] =~ /\A\w+\z/ };

	my @keys;
	if ( exists( $entry->{key} ) ) {
		die("a part has both key and keys\n")                   if exists( $entry->{keys} );
		die("a part has a key not of letters, digits, and _\n") if !$name_ok->( $entry->{key} );
		@keys = ( $entry->{key} );
	} else {
		my $keys    = $entry->{keys};
		my $keys_ok = ref($keys) eq 'ARRAY' && @{$keys} && !grep { !$name_ok->($_) } @{$keys};
		die("a part has neither a key nor keys, an array ref of names of letters, digits, and _\n") if !$keys_ok;
		@keys = @{$keys};
	}

	my $label   = 'part ' . join( ', ', @keys );
	my @unknown = System::InvAndConf::Util::unknown_keys( $entry, $label, qw(key keys module method oslvm) );
	die( $unknown[0] . "\n" ) if defined( $unknown[0] );
	die( $label . " has no module\n" )
		if !defined( $entry->{module} ) || ref( $entry->{module} ) || $entry->{module} !~ /\A\w+(?:::\w+)*\z/;
	die( $label . " has a method not of letters, digits, and _\n" )
		if exists( $entry->{method} ) && !$name_ok->( $entry->{method} );
	die( $label . " has an oslvm that is not a code ref\n" )
		if defined( $entry->{oslvm} ) && ref( $entry->{oslvm} ) ne 'CODE';

	return {
		key    => $entry->{key},
		keys   => \@keys,
		module => $entry->{module},
		method => $entry->{method} // 'collect',
		oslvm  => $entry->{oslvm},
	};
} ## end sub part_entry

=head2 declaration

Loads an area's entry point and returns what it declares, see
L<System::InvAndConf/Extending>, as a hash ref of...

- area :: Its C<%AREA>.

- sections :: Its C<%SECTIONS>.

- parts :: Its C<@PARTS>, the entries as given, see L</part_entry>.

- late_parts :: Its C<@LATE_PARTS>, likewise.

- system :: Its C<%SYSTEM>, see L<System::InvAndConf/System row>.

Each is a ref to the area's own variable, not a copy, so must not be
changed, and is empty if the area does not declare it. Nothing in them
is checked, as L<System::InvAndConf/register_area> does that. Dies if
the module does not load.

    my $declared = System::InvAndConf::Area::declaration('System::InvAndConf::Motd');
    # { area => { configs => [...] }, sections => { motd_message => {...} },
    #   parts => [ { key => 'message', ... } ], late_parts => [], system => {} }

=cut

sub declaration {
	my ($module) = @_;

	System::InvAndConf::Util::load_module($module);
	# by name, as each is a variable of the area's own package
	no strict 'refs';
	return {
		area       => \%{ $module . '::AREA' },
		sections   => \%{ $module . '::SECTIONS' },
		parts      => \@{ $module . '::PARTS' },
		late_parts => \@{ $module . '::LATE_PARTS' },
		system     => \%{ $module . '::SYSTEM' },
	};
} ## end sub declaration

=head2 area_key

Returns an area's key, given the module of its entry point: the last
part of its name, lower cased. It is the area's key in the report and
the start of its paths. Whether it can be an area's is checked by
L<System::InvAndConf/register_area>.

    System::InvAndConf::Area::area_key('System::InvAndConf::Poudriere');    # 'poudriere'

=cut

sub area_key {
	my ($module) = @_;

	return lc( ( split( /::/, $module ) )[-1] );
}

=head2 collect_parts

Collects the parts of an area that are wanted, in the order given, into
C<< collected->{AREA} >>, and returns that hash ref.

Each part's module has its method called as a class method, with the
area's options, those of the part on top, and C<collected>, the report
so far, so a part can use what one before it found, such as
C<< collected->{storage}{controllers} >>.

A part that dies or returns undef is left out of the tree and its path
put in C<< collected->{skipped} >>, and if it died, the error in
C<< collected->{errors} >> by its path.

A part that was collected, but has something wrong to say of what it
read, such as a line of a config it could not make sense of, puts it in
C<< collected->{warnings} >> by its path, itself.

Takes the area's key, its parts, and then its options...

- area :: The area's key, such as C<storage>.

- parts :: Array ref of the parts, each a hash ref as L</part_entry>
takes. Dies if one is not.

The options...

- want :: Array ref of paths to collect, see L</wanted>. Default :: all

- skip :: Array ref of paths not to collect, even if wanted, see
L</skipped>. A part left out is not in the tree, nor in C<skipped> of
the report, as it was not tried. Also given to every part.
Default :: none

- collected :: The report to put it in. Default :: a new one

- PART :: A hash ref of options for only that part, such as
C<< zfs => { ignore => ['zroot/iocage/**'] } >> for storage. Left out of
what the other parts are given. A value that is not a hash ref is an
option for every part.

- Anything else :: Given to every part, such as C<os> and C<family>.

    my $storage = System::InvAndConf::Area::collect_parts(
        'storage', \@PARTS,
        os  => 'freebsd',
        zfs => { ignore => ['zroot/iocage/**'] },
    );
    # { block_devices => [ ... ], raid => { ... }, zfs => { ... }, ... }

=cut

sub collect_parts {
	my ( $area, $parts, %opts ) = @_;

	my $report = $opts{collected} // { skipped => [], errors => {} };
	$report->{skipped} //= [];
	$report->{errors}  //= {};
	$report->{$area}   //= {};
	my $tree = $report->{$area};

	# all checked first, so a bad entry collects nothing
	my @entries = map { part_entry($_) } @{$parts};

	my %shared = %opts;
	delete( @shared{qw(want collected)} );
	foreach my $entry (@entries) {
		my $key = $entry->{key};
		next                    if !defined($key);
		delete( $shared{$key} ) if ref( $shared{$key} ) eq 'HASH';
	}

	foreach my $entry (@entries) {
		my $key = $entry->{key};
		# the keys it is collected for, those of several that are left out
		# not being put in the tree
		my @keys = grep { !skipped( $opts{skip}, $area . '.' . $_ ) } @{ $entry->{keys} };
		next if !grep { wanted( $opts{want}, $area . '.' . $_ ) } @keys;

		my $part_opts = {};
		if ( defined($key) && ref( $opts{$key} ) eq 'HASH' ) {
			$part_opts = $opts{$key};
		}
		my ( $module, $method ) = @{$entry}{qw(module method)};
		my $data = eval {
			System::InvAndConf::Util::load_module($module);
			$module->$method( %shared, %{$part_opts}, collected => $report );
		};

		if ( !defined($data) ) {
			my $error = $EVAL_ERROR;
			$error =~ s/\n+\z//;
			foreach my $skipped_key (@keys) {
				my $path = $area . '.' . $skipped_key;
				push( @{ $report->{skipped} }, $path );
				$report->{errors}{$path} = $error if $error ne '';
			}
			next;
		} ## end if ( !defined($data) )

		if ( defined($key) ) {
			$tree->{$key} = $data;
		} else {
			foreach my $spread_key (@keys) {
				$tree->{$spread_key} = $data->{$spread_key};
			}
		}
	} ## end foreach my $entry (@entries)

	return $tree;
} ## end sub collect_parts

=head2 read_sources

Reads the rows of a part from several sources, each on its own, so one
failing is listed as not read rather than losing the rest. For a
section with C<partial>, see L<System::InvAndConf/Sections>.

- key :: The part's key, such as C<pools>.

- sources :: Array ref of array refs, each of...

=over 4

- name :: The source's name, the value its rows have for the field
C<partial> goes by, such as C<lvm>.

- code :: Code ref returning an array ref of its rows, empty if it has
none, such as when its tool is not installed, or dying if they can not
be read.

=back

Returns a hash ref of...

- KEY :: The rows of the sources read.

- KEY_unread :: Array ref of the sources that died or returned undef,
in the order given.

- KEY_unread_errors :: Hash ref of those sources to why.

    System::InvAndConf::Area::read_sources( 'pools',
        [ [ zfs => sub { zfs_pools() } ], [ lvm => sub { die("vgs failed\n") } ] ] );
    # { pools => [ { kind => 'zfs', ... } ], pools_unread => ['lvm'], pools_unread_errors => { lvm => 'vgs failed' } }

=cut


sub read_sources {
	my ( $key, $sources ) = @_;

	my %read = ( $key => [], $key . '_unread' => [], $key . '_unread_errors' => {} );
	foreach my $source ( @{$sources} ) {
		my ( $name, $reader ) = @{$source};
		my $rows = eval { $reader->() };
		if ( ref($rows) ne 'ARRAY' ) {
			my $why = $EVAL_ERROR || 'gave nothing';
			$why =~ s/\s+\z//;
			push( @{ $read{ $key . '_unread' } }, $name );
			$read{ $key . '_unread_errors' }{$name} = $why;
			next;
		}
		push( @{ $read{$key} }, @{$rows} );
	} ## end foreach my $source ( @{$sources} )

	return \%read;
} ## end sub read_sources

1;
