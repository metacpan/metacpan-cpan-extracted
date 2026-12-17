package System::InvAndConf::Storage::Config::ZFS;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                        qw(-no_match_vars);
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Storage::Inventory::ZFS    qw();
use System::InvAndConf::Steps                      qw();
use System::InvAndConf::Storage::Inventory::Mounts qw();

=head1 NAME

System::InvAndConf::Storage::Config::ZFS - creating, setting up, and destroying ZFS datasets

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What a dataset may be wanted as.
our %STATES = (
	present => 1,
	absent  => 1,
);
our %TYPES = (
	filesystem => 1,
	volume     => 1,
);

# The keys a dataset may have.
our %KEYS = (
	state      => 1,
	type       => 1,
	properties => 1,
	inherit    => 1,
);

# Mount points a dataset holding is never destroyed, along with any
# under them a dataset below it holds.
our @PROTECT = qw(/ /boot /home /usr /var);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Config::ZFS;

    my @errors = System::InvAndConf::Storage::Config::ZFS->check_config($config);
    my $plan   = System::InvAndConf::Storage::Config::ZFS->plan(
        config => {
            datasets => {
                'zroot/srv'      => { properties => { compression => 'zstd', atime => 'off' } },
                'zroot/srv/pg'   => { properties => { recordsize => '16K', mountpoint => '/var/db/postgres' } },
                'zroot/vm/web01' => { type => 'volume', properties => { volsize => '40G' } },
                'zroot/srv/old'  => { state => 'absent' },
            },
            allow_remove => 1,
        },
    );
    my $result = System::InvAndConf::Storage::Config::ZFS->apply($plan);

=head1 DESCRIPTION

Sets ZFS datasets up as a config says, in two steps, so what will be
done can be looked at first:

- L</plan> :: Works out the steps from what is there now. Nothing is
changed.

- L</apply> :: Does them.

Datasets only, never pools. Datasets not named are left alone, as are
properties not named. Planning needs ZFS loaded. Doing anything else
also needs root and each dataset's pool imported.

=head2 Config

A hash ref with C<datasets>, dataset names to hash refs of...

- state :: C<present> or C<absent>, destroyed with C<allow_remove>.
Default :: present

- type :: C<filesystem> or C<volume>, which needs C<volsize> when made.
Default :: filesystem

- properties :: Names to values, set where they differ. Sizes may be
given as C<16K> and the like.

- inherit :: Array of properties put back to inherited, via C<zfs
inherit>, where they are set on the dataset.

Encryption properties, C<encryption>, C<keyformat>, C<keylocation>, and
C<pbkdf2iters>, are not taken yet.

The config may also have...

- force :: Do what is otherwise refused, see L</Refused>.

- allow_remove :: Destroy datasets wanted absent.

=head2 Order

Datasets missing are made, parents first, via C<zfs create -p>, any
parents not named getting the defaults. Then properties differing are
set, then those to inherit put back, then datasets wanted absent
destroyed, deepest first.

Changing C<mountpoint> remounts the dataset, which fails that step if it
is busy.

=head2 Refused

These are skipped and fail the plan...

- A dataset whose pool is not imported.

- An existing dataset of the other type.

- Changing a property that can only be set when the dataset is made,
C<casesensitivity>, C<normalization>, C<utf8only>, or C<volblocksize>.

- Shrinking C<volsize>, unless C<force>.

- Destroying a dataset with children or snapshots, unless C<force>,
when it is destroyed with C<-r>. Clones are never destroyed, so one
with them fails that step.

- Destroying, whatever C<force> says, a pool's root dataset, a boot
environment, one under C<*/ROOT>, or one holding, or with a dataset
under it holding, a mount point in C<@PROTECT> or the paths given as
C<protect>.

Destroying without C<allow_remove> is skipped without failing.

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Storage::Config::ZFS->check_config( { datasets => { 'zroot/srv' => { type => 'snapshot' } } } );

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $config, undef, qw(datasets force allow_remove) ) );
	push( @errors, System::InvAndConf::Util::flag_errors( $config, qw(force allow_remove) ) );
	my $datasets = $config->{datasets} // {};
	if ( ref($datasets) ne 'HASH' ) {
		push( @errors, 'datasets is not a hash of names to hashes' );
		return @errors;
	}
	foreach my $name ( sort( keys( %{$datasets} ) ) ) {
		my $entry = $datasets->{$name};
		if ( !System::InvAndConf::Storage::Inventory::ZFS::valid_name($name) ) {
			push( @errors, 'dataset name "' . $name . '" is not valid' );
			next;
		}
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, 'dataset ' . $name . ' is not a hash' );
			next;
		}
		push( @errors, System::InvAndConf::Util::unknown_keys( $entry, 'dataset ' . $name, sort( keys(%KEYS) ) ) );
		my $state = $entry->{state} // 'present';
		if ( ref($state) || !$STATES{$state} ) {
			push( @errors, 'state of dataset ' . $name . ' "' . $state . '" is not absent or present' );
			next;
		}
		if ( $state eq 'absent' ) {
			foreach my $key (qw(type properties inherit)) {
				next if !defined( $entry->{$key} );
				push( @errors, $key . ' of dataset ' . $name . ' is only for present' );
			}
			next;
		}
		if ( defined( $entry->{type} ) && ( ref( $entry->{type} ) || !$TYPES{ $entry->{type} } ) ) {
			push( @errors, 'type of dataset ' . $name . ' must be filesystem or volume' );
		}
		my $properties = $entry->{properties} // {};
		if ( ref($properties) ne 'HASH' ) {
			push( @errors, 'properties of dataset ' . $name . ' is not a hash' );
			$properties = {};
		}
		foreach my $property ( sort( keys( %{$properties} ) ) ) {
			if ( !System::InvAndConf::Storage::Inventory::ZFS::valid_property($property) ) {
				push( @errors, 'property name "' . $property . '" of dataset ' . $name . ' is not valid' );
			} elsif ( $System::InvAndConf::Storage::Inventory::ZFS::LATER{$property} ) {
				push( @errors,
					$property . ' of dataset ' . $name . ' is not taken, as encrypted datasets are not yet' );
			} elsif ( !System::InvAndConf::Storage::Inventory::ZFS::valid_value( $properties->{$property} ) ) {
				push( @errors, 'value of ' . $property . ' of dataset ' . $name . ' is not valid' );
			} elsif ( $System::InvAndConf::Storage::Inventory::ZFS::SIZE_PROPERTIES{$property}
				&& !defined( System::InvAndConf::Storage::Inventory::ZFS::size_bytes( $properties->{$property} ) ) )
			{
				push( @errors, $property . ' of dataset ' . $name . ' is not a size' );
			}
		} ## end foreach my $property ( sort( keys( %{$properties...})))
		if ( defined( $properties->{volsize} ) && ( $entry->{type} // 'filesystem' ) ne 'volume' ) {
			push( @errors, 'volsize of dataset ' . $name . ' is only for volumes' );
		}
		my $inherit = $entry->{inherit} // [];
		if ( ref($inherit) ne 'ARRAY' ) {
			push( @errors, 'inherit of dataset ' . $name . ' is not an array of property names' );
			next;
		}
		foreach my $property ( @{$inherit} ) {
			if ( !System::InvAndConf::Storage::Inventory::ZFS::valid_property($property) ) {
				push( @errors, 'inherit of dataset ' . $name . ' has a property name that is not valid' );
			} elsif ( exists( $properties->{$property} ) ) {
				push( @errors, $property . ' of dataset ' . $name . ' is both set and inherited' );
			}
		}
	} ## end foreach my $name ( sort( keys( %{$datasets} ) ))

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Takes C<config> and C<os>. Returns a hash
ref of...

- root :: True if running as root.

- zfs :: From L<System::InvAndConf::Storage::Inventory::ZFS/collect>,
with every property of the datasets named.

- all :: Every dataset's type and mount point.

- mounted :: The names of mounted ZFS datasets to array refs of where,
from the mount table, as a C<legacy> one is mounted through fstab.
Undef if that could not be read.

- dependents :: The names of those wanted absent to the names of their
children and snapshots.


    my $facts = System::InvAndConf::Storage::Config::ZFS->facts( config => $config );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $datasets = {};
	if ( ref( $opts{config} ) eq 'HASH' && ref( $opts{config}{datasets} ) eq 'HASH' ) {
		$datasets = $opts{config}{datasets};
	}
	my $zfs
		= System::InvAndConf::Storage::Inventory::ZFS->collect( names => [ keys( %{$datasets} ) ], os => $opts{os} );

	my %facts = (
		root       => 0,
		zfs        => $zfs,
		all        => {},
		mounted    => undef,
		dependents => {},
	);
	# Changes need root.
	if ( $EUID == 0 ) {
		$facts{root} = 1;
	}
	return \%facts if !$zfs->{loaded};

	my $list = System::InvAndConf::Util::run_command( 'zfs', 'list', '-H', '-p', '-o', 'name,type,mountpoint', '-t',
		'filesystem,volume' );
	die("zfs list failed\n") if !defined($list);
	$facts{all} = System::InvAndConf::Storage::Inventory::ZFS::parse_list($list);
	my $mount_table = System::InvAndConf::Storage::Inventory::Mounts->backend( os => $opts{os} )->mounted;
	if ( defined($mount_table) ) {
		$facts{mounted} = {};
		foreach my $mount ( grep { $_->{fstype} eq 'zfs' } @{$mount_table} ) {
			push( @{ $facts{mounted}{ $mount->{source} } }, $mount->{mountpoint} );
		}
	}
	foreach my $name ( keys( %{$datasets} ) ) {
		# only those wanted absent that are there
		my $wanted = $datasets->{$name}{state} // 'present';
		next if $wanted ne 'absent';
		next if !defined( $zfs->{datasets}{$name} );
		$facts{dependents}{$name} = System::InvAndConf::Storage::Inventory::ZFS::dependents($name);
	}

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to set the datasets up as a config says. Nothing is
changed. Dies saying why if it can not be done at all, such as a config
that is not valid or ZFS not loaded.

- config :: See L</Config>. Required.

- protect :: Array ref of more paths whose datasets are never
destroyed, such as the agent's own dir.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<dataset> or C<property>.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<name> is C<create>, C<set>, C<inherit>, or C<destroy>. A C<create> of
a filesystem that will be mounted has C<mountpoint>, its own or the one
it inherits, for later units such as
L<System::InvAndConf::Shares::Config>.

- not_run :: For a dry run, the steps.


    my $plan = System::InvAndConf::Storage::Config::ZFS->plan( config => { datasets => { 'zroot/srv' => {} } } );

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'ZFS', %opts );
	die("ZFS is not loaded\n") if !$facts->{zfs}{loaded};
	my $datasets = $opts{config}{datasets} // {};
	my %pools;
	foreach my $pool_name ( @{ $facts->{zfs}{pools} } ) {
		$pools{$pool_name} = 1;
	}
	my %have = %{ $facts->{zfs}{datasets} };
	my @create;
	my @set;
	my @inherit;
	my @destroy;

	foreach my $name ( sort _by_depth keys( %{$datasets} ) ) {
		my $entry      = $datasets->{$name};
		my @name_parts = split( /\//, $name );
		my $pool       = $name_parts[0];
		if ( !$pools{$pool} ) {
			System::InvAndConf::Steps::skip( $plan, 'dataset', $name, 'pool ' . $pool . ' is not imported', 1 );
			next;
		}
		my $current_dataset = $have{$name};

		my $wanted = $entry->{state} // 'present';
		if ( $wanted eq 'absent' ) {
			next if !defined($current_dataset);
			if ( !$opts{config}{allow_remove} ) {
				System::InvAndConf::Steps::skip( $plan, 'dataset', $name, 'wanted absent, but removing is not allowed',
					0 );
				next;
			}
			my $why
				= _never_destroy( $name, $facts->{all}, $facts->{mounted}, [ @PROTECT, @{ $opts{protect} // [] } ] );
			if ( defined($why) ) {
				System::InvAndConf::Steps::skip( $plan, 'dataset', $name, $why, 1 );
				next;
			}
			my $dependents = $facts->{dependents}{$name};
			if ( !defined($dependents) ) {
				System::InvAndConf::Steps::skip( $plan, 'dataset', $name,
					'its children and snapshots could not be listed', 1 );
				next;
			}
			my @flags;
			if ( defined( $dependents->[0] ) ) {
				if ( !$opts{config}{force} ) {
					System::InvAndConf::Steps::skip(
						$plan,
						'dataset',
						$name,
						'has children or snapshots, '
							. join( ', ', @{$dependents} )
							. ', so is only destroyed with force',
						1
					);
					next;
				} ## end if ( !$opts{config}{force} )
				@flags = ('-r');
			} ## end if ( defined( $dependents->[0] ) )
			my $destroy_step = _zfs_step(
				name    => 'destroy',
				item    => $name,
				summary => 'destroy ' . $name,
				command => [ 'destroy', @flags, $name ],
			);
			unshift( @destroy, $destroy_step );
			next;
		} ## end if ( $wanted eq 'absent' )

		my $type       = $entry->{type}       // 'filesystem';
		my $properties = $entry->{properties} // {};
		if ( !defined($current_dataset) ) {
			my @options;
			foreach my $property ( sort( keys( %{$properties} ) ) ) {
				next if $property eq 'volsize';
				push( @options, '-o', $property . '=' . $properties->{$property} );
			}
			if ( $type eq 'volume' ) {
				if ( !defined( $properties->{volsize} ) ) {
					System::InvAndConf::Steps::skip( $plan, 'dataset', $name, 'a new volume needs a volsize', 1 );
					next;
				}
				unshift( @options, '-V', $properties->{volsize} );
			}
			my $create_step = _zfs_step(
				name    => 'create',
				item    => $name,
				summary => 'create ' . $name,
				command => [ 'create', '-p', @options, $name ],
			);
			# Its nearest ancestor made in this plan, created first by depth, is
			# needed, else -p would make that ancestor without its properties,
			# a create only one such as casesensitivity, if its own create failed.
			my ($ancestor) = grep { index( $name, $_->{item} . '/' ) == 0 } reverse(@create);
			$create_step->{needs} = $ancestor->{item} if defined($ancestor);
			# Where it will be mounted, for later units such as shares: its own
			# mountpoint, else the nearest ancestor's, made here or there now,
			# with the rest of its name, as ZFS inherits it.
			my $mountpoint = $properties->{mountpoint};
			if ( !defined($mountpoint) && $type eq 'filesystem' ) {
				my @parts = split( m{/}, $name );
				my @below;
				while ( @parts > 1 ) {
					unshift( @below, pop(@parts) );
					my $above = join( '/', @parts );
					my ($made) = grep { $_->{item} eq $above } @create;
					my $above_mountpoint
						= defined($made) ? $made->{mountpoint} : ( $facts->{all}{$above} // {} )->{mountpoint};
					next if !defined($above_mountpoint) && !defined($made) && !defined( $facts->{all}{$above} );
					if ( defined($above_mountpoint) && $above_mountpoint =~ m{\A/} ) {
						$mountpoint = ( $above_mountpoint eq '/' ? '' : $above_mountpoint ) . '/' . join( '/', @below );
					}
					last;
				} ## end while ( @parts > 1 )
			} ## end if ( !defined($mountpoint) && $type eq 'filesystem')
			$create_step->{mountpoint} = $mountpoint if defined($mountpoint) && $mountpoint =~ m{\A/};
			push( @create, $create_step );
			next;
		} ## end if ( !defined($current_dataset) )

		if ( $current_dataset->{type} ne $type ) {
			System::InvAndConf::Steps::skip( $plan, 'dataset', $name,
				'is a ' . $current_dataset->{type} . ', not a ' . $type, 1 );
			next;
		}
		foreach my $property ( sort( keys( %{$properties} ) ) ) {
			my $want = $properties->{$property};
			my $have = $current_dataset->{properties}{$property};
			next if System::InvAndConf::Storage::Inventory::ZFS::same_value( $property, $have, $want );
			if ( $System::InvAndConf::Storage::Inventory::ZFS::CREATE_ONLY{$property} ) {
				System::InvAndConf::Steps::skip(
					$plan, 'property',
					$name . ' ' . $property,
					'is ' . ( $have // 'unset' ) . ', and can only be set when the dataset is made', 1
				);
				next;
			}
			if ( $property eq 'volsize' && !$opts{config}{force} ) {
				my $have_bytes = System::InvAndConf::Storage::Inventory::ZFS::size_bytes($have);
				my $want_bytes = System::InvAndConf::Storage::Inventory::ZFS::size_bytes($want);
				if ( defined($have_bytes) && defined($want_bytes) && $want_bytes < $have_bytes ) {
					System::InvAndConf::Steps::skip(
						$plan, 'property',
						$name . ' volsize',
						'shrinking a volume needs force', 1
					);
					next;
				}
			} ## end if ( $property eq 'volsize' && !$opts{config...})
			my $set_step = _zfs_step(
				name    => 'set',
				item    => $name,
				summary => 'set ' . $property . ' of ' . $name . ' to ' . $want,
				command => [ 'set', $property . '=' . $want, $name ],
			);
			push( @set, $set_step );
		} ## end foreach my $property ( sort( keys( %{$properties...})))
		foreach my $property ( @{ $entry->{inherit} // [] } ) {
			# only those set on the dataset itself need inheriting
			my $source = $current_dataset->{sources}{$property} // '';
			next if !$System::InvAndConf::Storage::Inventory::ZFS::OWN_SOURCES{$source};
			my $inherit_step = _zfs_step(
				name    => 'inherit',
				item    => $name,
				summary => 'inherit ' . $property . ' of ' . $name,
				command => [ 'inherit', $property, $name ],
			);
			push( @inherit, $inherit_step );
		} ## end foreach my $property ( @{ $entry->{inherit} // ...})
	} ## end foreach my $name ( sort _by_depth keys( %{$datasets...}))

	foreach my $planned_step ( @create, @set, @inherit, @destroy ) {
		# a dataset is its own, a failure stopping only its later steps
		$planned_step->{group} //= $planned_step->{item};
	}
	System::InvAndConf::Steps::add_steps( $plan, @create, @set, @inherit, @destroy );

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. Each dataset is a group, so a
failure stops only the rest of its own.

    my $result = System::InvAndConf::Storage::Config::ZFS->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

# _depth
#
# Returns how deep a dataset is, how many parts it has below its pool.
#
# Args...
#   - name :: The dataset.
#
# Returns the number.
#
# Example...
#   _depth('zroot/srv/pg');    # 2
sub _depth {
	my ($name) = @_;

	my @parts = split( /\//, $name );

	return scalar(@parts) - 1;
}

# _by_depth
#
# Sort sub, used as `sort _by_depth LIST`, ordering datasets parents
# first, by _depth, then by name, so a parent is made before its
# children.
#
# Args...
#   None. Compares the package's $a and $b, dataset names, as sort sets.
#
# Returns...
#   -1, 0, or 1, as sort wants.
#
# Example...
#   my @ordered = sort _by_depth ( 'zroot/srv/pg', 'zroot/srv' );    # ( 'zroot/srv', 'zroot/srv/pg' )
sub _by_depth {
	my $depth_order = _depth($a) <=> _depth($b);
	return $depth_order if $depth_order != 0;

	return $a cmp $b;
}

# _zfs_step
#
# Builds a zfs command step for plan.
#
# Args...
#   - name :: The step name, such as 'create', 'set', 'inherit', or 'destroy'.
#   - item :: The dataset it is for.
#   - summary :: What it does, said plainly.
#   - command :: Array ref of the zfs arguments, without 'zfs' itself.
#
# Returns...
#   A hash ref of name, kind 'command', item, summary, and command, the
#   array ref of the full command.
#
# Example...
#   my $step = _zfs_step( name => 'destroy', item => 'zroot/old', summary => 'destroy zroot/old', command => [ 'destroy', 'zroot/old' ] );
#   # { name => 'destroy', kind => 'command', item => 'zroot/old', summary => 'destroy zroot/old', command => [ 'zfs', 'destroy', 'zroot/old' ] }
sub _zfs_step {
	my (%args) = @_;

	return {
		name    => $args{name},
		kind    => 'command',
		item    => $args{item},
		summary => $args{summary},
		command => [ 'zfs', @{ $args{command} } ],
	};
} ## end sub _zfs_step

# _never_destroy
#
# Says why a dataset may never be destroyed, if so.
#
# Args...
#   - name :: The dataset.
#   - all :: Hash ref of every dataset's name to a hash ref with
#     mountpoint, from System::InvAndConf::Storage::Inventory::ZFS::parse_list.
#   - mounted :: Hash ref of mounted datasets to array refs of where, from
#     the mount table, for those with a legacy or none mountpoint, or
#     undef if not known, which refuses any such dataset.
#   - protect :: Array ref of protected paths.
#
# Returns why, or undef if it may be.
#
# Example...
#   _never_destroy( 'zroot', $all, {}, ['/'] );    # 'it is the root dataset of its pool'
sub _never_destroy {
	my ( $name, $all, $mounted, $protect ) = @_;

	return 'it is the root dataset of its pool'     if $name !~ /\//;
	return 'it is a boot environment, or under one' if $name =~ m{/ROOT(?:/|\z)};
	foreach my $dataset ( sort( keys( %{$all} ) ) ) {
		# only the dataset and those under it
		my $is_it_or_under = 0;
		if ( $dataset eq $name || index( $dataset, $name . '/' ) == 0 ) {
			$is_it_or_under = 1;
		}
		next if !$is_it_or_under;
		my $mountpoint = $all->{$dataset}{mountpoint} // '';
		my @mountpoints;
		if ( $mountpoint =~ m{\A/} ) {
			push( @mountpoints, $mountpoint );
		} elsif ( $mountpoint eq 'legacy' || $mountpoint eq 'none' ) {
			# mounted through fstab or by hand, so only the mount table tells
			return $dataset . ' is ' . $mountpoint . ', and what is mounted could not be read'
				if !defined($mounted);
			push( @mountpoints, @{ $mounted->{$dataset} // [] } );
		}
		foreach my $where (@mountpoints) {
			foreach my $path ( @{$protect} ) {
				my $holds = $dataset . ' holds ' . $path . ', so is never destroyed';
				# / holds every path
				return $holds if $where eq '/';
				return $holds if $path eq $where;
				return $holds if index( $path, $where . '/' ) == 0;
			}
		}
	} ## end foreach my $dataset ( sort( keys( %{$all} ) ) )

	return undef;
} ## end sub _never_destroy

1;
