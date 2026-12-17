package Monitoring::Sneck::DangerNoodle::Sections;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use Digest::SHA qw(sha256_hex);
use JSON;
use Monitoring::Sneck::DangerNoodle::Inventory       ();
use Monitoring::Sneck::DangerNoodle::InventoryTables ();
use System::InvAndConf                               ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Sections - the tables of the inventory sections of the System::InvAndConf areas installed

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Sections;

    # on migrate, a table for each section installed, kept in line
    Monitoring::Sneck::DangerNoodle::Sections::sync( $schema, $config );

    # in every process, before reading or writing inventory
    Monitoring::Sneck::DangerNoodle::Sections::refresh($schema);

=head1 DESCRIPTION

DangerNoodle has no inventory types of its own. Every section comes from
a System::InvAndConf area installed on the server, those of
System-InvAndConf itself and of any other distro alike, see
L<System::InvAndConf/Sections>, plus the agent's own state, see
L<Monitoring::Sneck::DangerNoodle::AgentSections>. Each section with
C<fields> gets a table, C<invarea_SECTION>, with a column per field, and
a history table, C<invarea_SECTION_history>, see
L<Monitoring::Sneck::DangerNoodle::InventoryTables>. A section of a area
from another distro also gets C<extra> for fields its area does not
know. A section without C<fields> keeps its rows in
C<inventory_area_rows>.

L</sync>, run by L<Monitoring::Sneck::DangerNoodle/migrate>, so on
C<dangernoodle migrate> and daemon start, makes the table of each
section installed without one, moving its rows from
C<inventory_area_rows> if it had any, and brings each whose area changed
in line, see L</update_steps>. Sections whose area is no longer
installed keep their tables until dropped by C<inventory tables --drop>.

Each section with a table has a row in C<inventory_tables> holding its
definition as resolved when made or last updated, C<inventory_history>
from the config laid over its C<history>. Every process builds
C<%TYPES> in L<Monitoring::Sneck::DangerNoodle::Inventory> and the
result classes from those rows, see L</refresh>, its key sub coming from
the area installed, so all agree on what has a table.

=head1 CONCURRENCY

One advisory lock, C<$LOCK_KEY>, covers every section. Storing a report
takes it shared at the start of its transaction, before reading any
inventory row, then refreshes, so it sees what a change committed.
Changes take it exclusive, with a C<lock_timeout>, for moving or
rewriting rows, so a report never reads half moved rows or writes by a
old definition.

=cut

# The advisory lock key covering every section, see CONCURRENCY.
our $LOCK_KEY = 1_145_979_218;

# What refresh has built in this process, section to definition_sha256.
my %BUILT;

# The sections installed, as installed gives them, read once a process.
our $INSTALLED;

=head1 FUNCTIONS

=head2 stored_definition

Returns the definition kept for a section, from its definition as
installed, see L</installed>, with the history settings of the config
laid over its own. C<key> is kept as given, with C<key_lc>, see
L<System::InvAndConf/Sections>. Dies if it has no C<fields>.

- name :: The section, such as C<cpus>.

- definition :: Its definition as installed.

- history_settings :: The C<inventory_history> of the config, as parsed
by L<Monitoring::Sneck::DangerNoodle::Inventory/parse_history_config>.

    my $stored = stored_definition( 'poudriere_jails', $installed->{poudriere_jails}{definition}, $config->{inventory_history} );
    # { section => 'poudriere_jails', area => 'poudriere', under_areas => 1, key => ['name'], fields => { ... }, ... }

=cut

sub stored_definition {
	my ( $name, $definition, $history_settings ) = @_;

	die( 'section ' . $name . ' has no fields, so can not have a table of its own' . "\n" )
		if !defined( $definition->{fields} );
	my ( %fields, %was );
	foreach my $field ( keys( %{ $definition->{fields} } ) ) {
		my $spec = $definition->{fields}{$field};
		$fields{$field} = ref($spec) eq 'HASH' ? $spec->{type} : $spec;
		$was{$field}    = $spec->{was} if ref($spec) eq 'HASH' && defined( $spec->{was} );
	}

	return {
		section     => $name,
		area        => $definition->{area},
		under_areas => $definition->{under_areas} ? 1  : 0,
		key         => $definition->{single}      ? [] : $definition->{key},
		key_lc      => $definition->{key_lc}      ? 1  : 0,
		single      => $definition->{single}      ? 1  : 0,
		max         => $definition->{max},
		oslvm       => $definition->{oslvm} ? { %{ $definition->{oslvm} } } : undef,
		find        => [ @{ $definition->{find}     // [] } ],
		volatile    => [ @{ $definition->{volatile} // [] } ],
		fields      => \%fields,
		was         => \%was,
		history     => Monitoring::Sneck::DangerNoodle::Inventory::merge_history(
			$definition->{history}, ( $history_settings // {} )->{$name}
		),
	};
} ## end sub stored_definition

=head2 definition_sha256

Returns the SHA-256 of a stored definition as canonical JSON, which
tells when processes must rebuild, see L</refresh>.

    my $sha256 = definition_sha256($stored);

=cut

sub definition_sha256 {
	my ($stored) = @_;

	return sha256_hex( JSON->new->canonical(1)->utf8->encode($stored) );
}

=head2 type_definition

Returns the C<%TYPES> entry of a section from its stored definition, see
L<Monitoring::Sneck::DangerNoodle::Inventory/type_definition>, its key
sub taken from the area installed, or one dying if that is no longer
installed, and its result class names ending in the start of the
definition's hash, so a changed definition gets new classes.

    my $definition = type_definition($stored);

=cut

sub type_definition {
	my ($stored) = @_;

	return Monitoring::Sneck::DangerNoodle::Inventory::type_definition( $stored->{section},
		_section_of_stored($stored) );
}

# _section_of_stored
#
# Turns a stored definition back into a section's definition as
# System::InvAndConf gives it, for type_definition and load_types: its key
# sub taken from the area installed, or one dying if that is no longer
# installed, as are its index, transient, path, and partial, renamed fields as hashes of
# type and was, and class_suffix,
# the start of the definition's hash, so a changed definition gets new
# result classes.
#
# Args...
#   - stored :: The stored definition, see stored_definition.
#
# Returns the definition as a hash ref.
#
# Example...
#   _section_of_stored($row->definition);    # { fields => { ... }, key => sub { ... }, class_suffix => '01ab23cd45ef', ... }
sub _section_of_stored {
	my ($stored) = @_;

	my $name       = $stored->{section};
	my $here       = ( installed()->{$name} // {} )->{definition} // {};
	my %definition = (
		%{$stored},
		class_suffix => substr( definition_sha256($stored), 0, 12 ),
		# not kept, as they change no table, only what is made with it
		index     => $here->{index},
		transient => $here->{transient},
		path      => $here->{path},
		partial   => $here->{partial},
	);
	# One kept before keys were data has sub for its key, and is keyed as
	# the area installed says, until update gives it its fields.
	if ( ( $stored->{key} // '' ) eq 'sub' ) {
		$definition{key} = $here->{key}
			// sub { die( 'the area of section ' . $name . ' is not installed, so its rows can not be keyed' . "\n" ) };
		$definition{key_lc} = $here->{key_lc};
	} elsif ( $stored->{single} ) {
		delete( $definition{key} );
	}
	my %was = %{ $stored->{was} // {} };
	$definition{fields} = {
		map { $_ => ( $was{$_} ? { type => $stored->{fields}{$_}, was => $was{$_} } : $stored->{fields}{$_} ) }
			keys( %{ $stored->{fields} } )
	};

	return \%definition;
} ## end sub _section_of_stored

=head2 refresh

Brings this process in line with C<inventory_tables>: C<%TYPES> is built
again from it and a section made or changed since gets its result
classes registered with the schema, one dropped losing them. Only the
sections and hashes are read unless something changed, so it is cheap
to call before each report or request. Returns 1 if anything changed,
else 0.

    Monitoring::Sneck::DangerNoodle::Sections::refresh($schema);

=cut

sub refresh {
	my ($schema) = @_;

	my %current = map { $_->[0] => $_->[1] } @{
		$schema->storage->dbh_do(
			sub { return $_[1]->selectall_arrayref('SELECT section, definition_sha256 FROM inventory_tables') }
		)
	};
	my @gone    = grep { !defined( $current{$_} ) } keys(%BUILT);
	my @changed = grep { ( $BUILT{$_} // '' ) ne $current{$_} } keys(%current);
	return 0 if %BUILT && !@gone && !@changed;

	foreach my $section (@gone) {
		my $source = $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$section}{source};
		delete( $BUILT{$section} );
		next if !defined($source);
		foreach my $source_name ( $source, $source . 'History' ) {
			$schema->unregister_source($source_name) if grep { $_ eq $source_name } $schema->sources;
		}
	}
	my %stored = map { $_->section => $_->definition } $schema->resultset('InventoryTable')->all;
	Monitoring::Sneck::DangerNoodle::Inventory::load_types(
		{ map { $_ => _section_of_stored( $stored{$_} ) } keys(%stored) } );
	foreach my $section (@changed) {
		Monitoring::Sneck::DangerNoodle::InventoryTables::register_type_classes( $schema,
			$Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$section} );
		$BUILT{$section} = $current{$section};
	}

	return 1;
} ## end sub refresh

=head2 installed

Returns a hash ref of every section installed here, see
L<Monitoring::Sneck::DangerNoodle::Inventory/installed_sections>, each
to a hash ref of C<definition>, C<area>, the area's key, and
C<version>, its module's C<$VERSION>, or DangerNoodle's for the agent's
own. Read once a process, as areas are only found again on a restart.

    my $installed = Monitoring::Sneck::DangerNoodle::Sections::installed();
    # { cpus => { definition => { ... }, area => 'cpu', version => '0.0.1' }, ... }

=cut

sub installed {
	return $INSTALLED if defined($INSTALLED);

	my $sections  = Monitoring::Sneck::DangerNoodle::Inventory::installed_sections();
	my %module_of = map { $_->{key} => $_->{module} } @{ System::InvAndConf->areas };
	my %installed;
	foreach my $name ( keys( %{$sections} ) ) {
		my $area = $sections->{$name}{area};
		$installed{$name} = {
			definition => $sections->{$name},
			area       => $area,
			version    => defined( $module_of{$area} )
			? $module_of{$area}->VERSION
			: $Monitoring::Sneck::DangerNoodle::VERSION,
		};
	} ## end foreach my $name ( keys( %{$sections} ) )
	$INSTALLED = \%installed;

	return $INSTALLED;
} ## end sub installed

=head2 sync

Makes the table of each section installed with C<fields> but without one,
see L</create>, and brings each whose definition changed in line, see
L</update>, a key change that can not be worked out from the columns
marking every row removed, for the next reports to add anew. Run by
L<Monitoring::Sneck::DangerNoodle/migrate>. Returns a array ref of what
was done, a line each.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref.

    my $done = sync( $schema, $config );    # [ 'made cpus, moving 0 rows', 'poudriere_jails: add field release, str' ]

=cut

sub sync {
	my ( $schema, $config ) = @_;

	my $installed = installed();
	my %created   = map { $_->section => 1 } $schema->resultset('InventoryTable')->all;
	my @done;
	foreach my $name ( sort( keys( %{$installed} ) ) ) {
		next if !defined( $installed->{$name}{definition}{fields} );
		if ( !$created{$name} ) {
			push( @done, 'made ' . $name . ', moving ' . create( $schema, $config, $name ) . ' rows' );
			next;
		}
		push( @done, map { $name . ': ' . $_->{text} } @{ update( $schema, $config, $name, { rekey_fresh => 1 } ) } );
	}
	refresh($schema);

	return \@done;
} ## end sub sync

=head2 listing

Returns a array ref of every section known, sorted, each a hash ref
of C<section>, C<area>, C<state>, and C<steps>, a array ref of the steps
C<--update> would take, see L</update_steps>, empty unless outdated...

- created :: It has a table, as its area installed here says, or its area
is not installed here.

- outdated :: It has a table, but its area installed here says otherwise.

- installed, no table :: Its area gives C<fields>, so it can have one.

- installed, no fields :: Its area gives no C<fields>, so its rows stay
in C<inventory_area_rows>.

- reported, not installed :: Agents send it, but its area is not
installed here.

C<waiting> is 1 for a section without a table that has history settings,
its own or the config's, as they only apply once it has one.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- history_settings :: The C<inventory_history> of the config, parsed.

    my $rows = listing( $schema, $config->{inventory_history} );

=cut

sub listing {
	my ( $schema, $history_settings ) = @_;

	my $installed = installed();
	my %created   = map { $_->section => $_ } $schema->resultset('InventoryTable')->all;
	my %reported;
	foreach my $source_name (qw(InventoryAreaRow InventoryAreaSection)) {
		my $rows = $schema->resultset($source_name)->search( {}, { columns => [qw(section area)], distinct => 1 } );
		while ( my $row = $rows->next ) {
			$reported{ $row->section } = $row->area;
		}
	}

	my @listing;
	my %sections = map { $_ => 1 } ( keys( %{$installed} ), keys(%created), keys(%reported) );
	foreach my $name ( sort( keys(%sections) ) ) {
		my $here = $installed->{$name};
		my %row  = ( section => $name, steps => [], waiting => 0 );
		if ( $created{$name} ) {
			$row{area}  = $created{$name}->area;
			$row{state} = 'created';
			if ( defined($here) && defined( $here->{definition}{fields} ) ) {
				my $wanted = stored_definition( $name, $here->{definition}, $history_settings );
				$row{steps} = [ map { $_->{text} } @{ update_steps( $created{$name}->definition, $wanted ) } ];
				$row{state} = 'outdated' if @{ $row{steps} };
			}
		} elsif ( defined($here) ) {
			$row{area}    = $here->{area};
			$row{state}   = defined( $here->{definition}{fields} ) ? 'installed, no table' : 'installed, no fields';
			$row{waiting} = ( %{ $here->{definition}{history} // {} } || ( $history_settings // {} )->{$name} ) ? 1 : 0;
		} else {
			$row{area}    = $reported{$name};
			$row{state}   = 'reported, not installed';
			$row{waiting} = ( $history_settings // {} )->{$name} ? 1 : 0;
		}
		push( @listing, \%row );
	} ## end foreach my $name ( sort( keys(%sections) ) )

	return \@listing;
} ## end sub listing

=head2 update_steps

Returns the steps taking a section's table from one stored definition
to another, see L</stored_definition>, as a array ref of hash refs of
C<step> and C<text>, a line saying what it does, plus...

- add, drop :: C<field>, and for add its C<type>.

- rename :: C<from> and C<field>, as C<was> in the new says.

- type :: C<field>, C<from>, and C<type>, and C<narrows>, 1 if values
that do not fit the new type become null.

- key :: C<key>, the new key fields, and C<rekey>, 1 if every one is a
column, so keys can be worked out again, else 0.

- find :: C<add> and C<drop>, the find fields gained and lost.

- history :: C<history>, the new settings, for history or volatile
changes, which recreate the triggers.

    my $steps = update_steps( $row->definition, $wanted );
    # [ { step => 'add', field => 'release', type => 'str', text => 'add field release, str' } ]

=cut

sub update_steps {
	my ( $old, $new ) = @_;

	my $json = JSON->new->canonical(1);
	my @steps;
	my %renamed_from = map { $new->{was}{$_} => $_ }
		grep { exists( $old->{fields}{ $new->{was}{$_} } ) && !exists( $old->{fields}{$_} ) }
		keys( %{ $new->{was} // {} } );
	foreach my $field ( sort( keys( %{ $old->{fields} } ) ) ) {
		next if exists( $new->{fields}{$field} ) || exists( $renamed_from{$field} );
		push( @steps, { step => 'drop', field => $field, text => 'drop field ' . $field } );
	}
	foreach my $from ( sort( keys(%renamed_from) ) ) {
		my $field = $renamed_from{$from};
		push( @steps,
			{ step => 'rename', from => $from, field => $field, text => 'rename field ' . $from . ' to ' . $field }
		);
	}
	foreach my $field ( sort( keys( %{ $new->{fields} } ) ) ) {
		my $type     = $new->{fields}{$field};
		my $old_name = $new->{was}{$field}    // $field;
		my $old_type = $old->{fields}{$field} // $old->{fields}{$old_name};
		if ( !defined($old_type) ) {
			push( @steps,
				{ step => 'add', field => $field, type => $type, text => 'add field ' . $field . ', ' . $type } );
			next;
		}
		next if $old_type eq $type;
		my $narrows
			= ( $Monitoring::Sneck::DangerNoodle::InventoryTables::PG_TYPES{$type} // 'text' ) ne 'text' ? 1 : 0;
		push(
			@steps,
			{
				step    => 'type',
				field   => $field,
				from    => $old_type,
				type    => $type,
				narrows => $narrows,
				text    => 'change field '
					. $field
					. ' from '
					. $old_type . ' to '
					. $type
					. ( $narrows ? ', nulling what does not fit' : '' ),
			}
		);
	} ## end foreach my $field ( sort( keys( %{ $new->{fields...}})))
	# A key is the fields it names, with their alternatives, and if it is
	# lower cased. One kept before keys were data is just sub. Worked out
	# from the columns, it can be redone if every field named is one.
	my %key_as_json = map { $_ => $json->encode( [ $_->{key} // [], $_->{key_lc} ? 1 : 0 ] ) } ( $old, $new );
	if ( $key_as_json{$old} ne $key_as_json{$new} ) {
		my @new_key_fields = @{ System::InvAndConf->key_fields($new) };
		my $rekey          = ( grep { !exists( $new->{fields}{$_} ) } @new_key_fields ) ? 0 : 1;
		push(
			@steps,
			{
				step  => 'key',
				key   => $new->{key},
				rekey => $rekey,
				text  => 'key by '
					. ( join( ', ', @new_key_fields ) || 'the section alone' )
					. ( $new->{key_lc} ? ', lower cased' : '' )
					. ( $rekey         ? ''              : ', needing --rekey-fresh' ),
			}
		);
	} ## end if ( $key_as_json{$old} ne $key_as_json{$new...})
	my %old_find  = map  { $_ => 1 } @{ $old->{find} };
	my %new_find  = map  { $_ => 1 } @{ $new->{find} };
	my @find_add  = grep { !$old_find{$_} } sort( keys(%new_find) );
	my @find_drop = grep { !$new_find{$_} } sort( keys(%old_find) );
	if ( @find_add || @find_drop ) {
		push(
			@steps,
			{
				step => 'find',
				add  => \@find_add,
				drop => \@find_drop,
				text => 'find by ' . ( join( ', ', sort( keys(%new_find) ) ) || 'nothing' ),
			}
		);
	} ## end if ( @find_add || @find_drop )
	if ( $json->encode( [ $old->{history}, $old->{volatile} ] ) ne
		$json->encode( [ $new->{history}, $new->{volatile} ] ) )
	{
		push( @steps,
			{ step => 'history', history => { %{ $new->{history} } }, text => 'history and volatile as now given' }
		);
	}

	return \@steps;
} ## end sub update_steps

=head2 create

Gives a installed section a table of its own, see L</DESCRIPTION>, moving
its rows from C<inventory_area_rows>, keeping their ids and history, as
the new definition cleans them. The empty table is made first, then the
rows are moved under the lock, see L</CONCURRENCY>, history skipped.
Returns the number of rows moved. Dies if the section is not installed
here, has no C<fields>, already has a table, or the lock is not had in
time.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref, for C<inventory_history> and C<area_extra>.

- section :: The section, such as C<poudriere_jails>.

    my $moved = create( $schema, $config, 'poudriere_jails' );    # 12

=cut

sub create {
	my ( $schema, $config, $section ) = @_;

	my $here = installed()->{ $section // '' }
		// die( 'section ' . ( $section // '' ) . ' is not installed here' . "\n" );
	die( 'section ' . $section . ' already has a table' . "\n" )
		if $schema->resultset('InventoryTable')->find( { section => $section } );
	my $stored     = stored_definition( $section, $here->{definition}, $config->{inventory_history} );
	my $definition = type_definition($stored);
	my $keep_extra = ( $config->{area_extra_sections}{$section} // $config->{area_extra} // 'drop' ) eq 'keep';

	# The empty table first, as nothing reads it until the row below says
	# it is there.
	_do_sql( $schema, Monitoring::Sneck::DangerNoodle::InventoryTables::create_sql($definition) );

	my $json  = JSON->new->canonical(1);
	my $moved = 0;
	_locked(
		$schema,
		sub {
			my ($dbh) = @_;
			my $rows = $dbh->selectall_arrayref( 'SELECT * FROM inventory_area_rows WHERE section = ?',
				{ Slice => {} }, $section );
			my @columns
				= map { $_->{name} } @{ Monitoring::Sneck::DangerNoodle::InventoryTables::columns($definition) };
			my $insert
				= 'INSERT INTO '
				. $definition->{table} . ' ( '
				. join( ', ', map { '"' . $_ . '"' } @columns )
				. ' ) VALUES ( '
				. join( ', ', ('?') x scalar(@columns) ) . ' )';
			my $history_insert
				= 'INSERT INTO '
				. $definition->{table}
				. '_history ( '
				. $definition->{history_id}
				. ', "time", "old", "new", changed_by ) VALUES ( ?, ?, ?, ?, ? )';
			foreach my $row ( @{$rows} ) {
				my %values
					= ( %{$row}, %{ _typed_values( $definition, $json->decode( $row->{data} ), $keep_extra ) } );
				$dbh->do( $insert, undef,
					map { ref( $values{$_} ) ? $json->encode( $values{$_} ) : $values{$_} } @columns );
				my $history = $dbh->selectall_arrayref(
					'SELECT "time", "old", "new", changed_by FROM inventory_area_rows_history WHERE inventory_area_row_id = ? ORDER BY id',
					{ Slice => {} },
					$row->{id}
				);
				foreach my $change ( @{$history} ) {
					my @sides = map {
						defined( $change->{$_} )
							? _typed_side( $definition, $json->decode( $change->{$_} ), $keep_extra )
							: undef
					} qw(old new);
					$dbh->do( $history_insert, undef, $row->{id}, $change->{time},
						( map { defined($_) ? $json->encode($_) : undef } @sides ),
						$change->{changed_by} );
				} ## end foreach my $change ( @{$history} )
				$moved++;
			} ## end foreach my $row ( @{$rows} )
			$dbh->do(
				'DELETE FROM inventory_area_rows_history WHERE inventory_area_row_id IN ( SELECT id FROM inventory_area_rows WHERE section = ? )',
				undef, $section
			);
			$dbh->do( 'DELETE FROM inventory_area_rows WHERE section = ?', undef, $section );
			$dbh->do(
				q{SELECT setval( pg_get_serial_sequence( ?, 'id' ), greatest( ( SELECT max(id) FROM }
					. $definition->{table}
					. q{ ), 1 ) )},
				undef, $definition->{table}
			);
			$dbh->do(
				'INSERT INTO inventory_tables ( section, area, table_name, definition, definition_sha256, area_version ) VALUES ( ?, ?, ?, ?, ?, ? )',
				undef,
				$section,
				$here->{area},
				$definition->{table},
				$json->encode($stored),
				definition_sha256($stored),
				$here->{version}
			);
		}
	);
	refresh($schema);

	return $moved;
} ## end sub create

=head2 update

Takes a section's table from its stored definition to the one its area
installed here gives, see L</update_steps>, in one transaction under the
lock, history skipped, then makes or drops find indexes concurrently.
Returns the steps taken. Dies if the section has no table, its area is
not installed here, a key change needs C<rekey_fresh> and it is not
given, or the lock is not had in time.

- schema, config :: As for L</create>.

- section :: The section.

- opts :: Optional hash ref of C<rekey_fresh>, to accept a key change
whose fields are not all columns by marking every row removed, so the
next reports add them anew, and C<drop_history>, to drop the history
table when the history mode becomes C<none>.

    my $steps = update( $schema, $config, 'poudriere_jails', { rekey_fresh => 0 } );

=cut

sub update {
	my ( $schema, $config, $section, $opts ) = @_;

	$opts //= {};
	my $row = $schema->resultset('InventoryTable')->find( { section => $section // '' } )
		// die( 'section ' . ( $section // '' ) . ' has no table' . "\n" );
	my $here  = installed()->{$section} // die( 'section ' . $section . ' is not installed here' . "\n" );
	my $old   = $row->definition;
	my $new   = stored_definition( $section, $here->{definition}, $config->{inventory_history} );
	my $steps = update_steps( $old, $new );
	return [] if !@{$steps};

	foreach my $step ( @{$steps} ) {
		die( 'the key changes to fields that are not all columns, which needs --rekey-fresh' . "\n" )
			if $step->{step} eq 'key' && !$step->{rekey} && !$opts->{rekey_fresh};
	}

	my $definition = type_definition($new);
	my $table      = $definition->{table};
	my $keep_extra = ( $config->{area_extra_sections}{$section} // $config->{area_extra} // 'drop' ) eq 'keep';
	my $json       = JSON->new->canonical(1);
	my @find_steps;
	_locked(
		$schema,
		sub {
			my ($dbh) = @_;
			foreach my $step ( @{$steps} ) {
				my $kind  = $step->{step};
				my $field = $dbh->quote_identifier( $step->{field} // '' );
				if ( $kind eq 'drop' ) {
					$dbh->do( 'ALTER TABLE ' . $table . ' DROP COLUMN ' . $field );
				} elsif ( $kind eq 'rename' ) {
					$dbh->do( 'ALTER TABLE '
							. $table
							. ' RENAME COLUMN '
							. $dbh->quote_identifier( $step->{from} ) . ' TO '
							. $field );
				} elsif ( $kind eq 'add' ) {
					my $pg_type = $Monitoring::Sneck::DangerNoodle::InventoryTables::PG_TYPES{ $step->{type} }
						// 'text';
					$dbh->do( 'ALTER TABLE ' . $table . ' ADD COLUMN ' . $field . ' ' . $pg_type );
					_fill_from_extra( $dbh, $table, $step->{field}, $step->{type} ) if $keep_extra;
				} elsif ( $kind eq 'type' ) {
					_change_type( $dbh, $table, $step );
				} elsif ( $kind eq 'key' ) {
					# merged when fields were only dropped from it, else numbered
					my %old_key = map { $_ => 1 } @{ System::InvAndConf->key_fields($old) };
					my $merge
						= ( ref( $old->{key} ) && !grep { !$old_key{$_} } @{ System::InvAndConf->key_fields($new) } )
						? 1
						: 0;
					_rekey( $dbh, $definition, $step->{rekey}, $merge );
				} elsif ( $kind eq 'find' ) {
					push( @find_steps, $step );
				}
			} ## end foreach my $step ( @{$steps} )
			# Any change may change what the triggers leave out, so they are made
			# again from the new definition.
			$dbh->do( _trigger_sql($definition) );
			$dbh->do( 'DROP TABLE IF EXISTS ' . $table . '_history' )
				if $opts->{drop_history} && ( $new->{history}{mode} // 'full' ) eq 'none';
			$dbh->do(
				'UPDATE inventory_tables SET definition = ?, definition_sha256 = ?, area_version = ?, updated = now() WHERE section = ?',
				undef, $json->encode($new), definition_sha256($new), $here->{version}, $section
			);
		}
	);

	# Outside the transaction, as CREATE INDEX CONCURRENTLY can not be in one.
	foreach my $step (@find_steps) {
		foreach my $field ( @{ $step->{drop} } ) {
			_do_sql( $schema,
				'DROP INDEX CONCURRENTLY IF EXISTS '
					. Monitoring::Sneck::DangerNoodle::InventoryTables::index_name( $table . '_lower_' . $field ) );
		}
		foreach my $field ( @{ $step->{add} } ) {
			# a list or list_exact is searched by its items, which a index on it
			# does not serve
			next if $new->{fields}{$field} =~ /\Alist/;
			my $match
				= Monitoring::Sneck::DangerNoodle::Inventory::match_sql( '"' . $field . '"', $new->{fields}{$field} );
			_do_sql( $schema,
					  'CREATE INDEX CONCURRENTLY IF NOT EXISTS '
					. Monitoring::Sneck::DangerNoodle::InventoryTables::index_name( $table . '_lower_' . $field )
					. ' ON '
					. $table . ' ( '
					. $match
					. ' )' );
		} ## end foreach my $field ( @{ $step->{add} } )
	} ## end foreach my $step (@find_steps)
	refresh($schema);

	return $steps;
} ## end sub update

=head2 drop

Drops a section's table and history table and its row in
C<inventory_tables>, under the lock. Its rows and history are gone,
and later reports put its rows in C<inventory_area_rows> again. Dies if
it has no table, or its area is still installed here and C<force> is
not given.

    drop( $schema, 'poudriere_jails', 0 );

=cut

sub drop {
	my ( $schema, $section, $force ) = @_;

	my $row = $schema->resultset('InventoryTable')->find( { section => $section // '' } )
		// die( 'section ' . ( $section // '' ) . ' has no table' . "\n" );
	die(      'area section '
			. $section
			. ' is still installed here, so its table would only be wanted again, force to drop it anyway'
			. "\n" )
		if !$force && installed()->{$section};
	my $table = $row->table_name;
	_locked(
		$schema,
		sub {
			my ($dbh) = @_;
			$dbh->do( 'DROP TABLE IF EXISTS ' . $dbh->quote_identifier( $table . '_history' ) );
			$dbh->do( 'DROP TABLE IF EXISTS ' . $dbh->quote_identifier($table) );
			$dbh->do( 'DELETE FROM inventory_tables WHERE section = ?', undef, $section );
		}
	);
	refresh($schema);

	return;
} ## end sub drop

# _locked
#
# Runs code in one transaction holding the area lock exclusively, see
# CONCURRENCY, with history skipped, giving up with "busy, retry" if the
# lock is not had within lock_timeout, as reports queue behind a waiting
# command.
#
# Args...
#   - schema :: A connected schema.
#   - code :: Code ref called with the DBI handle.
#
# Returns nothing. Dies if the code dies, after rolling back.
#
# Example...
#   _locked( $schema, sub { my ($dbh) = @_; $dbh->do('DELETE FROM ...') } );
sub _locked {
	my ( $schema, $code ) = @_;

	my $ok = eval {
		$schema->txn_do(
			sub {
				$schema->storage->dbh_do(
					sub {
						my ( $storage, $dbh ) = @_;
						$dbh->do(q{SET LOCAL lock_timeout = '10s'});
						$dbh->do( 'SELECT pg_advisory_xact_lock(?)', undef, $LOCK_KEY );
						$dbh->do(q{SET LOCAL dangernoodle.skip_history = '1'});
						# history tables already there are skipped, which is not news
						$dbh->do(q{SET LOCAL client_min_messages = warning});
						$code->($dbh);
					}
				);
			}
		);
		1;
	};
	return if $ok;
	my $error = "$EVAL_ERROR";
	die( 'busy, retry, as reports were being stored' . "\n" ) if $error =~ /lock timeout/;
	die($error);
} ## end sub _locked

# _do_sql
#
# Runs SQL of one or more statements, without bind values, outside any
# transaction of its own, as DBD::Pg takes several in one do.
#
# Args...
#   - schema :: A connected schema.
#   - sql :: The SQL.
#
# Returns nothing. Dies on a error.
#
# Example...
#   _do_sql( $schema, 'DROP INDEX CONCURRENTLY IF EXISTS x' );
sub _do_sql {
	my ( $schema, $sql ) = @_;

	$schema->storage->dbh_do( sub { $_[1]->do($sql) } );

	return;
}

# _trigger_sql
#
# The SQL recreating a section table's mtime and history triggers from
# its definition, for after its fields, volatile, or history change.
#
# Args...
#   - definition :: The section's %TYPES entry, from type_definition.
#
# Returns the SQL.
#
# Example...
#   $dbh->do( _trigger_sql($definition) );
sub _trigger_sql {
	my ($definition) = @_;

	my $table = $definition->{table};
	return
		  'CREATE OR REPLACE TRIGGER '
		. $table
		. '_mtime BEFORE UPDATE ON '
		. $table
		. ' FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('
		. join( ', ',
		map { q{'} . $_ . q{'} } @{ Monitoring::Sneck::DangerNoodle::InventoryTables::mtime_ignore($definition) } )
		. ");\n"
		. Monitoring::Sneck::DangerNoodle::InventoryTables::history_sql($definition);
} ## end sub _trigger_sql

# _typed_values
#
# Cleans a area row's data by a section's fields, as reports to its table
# are, for moving a row of inventory_area_rows into it.
#
# Args...
#   - definition :: The section's %TYPES entry.
#   - data :: Hash ref of the row as sent.
#   - keep_extra :: True to keep the fields the area does not know.
#
# Returns a hash ref of every field, cleaned, plus raw, the data, and
# extra, the unknown fields or undef.
#
# Example...
#   _typed_values( $definition, { name => 'builder', speed => 'fast' }, 1 );
#   # { name => 'builder', raw => { ... }, extra => { speed => 'fast' } }
sub _typed_values {
	my ( $definition, $data, $keep_extra ) = @_;

	$data = {} if ref($data) ne 'HASH';
	my $values = Monitoring::Sneck::DangerNoodle::Inventory::_clean_item( $data, $definition->{fields} );
	my %extra  = map { $_ => $data->{$_} } grep { !exists( $definition->{fields}{$_} ) } keys( %{$data} );
	$values->{raw}   = $data;
	$values->{extra} = $keep_extra && %extra ? \%extra : undef;

	return $values;
} ## end sub _typed_values

# _typed_side
#
# Turns the old or new side of a history row of inventory_area_rows into
# that of the section's table, the data spread into its fields as
# _typed_values does, so as of and history read it as any other.
#
# Args...
#   - definition :: The section's %TYPES entry.
#   - side :: Hash ref, a history row's old or new.
#   - keep_extra :: As for _typed_values.
#
# Returns the new side as a hash ref.
#
# Example...
#   _typed_side( $definition, { id => 7, key => 'poudriere_jails|builder', data => { ... }, ... }, 0 );
sub _typed_side {
	my ( $definition, $side, $keep_extra ) = @_;

	my %typed = %{$side};
	my $data  = delete( $typed{data} );
	delete( @typed{qw(area section)} );

	return { %typed, %{ _typed_values( $definition, $data, $keep_extra ) } };
}

# _fill_from_extra
#
# Fills a field just added from the rows' extra, cleaned as its type,
# taking it out of extra, for --update with area_extra keep.
#
# Args...
#   - dbh :: A DBI handle, in the update's transaction.
#   - table :: The section's table.
#   - field :: The field added.
#   - type :: Its type.
#
# Returns nothing.
#
# Example...
#   _fill_from_extra( $dbh, 'invarea_poudriere_jails', 'release', 'str' );
sub _fill_from_extra {
	my ( $dbh, $table, $field, $type ) = @_;

	my $rows
		= $dbh->selectall_arrayref( 'SELECT id, extra->>? FROM ' . $table . ' WHERE extra ? ?', undef, $field, $field );
	foreach my $row ( @{$rows} ) {
		my ( $id, $value ) = @{$row};
		$dbh->do(
			'UPDATE '
				. $table . ' SET '
				. $dbh->quote_identifier($field)
				. q{ = ?, extra = nullif( extra - ?, '{}'::jsonb ) WHERE id = ?},
			undef,
			Monitoring::Sneck::DangerNoodle::Inventory::_clean_value( $value, $type, $field ),
			$field,
			$id
		);
	} ## end foreach my $row ( @{$rows} )

	return;
} ## end sub _fill_from_extra

# _change_type
#
# Changes a field's type. To a type stored as text it is a ALTER COLUMN
# TYPE, as every value fits. Otherwise each value is cleaned as the new
# type in Perl, so one that does not fit becomes null rather than failing
# the cast.
#
# Args...
#   - dbh :: A DBI handle, in the update's transaction.
#   - table :: The section's table.
#   - step :: The type step, see update_steps.
#
# Returns the number of values nulled.
#
# Example...
#   _change_type( $dbh, 'invarea_poudriere_jails', { field => 'ip', from => 'text', type => 'inet', narrows => 1 } );
sub _change_type {
	my ( $dbh, $table, $step ) = @_;

	my $field   = $dbh->quote_identifier( $step->{field} );
	my $pg_type = $Monitoring::Sneck::DangerNoodle::InventoryTables::PG_TYPES{ $step->{type} } // 'text';
	if ( !$step->{narrows} ) {
		$dbh->do( 'ALTER TABLE ' . $table . ' ALTER COLUMN ' . $field . ' TYPE text USING ' . $field . '::text' );
		return 0;
	}

	my $temporary = $dbh->quote_identifier( $step->{field} . '__new' );
	$dbh->do( 'ALTER TABLE ' . $table . ' ADD COLUMN ' . $temporary . ' ' . $pg_type );
	my $nulled = 0;
	my $rows   = $dbh->selectall_arrayref(
		'SELECT id, ' . $field . '::text FROM ' . $table . ' WHERE ' . $field . ' IS NOT NULL' );
	foreach my $row ( @{$rows} ) {
		my $value
			= Monitoring::Sneck::DangerNoodle::Inventory::_clean_value( $row->[1], $step->{type}, $step->{field} );
		$nulled++ if !defined($value);
		$dbh->do( 'UPDATE ' . $table . ' SET ' . $temporary . ' = ? WHERE id = ?', undef, $value, $row->[0] );
	}
	$dbh->do( 'ALTER TABLE ' . $table . ' DROP COLUMN ' . $field );
	$dbh->do( 'ALTER TABLE ' . $table . ' RENAME COLUMN ' . $temporary . ' TO ' . $field );
	$step->{nulled} = $nulled;
	$step->{text} .= ', ' . $nulled . ' nulled';

	return $nulled;
} ## end sub _change_type

# _rekey
#
# Works out every row's key again by a new key. With every key field a
# column, from the columns: where fields were only dropped from the key,
# rows whose keys then collide are merged, the one seen most recently
# kept and the rest deleted, else duplicates are numbered #2 and on, as
# reports do. Otherwise every row is marked removed, for --rekey-fresh,
# so the next reports add them anew.
#
# Args...
#   - dbh :: A DBI handle, in the update's transaction.
#   - definition :: The section's new %TYPES entry.
#   - rekey :: 1 if every key field is a column.
#   - merge :: 1 to merge colliding rows, 0 to number them.
#
# Returns nothing.
#
# Example...
#   _rekey( $dbh, $definition, 1, 1 );
sub _rekey {
	my ( $dbh, $definition, $rekey, $merge ) = @_;

	my $table = $definition->{table};
	if ( !$rekey ) {
		$dbh->do( 'UPDATE ' . $table . ' SET present = false, removed_at = now() WHERE present' );
		return;
	}

	# The columns the keys are worked out from: the fields the key names,
	# and for a table also holding the rows inside OSLVMs, which each is
	# in, as those are keyed by it then their own, see
	# Monitoring::Sneck::DangerNoodle::Inventory/load_types.
	my @columns = @{ $definition->{key_fields} };
	push( @columns, 'oslvm' ) if defined( $definition->{oslvm_skipped_list} ) && !grep { $_ eq 'oslvm' } @columns;
	my $rows
		= $dbh->selectall_arrayref( 'SELECT id, instance_id'
			. join( '', map { ', ' . $dbh->quote_identifier($_) . '::text' } @columns )
			. ' FROM '
			. $table
			. ' ORDER BY last_seen DESC, id DESC' );
	my ( %seen, @keep, @delete );
	foreach my $row ( @{$rows} ) {
		my ( $id, $instance_id, @values ) = @{$row};
		my %by_field;
		@by_field{@columns} = @values;
		my $key = $definition->{key}->( \%by_field );
		if ( defined( $definition->{oslvm_skipped_list} ) && defined( $by_field{oslvm} ) ) {
			$key = $by_field{oslvm} . '|' . $key;
		}
		my $seen = ++$seen{ $instance_id . "\0" . $key };
		if ( $seen > 1 && $merge ) {
			push( @delete, $id );
			next;
		}
		$key .= '#' . $seen if $seen > 1;
		push( @keep, [ $id, $key ] );
	} ## end foreach my $row ( @{$rows} )
	$dbh->do( 'DELETE FROM ' . $table . ' WHERE id = ANY (?)', undef, \@delete ) if @delete;
	# through a placeholder key first, as two rows may swap keys
	$dbh->do( 'UPDATE ' . $table . q{ SET key = '#' || id} );
	foreach my $keep (@keep) {
		$dbh->do( 'UPDATE ' . $table . ' SET key = ? WHERE id = ?', undef, $keep->[1], $keep->[0] );
	}

	return;
} ## end sub _rekey

1;
