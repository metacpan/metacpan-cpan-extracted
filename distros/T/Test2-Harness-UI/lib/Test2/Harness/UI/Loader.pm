package Test2::Harness::UI::Loader;
use strict;
use warnings;

our $VERSION = '0.001000';

use Scalar::Util qw/blessed/;
use Test2::Harness::UI::Util qw/format_duration/;
use Test2::Harness::Util::JSON qw/decode_json/;
use Time::HiRes qw/time/;
use Parallel::Runner;
use IO::Uncompress::Bunzip2;

use Object::HashBase qw{
    <config
    <procs
};

# The tables of a set are loaded at once, so each table's foreign keys point only at earlier sets.
my @LOAD_ORDER = (
    [qw/users hosts sessions log_files test_files source_files source_subs coverage_manager/],
    [qw/email api_keys projects/],
    [qw/primary_email email_verification_codes session_hosts permissions runs/],
    [qw/sweeps run_fields jobs resource_batch/],
    [qw/job_fields events coverage resources/],
    [qw/binaries reporting/],
);

# Rows per insert_many() call when duplicates are not ignored.
use constant LOAD_CHUNK => 1000;

# The identity counters that SQLite fills by trigger, each from a helper table that the dialect names.
my %SQLITE_COUNTERS = (runs => 'run_ord', events => 'insert_ord');

my %VALID = map {
    map { ($_ => 1) }
        @{$_}
} @LOAD_ORDER;

sub load {
    my $self = shift;

    my $start_all = time;

    my %todo;
    my %seq;

    opendir(my $dh, './dump') or die "Could not open dump dir: $!";
    for my $file (sort readdir($dh)) {
        next unless $file =~ m/^(.+)-(\d+)\.jsonl\.bz2$/;
        my ($type, $seq) = ($1, $2);
        die "'$type' is not a valid type.\n" unless $VALID{$type};
        $seq{$type}++;
        die "Expected $seq{$type} got $seq.\n" unless $seq =~ m/^0+$/ or int($seq) eq $seq{$type};
        push @{$todo{$type} //= []} => "./dump/$file";
    }

    my $orm = $self->config->orm;

    my $s = 0;
    for my $set (@LOAD_ORDER) {
        my $start_set = time;
        $s++;
        print "\n== START SET $s ==\n\n";
        my $runner = Parallel::Runner->new($self->{+PROCS});
        my @procs;

        for my $table (@$set) {
            my $fields = $orm->db_map->table($table)->fields;
            my @binary = grep { ($fields->{$_}->{affinity} // '') eq 'binary' } keys %$fields;

            my $i = 0;
            for my $file (@{$todo{$table} //= []}) {
                $i++;
                my $pageinfo = "$i/" . scalar(@{$todo{$table}});
                my $proc     = $runner->run(sub {
                    my $start = time;
                    print "$$ $table STARTED ($pageinfo) <- $file\n";
                    my $fh = IO::Uncompress::Bunzip2->new($file) or die "Could not open log file: $IO::Uncompress::Bunzip2::Bunzip2Error";

                    my $count = 0;
                    my @rows;
                    while (my $line = <$fh>) {
                        chomp($line);
                        $count++;

                        my $row = decode_json($line);

                        # Bytes read back from JSON may carry the UTF-8 flag, and must be sent as bytes.
                        utf8::downgrade($row->{$_}) for grep { defined $row->{$_} } @binary;

                        unless ($ENV{IGNORE_DUPLICATES}) {
                            push @rows => $row;
                            next if @rows < LOAD_CHUNK;
                            $orm->insert_many($table => \@rows, void => 1);
                            @rows = ();
                            next;
                        }

                        # Row by row, so only the duplicate row is skipped.
                        my $ok  = eval { $orm->insert($table => $row); 1 };
                        my $err = $@;
                        next if $ok;

                        next if $self->_is_duplicate($err);

                        die $err;
                    }

                    $orm->insert_many($table => \@rows, void => 1) if @rows;

                    print "$$ $table [" . format_duration(time - $start) . " / " . format_duration(time - $start_all) . "] ($pageinfo) +$count\n";
                });
                push @procs => [$file, $proc] if $proc;
            }
        }

        $runner->finish();

        my @failed = map { $_->[0] } grep { $_->[1]->unix_exit } @procs;
        die "Could not load: @failed\n" if @failed;
        print "\n== END SET $s " . format_duration(time - $start_set) . " / " . format_duration(time - $start_all) . "==\n";
    }

    $self->_advance_counters($orm);

    print "\nCompleted in " . format_duration(time - $start_all) . "\n";
}

# Loaded rows carry their own run_ord and insert_ord, which the database's counters do not see. Move each counter
# past the highest loaded value so the next insert does not repeat one. MySQL and MariaDB do this by themselves.
sub _advance_counters {
    my $self = shift;
    my ($orm) = @_;

    my $dialect = $orm->connection->dialect;
    my $dbh     = $orm->connection->dbh;

    if ($dialect->isa('DBIx::QuickORM::Dialect::PostgreSQL')) {
        my $columns = $dbh->selectall_arrayref(<<'        EOT');
            SELECT table_name, column_name
              FROM information_schema.columns
             WHERE table_schema = current_schema()
               AND (is_identity = 'YES' OR column_default LIKE 'nextval(%')
        EOT

        for my $col (@$columns) {
            my ($table, $field) = map { $dbh->quote_identifier($_) } @$col;
            $dbh->do("SELECT setval(pg_get_serial_sequence(?, ?), MAX($field)) FROM $table", undef, $table, $col->[1]);
        }
    }
    elsif ($dialect->isa('DBIx::QuickORM::Dialect::SQLite')) {
        # Inserting the highest loaded value into the helper table raises its AUTOINCREMENT mark, which numbers the
        # next row.
        for my $table (sort keys %SQLITE_COUNTERS) {
            my $field = $SQLITE_COUNTERS{$table};
            my $seq   = $dbh->quote_identifier($dialect->identity_helper_table($table, $field));
            $dbh->do(qq{INSERT INTO $seq ("n") SELECT MAX("$field") FROM "$table" HAVING MAX("$field") IS NOT NULL});
            $dbh->do(qq{DELETE FROM $seq});
        }
    }

    return;
}

sub _is_duplicate {
    my $self = shift;
    my ($err) = @_;

    return 0 unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
    return ($err->kind // '') eq 'unique_violation' ? 1 : 0;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Loader - Load the files L<Test2::Harness::UI::Dumper> wrote into a UI database.

=head1 DESCRIPTION

Reads F<./dump/TABLE-PAGE.jsonl.bz2> and inserts the rows, table by table, so
that each row's foreign keys are loaded before it. The database may be of a
different kind than the one dumped.

=head1 SYNOPSIS

    use Test2::Harness::UI::Loader;

    Test2::Harness::UI::Loader->new(config => $config, procs => 4)->load();

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $loader->config

Returns the L<Test2::Harness::UI::Config> of the database to load into.

=item $procs = $loader->procs

Returns how many processes load pages at once.

=item $loader->load()

Loads every page in F<./dump>. Dies if a row fails to insert,
unless C<$ENV{IGNORE_DUPLICATES}> is set and the row is already there.
With C<procs> above 1 it dies once the other pages of the same set of tables
finish, naming the files that failed. Afterward new runs and events are
numbered after the loaded ones.

=back

=head1 NOTES

=over 4

=item 1.

With C<IGNORE_DUPLICATES>, rows are inserted one at a time, and a row is skipped if it breaks a unique key, on every supported database. Otherwise they are inserted 1000 at a time.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
