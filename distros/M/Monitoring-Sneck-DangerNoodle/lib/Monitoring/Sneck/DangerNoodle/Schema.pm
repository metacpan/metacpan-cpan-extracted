package Monitoring::Sneck::DangerNoodle::Schema;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'DBIx::Class::Schema';
use Monitoring::Sneck::DangerNoodle::Schema::ResultBase ();
use Monitoring::Sneck::DangerNoodle::InventoryTables    ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema - DBIx::Class schema for Monitoring::Sneck::DangerNoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Schema;

    my $schema = Monitoring::Sneck::DangerNoodle::Schema->connect_pg( $dsn, $user, $pass );

    my @slugs = $schema->resultset('Slug')->search( {}, { order_by => 'name' } );

=head1 DESCRIPTION

The tables are created by L<Monitoring::Sneck::DangerNoodle::Migrations>,
not by DBIx::Class. Result classes live under
L<Monitoring::Sneck::DangerNoodle::Schema::Result>.

=head1 METHODS

=head2 connect_pg

Connects with the options this schema needs. Names are quoted, as
several columns, such as C<groups>, C<old>, and C<new>, are keywords.
Errors raise exceptions.

    my $schema = Monitoring::Sneck::DangerNoodle::Schema->connect_pg( $dsn, $user, $pass );

=cut

sub connect_pg {
	my ( $class, $dsn, $user, $pass ) = @_;

	return $class->connect(
		$dsn, $user, $pass,
		{
			RaiseError     => 1,
			AutoCommit     => 1,
			PrintError     => 0,
			pg_enable_utf8 => 1,
			quote_names    => 1,
		}
	);
} ## end sub connect_pg

=head2 set_changed_by

Sets the C<dangernoodle.user> setting used for C<changed_by> in the
history tables. Only lasts for the current transaction, so call it
inside C<txn_do>. L</txn_by> does both.

    $schema->txn_do(
        sub {
            $schema->set_changed_by('nss:jdoe');
            ...;
        }
    );

=cut

sub set_changed_by {
	my ( $self, $who ) = @_;

	$self->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			$dbh->do( q{SELECT set_config('dangernoodle.user', ?, true)}, undef, $who );
		}
	);

	return;
} ## end sub set_changed_by

=head2 register_history_class

Builds the result class of a C<_history> table, as the C<dn_history>
trigger writes them, and registers it with the schema, replacing any
registered under the same name. C<old> and C<new> are inflated from
JSON and accessed via C<old_row> and C<new_row>, as C<new> would clash
with the DBIx::Class constructor. Works as a class or object method.

- source :: Source name to register it as, such as C<CronHistory>.

- class :: Class name to build it as, such as
C<Monitoring::Sneck::DangerNoodle::Schema::Result::CronHistory>.

- table :: The table, such as C<crons_history>.

- id_column :: The column holding the id of the row changed, such as
C<cron_id>.

    Monitoring::Sneck::DangerNoodle::Schema->register_history_class( 'CronHistory',
        'Monitoring::Sneck::DangerNoodle::Schema::Result::CronHistory', 'crons_history', 'cron_id' );

=cut

sub register_history_class {
	my ( $self, $source, $class, $table, $id_column ) = @_;

	{
		no strict 'refs';
		@{ $class . '::ISA' } = ('Monitoring::Sneck::DangerNoodle::Schema::ResultBase');
	}
	$class->table($table);
	$class->add_columns(
		id         => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
		$id_column => { data_type => 'bigint',                   is_nullable       => 0 },
		time       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
		old        => { data_type => 'jsonb',                    is_nullable       => 1, accessor      => 'old_row' },
		new        => { data_type => 'jsonb',                    is_nullable       => 1, accessor      => 'new_row' },
		changed_by => { data_type => 'text',                     is_nullable       => 1 },
	);
	$class->set_primary_key('id');
	$class->json_columns(qw(old new));
	$self->register_class( $source, $class );

	return;
} ## end sub register_history_class

=head2 txn_by

Runs code in one transaction, as C<txn_do> does, recording who did it
for the history first. Returns what the code returns, in the same
context.

- who :: Who is doing it, such as C<nss:jdoe>. Optional, undef leaves
C<changed_by> unset.

- code :: Code ref to run inside the transaction. Takes no args.

    my $row = $schema->txn_by( 'nss:jdoe', sub { return $schema->resultset('Slug')->create( { name => 'web' } ) } );

=cut

sub txn_by {
	my ( $self, $who, $code ) = @_;

	return $self->txn_do(
		sub {
			$self->set_changed_by($who) if defined($who);
			return $code->();
		}
	);
} ## end sub txn_by

=head2 save_row

Creates or updates a row in one transaction, recording who did it for
the history, and C<created_by> when creating. Returns the row, reloaded.

- source :: The source name, such as C<ComplianceWaiver>.

- values :: Hash ref of column values. Not changed.

- row :: The row to update, or undef to create one.

- who :: Who is doing it, such as C<nss:jdoe>. Optional.

    my $row = $schema->save_row( 'ComplianceWaiver', $values, undef, 'nss:jdoe' );

=cut

sub save_row {
	my ( $self, $source, $values, $row, $who ) = @_;

	my %columns = %{$values};
	$self->txn_by(
		$who,
		sub {
			if ( defined($row) ) {
				$row->update( \%columns );
			} else {
				$columns{created_by} = $who;
				$row = $self->resultset($source)->create( \%columns );
			}
		}
	);
	$row->discard_changes;

	return $row;
} ## end sub save_row

=head2 remove_row

Deletes a row in one transaction, recording who did it for the history.
Returns nothing.

- row :: The row to delete.

- who :: Who is doing it, such as C<nss:jdoe>. Optional.

    $schema->remove_row( $row, 'nss:jdoe' );

=cut

sub remove_row {
	my ( $self, $row, $who ) = @_;

	$self->txn_by(
		$who,
		sub {
			$row->delete;
		}
	);

	return;
} ## end sub remove_row

=head2 txn_dry_run

Runs code in one transaction, recording who did it for the history, and
for a dry run rolls it all back once the code is done, so what it would
change can be reported without changing anything. Any other error is
rethrown, with the C<{UNKNOWN}: > prefix DBIx::Class may add removed.
Returns nothing.

- who :: Who is doing it, such as C<nss:jdoe>. Optional.

- dry_run :: If true, roll back instead of committing.

- code :: Code ref to run inside the transaction. Takes no args.

    $schema->txn_dry_run( 'nss:jdoe', $opts{dry_run}, sub { $row->delete; push( @removed, $name ); } );

=cut

sub txn_dry_run {
	my ( $self, $who, $dry_run, $code ) = @_;

	my $done = eval {
		$self->txn_by(
			$who,
			sub {
				$code->();
				# Dying rolls back. Caught below.
				die("dry run\n") if $dry_run;
			}
		);
		1;
	};
	# DBIx::Class may rethrow it as "{UNKNOWN}: dry run".
	if ( !$done && "$EVAL_ERROR" !~ /\A(?:\{UNKNOWN\}:\s*)?dry run\b/ ) {
		# The location and newline are kept so die does not add another.
		my $error = $EVAL_ERROR;
		$error =~ s/\A\{UNKNOWN\}:\s*//;
		die($error);
	}

	return;
} ## end sub txn_dry_run

=head2 in_future

Asks PostgreSQL if a time is in the future. Returns 1 if it is, 0 if it
is not, and undef if it is not something PostgreSQL takes as a time.

    my $future = $schema->in_future('2027-01-01');

=cut

sub in_future {
	my ( $self, $time ) = @_;

	return undef if !defined($time) || ref($time);

	return eval {
		$self->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectrow_array( 'SELECT ?::timestamptz > now()', undef, $time );
			}
		);
	};
} ## end sub in_future

=head2 valid_time

Asks PostgreSQL if a string is something it takes as a time. Returns 1
if it is, else 0. Undef and refs are never valid.

    $schema->valid_time('2026-11-01 12:00');    # 1
    $schema->valid_time('yesterday-ish');       # 0

=cut

sub valid_time {
	my ( $self, $time ) = @_;

	return 0 if !defined($time) || ref($time);

	my $valid = eval {
		$self->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectrow_array( 'SELECT ?::timestamptz IS NOT NULL', undef, $time );
			}
		);
	};

	return $valid ? 1 : 0;
} ## end sub valid_time

=head2 epoch_of

Has PostgreSQL turn a time into whole seconds since the epoch. Dies if it
is not something PostgreSQL takes as a time.

    my $epoch = $schema->epoch_of('2026-12-31 00:00+00');    # 1798675200

=cut

sub epoch_of {
	my ( $self, $time ) = @_;

	return $self->storage->dbh_do(
		sub {
			my ( $storage, $dbh ) = @_;
			return $dbh->selectrow_array( 'SELECT floor( extract( epoch FROM ?::timestamptz ) )::bigint',
				undef, $time );
		}
	);
} ## end sub epoch_of

=head1 FUNCTIONS

=head2 stale_class

Returns 1 if a result class C<load_namespaces> found was left behind by
a older install, else 0. C<load_namespaces> looks in every C<@INC> dir,
so a class since deleted from this distro, but still in site_perl, a old
C<blib>, or a tree synced without deleting, is found anyway and becomes
a source for a table that is no longer there. That breaks anything going
through every source, such as pruning history.

A class is stale if either...

- It was loaded from a dir other than the one holding this module's own
result classes.

- It is one of the static inventory table classes, C<Inventory> and the
section in camel case, such as C<InventoryBmcHistory>, now made from
definitions as C<InvArea> ones, see
L<Monitoring::Sneck::DangerNoodle::InventoryTables>. The current ones
are C<InventoryArea*> and C<InventoryTable>.

Takes the source name, such as C<Slug>, the file it was loaded from, as
in C<%INC>, and the dir this module's result classes are in, ending in
C</>.

    my $dir = 'lib/Monitoring/Sneck/DangerNoodle/Schema/Result/';
    stale_class( 'Slug',                $dir . 'Slug.pm', $dir );                   # 0
    stale_class( 'InventoryBmcHistory', $dir . 'InventoryBmcHistory.pm', $dir );    # 1
    stale_class( 'Slug', '/usr/local/lib/perl5/site_perl/Monitoring/Sneck/DangerNoodle/Schema/Result/Slug.pm', $dir );    # 1

=cut

sub stale_class {
	my ( $source_name, $file, $result_dir ) = @_;

	return 1 if index( $file, $result_dir ) != 0;
	return 1 if $source_name =~ /\AInventory/ && $source_name !~ /\AInventory(?:Area|Table\z)/;

	return 0;
}

__PACKAGE__->load_namespaces;

# Drop the sources of result classes left behind by older installs, saying
# so once, as there can be a lot of them.
my $result_dir = $INC{'Monitoring/Sneck/DangerNoodle/Schema.pm'} =~ s{\.pm\z}{/Result/}r;
my @stale;
foreach my $source_name ( __PACKAGE__->sources ) {
	my $loaded_from = $INC{ ( __PACKAGE__->class($source_name) =~ s{::}{/}gr ) . '.pm' };
	next if !defined($loaded_from) || !stale_class( $source_name, $loaded_from, $result_dir );
	push( @stale, $loaded_from );
	__PACKAGE__->unregister_source($source_name);
}
if (@stale) {
	warn(     'ignoring '
			. scalar(@stale)
			. ' stale DangerNoodle result classes from older installs, such as '
			. $stale[0]
			. ", delete them\n" );
}

# The history of each table the dn_history trigger tracks, by source, to
# the column holding the id of the row changed. Their result classes are
# all the same but for the names, so are built rather than written.
my %HISTORY_ID_COLUMNS = (
	ACL              => 'acl_id',
	CmdbSystem       => 'cmdb_system_id',
	ComplianceResult => 'compliance_result_id',
	ComplianceWaiver => 'compliance_waiver_id',
	Cron             => 'cron_id',
	Group            => 'group_id',
	Instance         => 'instance_id',
	InventoryAreaRow => 'inventory_area_row_id',
	Job              => 'job_id',
	ManagedSource    => 'managed_source_id',
	RegistrationKey  => 'registration_key_id',
	Secret           => 'secret_id',
	Slug             => 'slug_id',
	SneckCheck       => 'sneck_check_id',
	Task             => 'task_id',
	Template         => 'template_id',
	UserKey          => 'user_key_id',
	VulnException    => 'vuln_exception_id',
);
foreach my $source ( sort( keys(%HISTORY_ID_COLUMNS) ) ) {
	__PACKAGE__->register_history_class(
		$source . 'History',
		'Monitoring::Sneck::DangerNoodle::Schema::Result::' . $source . 'History',
		__PACKAGE__->source($source)->name . '_history',
		$HISTORY_ID_COLUMNS{$source}
	);
}

# The result classes of inventory types are built from their definitions.
Monitoring::Sneck::DangerNoodle::InventoryTables::register_classes(__PACKAGE__);

1;
