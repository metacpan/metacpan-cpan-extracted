package Monitoring::Sneck::DangerNoodle::InventoryTables;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                             qw(-no_match_vars);
use Digest::SHA                                         qw(sha256_hex);
use Monitoring::Sneck::DangerNoodle::Schema::ResultBase ();
use Monitoring::Sneck::DangerNoodle::Inventory          ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::InventoryTables - inventory tables and result classes built from type definitions

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::InventoryTables;

    my $definition = Monitoring::Sneck::DangerNoodle::InventoryTables::definition('cpus');
    print Monitoring::Sneck::DangerNoodle::InventoryTables::create_sql($definition);

    Monitoring::Sneck::DangerNoodle::InventoryTables::register_classes('Monitoring::Sneck::DangerNoodle::Schema');

=head1 DESCRIPTION

Each inventory section's entry in C<%TYPES> of
L<Monitoring::Sneck::DangerNoodle::Inventory>, built from what its
System::InvAndConf area defines, see
L<Monitoring::Sneck::DangerNoodle::Inventory/SECTIONS>, says its table:
the table name, its fields and their types, which fields find searches,
any other indexes, and its volatile and history settings. From that
this builds the SQL that creates and drops the table, its history
table, indexes, and triggers, for
L<Monitoring::Sneck::DangerNoodle::Sections>, and the DBIx::Class result
classes for both tables.

=head1 TABLES

A type's table has, in order...

- id, instance_id, key :: C<key> being unique per instance. A C<single>
type, such as C<system>, has no C<key>, its C<instance_id> being unique
instead.

- fields :: One column per field, sorted by name, typed by
C<%PG_TYPES>. A type with a C<oslvm_skipped_list> also has C<oslvm>.

- raw :: The item as reported, jsonb.

- extra :: Only for a area section, see
L<Monitoring::Sneck::DangerNoodle::Sections>, the fields of a row its
area does not know, jsonb, if kept.

- present, removed_at :: Soft removal. Not for a C<single> type, which
has C<skipped> and C<collected_at> instead.

- first_seen, last_seen, ctime, mtime

Each find field gets a index on what find matches, see
L<Monitoring::Sneck::DangerNoodle::Inventory/match_sql>, and each entry
of C<indexes> one named by its key.

The history table, C<TABLE_history>, has C<id>, the row's id as
C<SOURCE_id>, such as C<invarea_cpus_id> for C<InvAreaCpus>, C<time>,
C<old>, C<new>, and C<changed_by>, indexed by the row's id and by time.
A history mode of C<none> has no history table or trigger.

C<mtime> only moves when a row really changes, the C<dn_set_mtime>
trigger ignoring C<last_seen> and the type's volatile fields, plus
C<collected_at> for a C<single> type. The C<dn_history> trigger ignores
those too, plus whatever the history settings say, see
L</history_ignore>.

Index names longer than PostgreSQL's 63 characters are cut, see
L</index_name>.

=cut

# Postgres column types of the field types, any other being text.
our %PG_TYPES = (
	bigint             => 'bigint',
	boolean            => 'boolean',
	'double precision' => 'double precision',
	inet               => 'inet',
	cidr               => 'cidr',
	macaddr            => 'macaddr',
	hash               => 'jsonb',
	json               => 'jsonb',
);

# The longest name PostgreSQL keeps, as NAMEDATALEN less one.
our $MAX_NAME_LENGTH = 63;

# The result classes the generated ones go under.
our $RESULT_NAMESPACE = 'Monitoring::Sneck::DangerNoodle::Schema::Result';

=head1 FUNCTIONS

=head2 definitions

Returns a hash ref of every type with a table of its own to its
definition, C<system> included and the C<oslvm_> types, which share
their base type's table, left out.

    my $definitions = Monitoring::Sneck::DangerNoodle::InventoryTables::definitions();
    # { system => { table => 'invarea_system', single => 1, ... }, cpus => { table => 'invarea_cpus', ... }, ... }

=cut

sub definitions {
	my %definitions;
	foreach my $type ( keys(%Monitoring::Sneck::DangerNoodle::Inventory::TYPES) ) {
		my $definition = $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$type};
		next if $definition->{oslvm};
		$definitions{$type} = $definition;
	}

	return \%definitions;
} ## end sub definitions

=head2 definition

Returns the definition of a type with a table of its own, see
L</definitions>. Dies if it is not one.

    my $definition = Monitoring::Sneck::DangerNoodle::InventoryTables::definition('cpus');

=cut

sub definition {
	my ($type) = @_;

	my $definition = definitions()->{ $type // '' };
	if ( !defined($definition) ) {
		die( '"' . ( $type // '' ) . '" is not a inventory type with a table of its own' . "\n" );
	}

	return $definition;
} ## end sub definition

=head2 columns

Returns a array ref of the columns of a type's table, in order, each a
hash ref of...

- name :: The column name.

- type :: Its PostgreSQL type, such as C<bigint>.

- not_null :: 1 if NOT NULL, else 0.

- default :: Its default as SQL, such as C<now()>, else undef.

    my $columns = Monitoring::Sneck::DangerNoodle::InventoryTables::columns( $definition );
    # [ { name => 'id', type => 'bigint', not_null => 1, default => undef }, ... ]

=cut

sub columns {
	my ($definition) = @_;

	my %fields = %{ $definition->{fields} };
	$fields{oslvm} = 'text' if defined( $definition->{oslvm_skipped_list} );

	my @columns = ( [ 'id', 'bigint', 1 ], [ 'instance_id', 'bigint', 1 ] );
	push( @columns, [ 'key', 'text', 1 ] ) if !$definition->{single};
	foreach my $field ( sort( keys(%fields) ) ) {
		push( @columns, [ $field, $PG_TYPES{ $fields{$field} } // 'text', 0 ] );
	}
	push( @columns, [ 'raw', 'jsonb', 0 ] );
	# the fields a area section's area does not know, see area_extra
	push( @columns, [ 'extra', 'jsonb', 0 ] ) if $definition->{area};
	if ( $definition->{single} ) {
		push( @columns, [ 'skipped', 'jsonb', 0 ], [ 'collected_at', 'timestamptz', 0 ] );
	} else {
		push( @columns, [ 'present', 'boolean', 1, 'true' ], [ 'removed_at', 'timestamptz', 0 ] );
	}
	foreach my $time_column (qw(first_seen last_seen ctime mtime)) {
		push( @columns, [ $time_column, 'timestamptz', 1, 'now()' ] );
	}

	return [ map { { name => $_->[0], type => $_->[1], not_null => $_->[2], default => $_->[3] } } @columns ];
} ## end sub columns

=head2 history_id

Returns the column of a section's history table holding the row's id, its
C<history_id>, else its table plus C<_id>, as C<invarea_SECTION_id>.

    Monitoring::Sneck::DangerNoodle::InventoryTables::history_id( { table => 'invarea_cpus' } );    # 'invarea_cpus_id'

=cut

sub history_id {
	my ($definition) = @_;

	return $definition->{history_id} // $definition->{table} . '_id';
}

=head2 mtime_ignore

Returns a array ref of the columns whose changes alone do not move
C<mtime>: C<last_seen>, C<collected_at> for a C<single> type, then the
volatile fields.

    Monitoring::Sneck::DangerNoodle::InventoryTables::mtime_ignore( $TYPES{wireless_interfaces} );
    # [ 'last_seen', 'signal', 'tx_bitrate' ]

=cut

sub mtime_ignore {
	my ($definition) = @_;

	my @ignore = ('last_seen');
	push( @ignore, 'collected_at' ) if $definition->{single};
	push( @ignore, @{ $definition->{volatile} // [] } );

	return \@ignore;
}

=head2 history_ignore

Returns a array ref of the columns whose changes alone make no history
row, or undef for a history mode of C<none>, which has no history.

- full :: Those of L</mtime_ignore>, plus the history C<ignore> fields.

- track :: Every column but the tracked fields, C<present>, and
C<removed_at>, so only changes to those, appearing, and disappearing
are logged.

- presence :: As C<track> with no fields.

    Monitoring::Sneck::DangerNoodle::InventoryTables::history_ignore( $TYPES{cpus} );    # [ 'last_seen' ]

=cut

sub history_ignore {
	my ($definition) = @_;

	my $history = $definition->{history} // {};
	my $mode    = $history->{mode}       // 'full';
	return undef if $mode eq 'none';

	if ( $mode eq 'full' && !$history->{track} ) {
		return [ @{ mtime_ignore($definition) }, @{ $history->{ignore} // [] } ];
	}

	my %logged = map { $_ => 1 } ( 'present', 'removed_at', @{ $mode eq 'presence' ? [] : $history->{track} } );

	return [ grep { !$logged{$_} } map { $_->{name} } @{ columns($definition) } ];
} ## end sub history_ignore

=head2 index_name

Returns a index name as given if it fits in PostgreSQL's 63 characters,
else cut to 54 plus C<_> and the first 8 hex digits of its SHA-256, as
PostgreSQL would otherwise cut it silently, which could give two the
same name.

    Monitoring::Sneck::DangerNoodle::InventoryTables::index_name('inventory_cpus_history_time');    # as is
    Monitoring::Sneck::DangerNoodle::InventoryTables::index_name( 'inventory_network_neighbors_history_inventory_network_neighbor_id' );
    # 'inventory_network_neighbors_history_inventory_network__' . 8 hex digits

=cut

sub index_name {
	my ($name) = @_;

	return $name if length($name) <= $MAX_NAME_LENGTH;

	return substr( $name, 0, $MAX_NAME_LENGTH - 9 ) . '_' . substr( sha256_hex($name), 0, 8 );
}

=head2 create_sql

Returns the SQL creating a type's table, its indexes, history table, and
triggers, see L</TABLES>.

    print Monitoring::Sneck::DangerNoodle::InventoryTables::create_sql( $definition );

=cut

sub create_sql {
	my ($definition) = @_;

	my $table = $definition->{table};

	my @lines;
	foreach my $column ( @{ columns($definition) } ) {
		my $line = sprintf( '%-24s %s', '"' . $column->{name} . '"', $column->{type} );
		$line .= ' PRIMARY KEY' if $column->{name} eq 'id';
		$line .= ' NOT NULL'    if $column->{not_null}              && $column->{name} ne 'id';
		$line .= ' UNIQUE'      if $column->{name} eq 'instance_id' && $definition->{single};
		$line .= ' REFERENCES instances (id) ON DELETE CASCADE' if $column->{name} eq 'instance_id';
		$line .= ' DEFAULT ' . $column->{default}               if defined( $column->{default} );
		push( @lines, $line );
	}
	# the id is a bigserial
	$lines[0] =~ s/ bigint PRIMARY KEY/ bigserial PRIMARY KEY/;
	push( @lines, 'UNIQUE ( instance_id, key )' ) if !$definition->{single};
	my $sql = 'CREATE TABLE ' . $table . " (\n\t" . join( ",\n\t", @lines ) . "\n);\n";

	my %index_names;
	my @indexes;
	foreach my $field ( @{ $definition->{find} // [] } ) {
		my $match = Monitoring::Sneck::DangerNoodle::Inventory::match_sql( '"' . $field . '"',
			$definition->{fields}{$field} );
		push( @indexes, [ $table . '_lower_' . $field, '( ' . $match . ' )' ] );
	}
	foreach my $suffix ( sort( keys( %{ $definition->{indexes} // {} } ) ) ) {
		push( @indexes, [ $table . '_' . $suffix, $definition->{indexes}{$suffix} ] );
	}
	foreach my $index (@indexes) {
		my $name = index_name( $index->[0] );
		die( 'index ' . $name . ' of ' . $table . ' is given twice' . "\n" ) if $index_names{$name}++;
		$sql .= 'CREATE INDEX ' . $name . ' ON ' . $table . ' ' . $index->[1] . ";\n";
	}

	$sql
		.= 'CREATE TRIGGER '
		. $table
		. '_mtime BEFORE UPDATE ON '
		. $table
		. ' FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('
		. _sql_strings( @{ mtime_ignore($definition) } ) . ");\n";

	# a new table of a type with no history needs nothing more
	return $sql if !defined( history_ignore($definition) );

	return $sql . history_sql($definition);
} ## end sub create_sql

=head2 history_sql

Returns the SQL giving a type its history as its C<history> settings
say: its history table and indexes, if not there yet, and its
C<dn_history> trigger, replaced if there, or for a mode of C<none> the
trigger dropped, the table and the history in it kept.

    print Monitoring::Sneck::DangerNoodle::InventoryTables::history_sql( $definition );

=cut

sub history_sql {
	my ($definition) = @_;

	my $table          = $definition->{table};
	my $history_ignore = history_ignore($definition);
	return 'DROP TRIGGER IF EXISTS ' . $table . '_history ON ' . $table . ";\n" if !defined($history_ignore);

	my $history_table = $table . '_history';
	my $history_id    = history_id($definition);
	my $sql
		= 'CREATE TABLE IF NOT EXISTS '
		. $history_table
		. " (\n\tid bigserial PRIMARY KEY,\n\t"
		. $history_id
		. " bigint NOT NULL,\n"
		. "\t\"time\" timestamptz NOT NULL DEFAULT now(),\n\t\"old\" jsonb,\n\t\"new\" jsonb,\n\tchanged_by text\n);\n";
	$sql
		.= 'CREATE INDEX IF NOT EXISTS '
		. index_name( $history_table . '_' . $history_id ) . ' ON '
		. $history_table . ' ('
		. $history_id . ");\n";
	$sql
		.= 'CREATE INDEX IF NOT EXISTS '
		. index_name( $history_table . '_time' ) . ' ON '
		. $history_table
		. " (\"time\");\n";
	$sql
		.= 'CREATE OR REPLACE TRIGGER '
		. $table
		. '_history AFTER INSERT OR UPDATE OR DELETE ON '
		. $table
		. ' FOR EACH ROW EXECUTE FUNCTION dn_history('
		. _sql_strings( history_trigger_args($definition) ) . ");\n";

	return $sql;
} ## end sub history_sql

=head2 history_trigger_args

Returns the args of a type's C<dn_history> trigger as a list, the
history table, the row's id column in it, then the columns ignored, see
L</history_ignore>. Empty for a mode of C<none>.

    Monitoring::Sneck::DangerNoodle::InventoryTables::history_trigger_args( $TYPES{cpus} );
    # ( 'invarea_cpus_history', 'invarea_cpus_id', 'last_seen' )

=cut

sub history_trigger_args {
	my ($definition) = @_;

	my $history_ignore = history_ignore($definition);
	return () if !defined($history_ignore);

	return ( $definition->{table} . '_history', history_id($definition), @{$history_ignore} );
}

=head2 sync_history_sql

Returns the SQL bringing every type's history trigger in line with its
settings and those of the config, see
L<Monitoring::Sneck::DangerNoodle::Inventory/history_settings>, for
those whose trigger differs, '' if none do. Run by
L<Monitoring::Sneck::DangerNoodle/migrate>, as the migrations make the
triggers from the types alone.

- db :: A L<Mojo::Pg::Database>, to read the triggers there now.

- settings :: The C<inventory_history> of the config, as parsed by
L<Monitoring::Sneck::DangerNoodle::Inventory/parse_history_config>.

    my $sql = Monitoring::Sneck::DangerNoodle::InventoryTables::sync_history_sql( $db, $config->{inventory_history} );

=cut

sub sync_history_sql {
	my ( $db, $settings ) = @_;

	# The args of each history trigger there now, by table, joined by NUL as
	# PostgreSQL keeps them.
	my %current_args;
	my $triggers = $db->query(
		q{SELECT c.relname AS table_name, t.tgargs AS args FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
		WHERE NOT t.tgisinternal AND t.tgname = c.relname || '_history'}
	)->hashes;
	foreach my $trigger ( @{$triggers} ) {
		( $current_args{ $trigger->{table_name} } = $trigger->{args} ) =~ s/\0\z//;
	}

	my $sql         = '';
	my $definitions = definitions();
	foreach my $type ( sort( keys( %{$definitions} ) ) ) {
		my %resolved = (
			%{ $definitions->{$type} },
			history => Monitoring::Sneck::DangerNoodle::Inventory::history_settings( $type, $settings ),
		);
		my $wanted  = join( "\0", history_trigger_args( \%resolved ) );
		my $current = $current_args{ $resolved{table} } // '';
		next if $wanted eq $current;
		$sql .= history_sql( \%resolved );
	} ## end foreach my $type ( sort( keys( %{$definitions} ...)))

	return $sql;
} ## end sub sync_history_sql

=head2 drop_sql

Returns the SQL dropping a type's history table and table, which takes
their indexes and triggers with them.

    print Monitoring::Sneck::DangerNoodle::InventoryTables::drop_sql( $definition );
    # DROP TABLE IF EXISTS invarea_cpus_history;
    # DROP TABLE IF EXISTS invarea_cpus;

=cut

sub drop_sql {
	my ($definition) = @_;

	return
		  'DROP TABLE IF EXISTS '
		. $definition->{table}
		. "_history;\n"
		. 'DROP TABLE IF EXISTS '
		. $definition->{table} . ";\n";
} ## end sub drop_sql

=head2 register_classes

Builds the result class of each type with a table of its own, named by
its C<source>, such as
C<Monitoring::Sneck::DangerNoodle::Schema::Result::InvAreaCpus>, and
its history's, the same plus C<History>, and registers both with the
schema class given. A class already loaded, such as one written by hand
for a type needing relationships or methods, is left as it is.

Its jsonb columns are inflated from JSON and each row belongs to its
C<instance>. Its history's is built via
L<Monitoring::Sneck::DangerNoodle::Schema/register_history_class>.

    Monitoring::Sneck::DangerNoodle::InventoryTables::register_classes('Monitoring::Sneck::DangerNoodle::Schema');

=cut

sub register_classes {
	my ($schema_class) = @_;

	my $definitions = definitions();
	foreach my $type ( sort( keys( %{$definitions} ) ) ) {
		next if ( $RESULT_NAMESPACE . '::' . $definitions->{$type}{source} )->can('table');
		register_type_classes( $schema_class, $definitions->{$type} );
	}

	return;
} ## end sub register_classes

=head2 register_type_classes

Builds the result class of one type, and of its history unless its
history mode is C<none>, see L</register_classes>, and registers them
with the schema class or connected schema given, replacing any
registered under the same names. A area section, see
L<Monitoring::Sneck::DangerNoodle::Sections>, gets its definition's
C<class_suffix> on its class names, so a changed definition builds new
classes rather than adding to the old.

    Monitoring::Sneck::DangerNoodle::InventoryTables::register_type_classes( $schema, $definition );

=cut

sub register_type_classes {
	my ( $schema, $definition ) = @_;

	my %dbic_types = ( timestamptz => 'timestamp with time zone' );
	my $source     = $definition->{source};
	my $table      = $definition->{table};

	my $class = $RESULT_NAMESPACE . '::' . $source;
	$class .= '_' . $definition->{class_suffix} if defined( $definition->{class_suffix} );
	{
		no strict 'refs';
		@{ $class . '::ISA' } = ('Monitoring::Sneck::DangerNoodle::Schema::ResultBase');
	}
	$class->table($table);
	my @json_columns;
	foreach my $column ( @{ columns($definition) } ) {
		my %info = (
			data_type   => $dbic_types{ $column->{type} } // $column->{type},
			is_nullable => $column->{not_null} ? 0 : 1,
		);
		$info{is_auto_increment} = 1 if $column->{name} eq 'id';
		# a ref, as the default is SQL, not a value
		$info{default_value} = \$column->{default} if defined( $column->{default} );
		$class->add_columns( $column->{name} => \%info );
		push( @json_columns, $column->{name} ) if $column->{type} eq 'jsonb';
	} ## end foreach my $column ( @{ columns($definition) } )
	$class->set_primary_key('id');
	if ( $definition->{single} ) {
		$class->add_unique_constraint( $table . '_instance_id' => ['instance_id'] );
	} else {
		$class->add_unique_constraint( $table . '_instance_id_key' => [ 'instance_id', 'key' ] );
	}
	$class->json_columns(@json_columns);
	$class->belongs_to( instance => $RESULT_NAMESPACE . '::Instance', 'instance_id' );
	$schema->register_class( $source, $class );

	return if !defined( history_ignore($definition) );
	$schema->register_history_class(
		$source . 'History',
		$class . 'History',
		$table . '_history',
		history_id($definition)
	);

	return;
} ## end sub register_type_classes

# _sql_strings
#
# Quotes strings as SQL literals and joins them with commas, for trigger
# arguments, which are always strings.
#
# Args...
#   - strings :: The strings, as a list. Single quotes in them are doubled.
#
# Returns the joined literals, '' for none.
#
# Example...
#   _sql_strings( 'invarea_cpus_history', 'invarea_cpus_id' );    # q{'invarea_cpus_history', 'invarea_cpus_id'}
sub _sql_strings {
	my (@strings) = @_;

	return join( ', ', map { q{'} . ( $_ =~ s/'/''/gr ) . q{'} } @strings );
}

1;
