package Monitoring::Sneck::DangerNoodle::Prune;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                          qw(-no_match_vars);
use File::Path                                       qw(remove_tree);
use Monitoring::Sneck::DangerNoodle::Inventory       ();
use Monitoring::Sneck::DangerNoodle::InventoryTables ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Prune - removes old jobs, history, and the like

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Prune;

    my $prune = Monitoring::Sneck::DangerNoodle::Prune->new( dn => $dn );

    my $pruned = $prune->run;
    # { jobs => 12, tasks => 340, history => 9001, inventory => 3, sneck => 0,
    #   scores => 41, waivers => 1, regkeys => 0 }

=head1 DESCRIPTION

Each type is kept for the number of days in its config setting, 365 by
default. 0 keeps it forever.

- prune_jobs :: Jobs that are done or matched nothing, counted from when
they last changed, along with their tasks and saved output. A job
chain, see L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>, is only
pruned as a whole, once every job of it is done and past this, so its
links never lose the jobs before them.

- prune_history :: Rows in every history table, counted from when the
change was made.

- prune_inventory :: Inventory items no longer present, counted from
when they were removed.

- prune_sneck :: Sneck checks and compliance results no longer
reported, counted from when they were removed.

- prune_scores :: Compliance score snapshots, counted from when they
were taken. The newest overall and per framework snapshot of each
instance is always kept, so the current score is never lost.

- prune_waivers :: Central waivers, counted from when they expired.

- prune_regkeys :: Registration keys, counted from when they expired,
or for used up keys, from when they last changed.

The access log is pruned by the endpoint itself, as set via
C<prune_access_log>. See L<Monitoring::Sneck::DangerNoodle::Web::AccessLog>.

The history of a inventory type with C<keep_days>, its own or from
C<inventory_history> in the config, is pruned by that instead of
C<prune_history>, even if that is 0.

Deleting rows does not add them to the history tables. Each type is
pruned in its own transaction, so one failing does not stop the rest.

=head1 METHODS

=head2 new

- dn :: A L<Monitoring::Sneck::DangerNoodle> object, for the config,
schema, and where results are saved.

=cut

# The types pruned by run, in order, with the config setting for each.
our @TYPES = qw(jobs history inventory sneck scores waivers regkeys);

# How each type but jobs is pruned, by _prune_rows. One with sources
# deletes the rows matching where from the tables of the result classes
# matching that regex, or those a code ref gives. One with sql runs that statement. The days kept
# is bound to each ? in them.
my $REMOVED = 'NOT present AND removed_at < now() - make_interval( days => ? )';
my %PRUNES  = (
	# Every history table, from when the change was made.
	history => { sources => qr/History\z/, where => '"time" < now() - make_interval( days => ? )' },
	# The table of every inventory section, and inventory_area_rows, but
	# those of one row a instance, such as system, which are never removed.
	inventory => {
		sources => sub {
			return (
				'InventoryAreaRow',
				map { $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$_}{source} }
					grep {
						   !$Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$_}{single}
						&& !$Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$_}{oslvm}
				}
					keys(%Monitoring::Sneck::DangerNoodle::Inventory::TYPES)
			);
		},
		where => $REMOVED
	},
	sneck => { sources => qr/\A(?:SneckCheck|ComplianceResult)\z/, where => $REMOVED },
	# Keeps the newest snapshot of each instance and framework, the
	# overall score being the one with a NULL framework.
	scores => {
		sql => q{DELETE FROM compliance_scores s WHERE s."time" < now() - make_interval( days => ? )
			AND s.id <> ( SELECT max(n.id) FROM compliance_scores n
				WHERE n.instance_id = s.instance_id AND n.framework IS NOT DISTINCT FROM s.framework )},
	},
	# Results pointing at a waiver have already had it removed when it
	# expired, and waiver_id is ON DELETE SET NULL regardless.
	waivers => { sql => q{DELETE FROM compliance_waivers WHERE "until" < now() - make_interval( days => ? )} },
	# Expired, or used up and not changed since.
	regkeys => {
		sql => q{DELETE FROM registration_keys WHERE expire < now() - make_interval( days => ? )
			OR ( remaining = 0 AND mtime < now() - make_interval( days => ? ) )},
	},
);

sub new {
	my ( $blank, %opts ) = @_;

	if ( !defined( $opts{dn} ) ) {
		die('"dn" not specified');
	}

	my $self = { dn => $opts{dn} };
	bless $self;

	return $self;
} ## end sub new

=head2 run

Prunes every type with a setting over 0. Returns a hash ref of counts of
what was removed, keyed by C<jobs>, C<tasks>, C<history>, C<inventory>,
C<sneck>, C<scores>, C<waivers>, and C<regkeys>. Types that failed are
listed in C<errors>, a hash ref of type to error.

    my $pruned = $prune->run;

=cut

sub run {
	my ($self) = @_;

	# so the tables of area sections are known, see
	# Monitoring::Sneck::DangerNoodle::Sections
	require Monitoring::Sneck::DangerNoodle::Sections;
	Monitoring::Sneck::DangerNoodle::Sections::refresh( $self->{dn}->schema );

	my %pruned;
	foreach my $type (@TYPES) {
		my $days = $self->{dn}->config->{ 'prune_' . $type };
		# history goes on, as a inventory type may keep its own for less
		next if !$days && $type ne 'history';
		my $counts = eval { $type eq 'jobs' ? $self->_prune_jobs($days) : $self->_prune_rows( $type, $days ) };
		if ($EVAL_ERROR) {
			my $error = $EVAL_ERROR;
			$error =~ s/\n+\z//;
			$pruned{errors}{$type} = $error;
			next;
		}
		foreach my $count_key ( keys( %{$counts} ) ) {
			$pruned{$count_key} = $counts->{$count_key};
		}
	} ## end foreach my $type (@TYPES)

	return \%pruned;
} ## end sub run

# _prune_jobs
#
# Deletes jobs that are done or matched nothing and have not changed in
# the given number of days, then removes the saved output of their tasks.
# Tasks go with the jobs via ON DELETE CASCADE. A job in a chain is only
# deleted along with the rest of it, once all of it would be.
#
# Args...
#   - days :: Days to keep them for.
#
# Returns a hash ref with jobs and tasks, the counts deleted.
#
# Example...
#   $self->_prune_jobs(365);    # { jobs => 12, tasks => 340 }
sub _prune_jobs {
	my ( $self, $days ) = @_;

	my ( $job_count, @tasks );
	$self->_txn(
		sub {
			my ($dbh) = @_;
			my $job_ids = $dbh->selectcol_arrayref(
				q{SELECT j.id FROM jobs j WHERE j.state IN ('done', 'no_targets')
				AND j.mtime < now() - make_interval( days => ? )
				AND ( j.chain_head_id IS NULL OR NOT EXISTS (
					SELECT 1 FROM jobs o WHERE o.chain_head_id = j.chain_head_id
						AND ( o.state NOT IN ('done', 'no_targets') OR o.mtime >= now() - make_interval( days => ? ) )
				) ) FOR UPDATE}, undef, $days, $days
			);
			@tasks
				= @{ $dbh->selectall_arrayref( 'SELECT job_id, id FROM tasks WHERE job_id = ANY (?)', undef, $job_ids )
				};
			$job_count = $dbh->do( 'DELETE FROM jobs WHERE id = ANY (?)', undef, $job_ids ) + 0;
			return;
		}
	);

	# Only once the rows are gone, so a failed delete keeps the output.
	foreach my $task (@tasks) {
		remove_tree( $self->{dn}->results_dir( @{$task} ) );
	}

	return { jobs => $job_count, tasks => scalar(@tasks) };
} ## end sub _prune_jobs

# _prune_rows
#
# Prunes one of the types in %PRUNES, in one transaction. The history of a
# inventory section with keep_days, see SECTIONS in
# Monitoring::Sneck::DangerNoodle::Inventory, or set in inventory_history
# in the config, is kept for that many days instead.
#
# Args...
#   - type :: The type, a key of %PRUNES, such as history.
#   - days :: Days to keep its rows for, 0 for forever.
#
# Returns a hash ref of the type to the rows deleted.
#
# Example...
#   $self->_prune_rows( 'history', 365 );    # { history => 9001 }
sub _prune_rows {
	my ( $self, $type, $days ) = @_;

	my $prune  = $PRUNES{$type};
	my $schema = $self->{dn}->schema;
	my @tables;
	if ( defined( $prune->{sources} ) ) {
		my @sources
			= ref( $prune->{sources} ) eq 'CODE'
			? $prune->{sources}->()
			: grep { $_ =~ $prune->{sources} } $schema->sources;
		@tables = sort( map { $schema->source($_)->name } @sources );
	}
	my %table_days;
	if ( $type eq 'history' ) {
		my $definitions = Monitoring::Sneck::DangerNoodle::InventoryTables::definitions();
		foreach my $inventory_type ( keys( %{$definitions} ) ) {
			my $settings = Monitoring::Sneck::DangerNoodle::Inventory::history_settings( $inventory_type,
				$self->{dn}->config->{inventory_history} );
			next if !defined( $settings->{keep_days} );
			$table_days{ $definitions->{$inventory_type}{table} . '_history' } = $settings->{keep_days};
		}
	}

	my $deleted = $self->_txn(
		sub {
			my ($dbh) = @_;
			# each a statement and the days bound to its ?s
			my @statements;
			if ( defined( $prune->{sql} ) ) {
				push( @statements, [ $prune->{sql}, $days ] );
			}
			foreach my $table (@tables) {
				my $table_days = $table_days{$table} // $days;
				next if !$table_days;
				push( @statements,
					[ 'DELETE FROM ' . $dbh->quote_identifier($table) . ' WHERE ' . $prune->{where}, $table_days ]
				);
			}
			my $total = 0;
			foreach my $statement (@statements) {
				my ( $sql, $statement_days ) = @{$statement};
				$total += $dbh->do( $sql, undef, ($statement_days) x ( $sql =~ tr/?// ) );
			}
			return $total;
		}
	);

	return { $type => $deleted + 0 };
} ## end sub _prune_rows

# _txn
#
# Runs code in a transaction with dangernoodle.prune set, so the history
# triggers skip the rows deleted, and changed_by set to prune.
#
# Args...
#   - code :: Code ref called with the DBI handle.
#
# Returns what the code returns, as a scalar. Dies if the code dies, after
# rolling back.
#
# Example...
#   my $count = $self->_txn( sub { my ($dbh) = @_; return $dbh->do('DELETE FROM ...'); } );
sub _txn {
	my ( $self, $code ) = @_;

	my $schema = $self->{dn}->schema;

	return $schema->txn_by(
		'prune',
		sub {
			return $schema->storage->dbh_do(
				sub {
					my ( $storage, $dbh ) = @_;
					$dbh->do(q{SELECT set_config('dangernoodle.prune', '1', true)});
					return scalar( $code->($dbh) );
				}
			);
		}
	);
} ## end sub _txn

1;
