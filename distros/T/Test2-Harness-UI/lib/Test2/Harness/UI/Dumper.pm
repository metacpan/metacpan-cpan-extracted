package Test2::Harness::UI::Dumper;
use strict;
use warnings;

our $VERSION = '0.001000';

use Test2::Harness::UI::Util qw/format_duration/;
use Test2::Harness::Util::JSON qw/encode_json/;
use Time::HiRes qw/time/;
use Parallel::Runner;
use IO::Compress::Bzip2;

use Object::HashBase qw{
    <config
    <procs
};

my @DUMP_ORDER = qw{
    users
    email
    primary_email
    hosts
    email_verification_codes
    sessions
    session_hosts
    api_keys
    log_files
    projects
    permissions
    runs
    sweeps
    run_fields
    test_files
    jobs
    job_fields
    events
    binaries
    source_files
    source_subs
    coverage_manager
    coverage
    reporting
    resource_batch
    resources
};

sub dump {
    my $self = shift;

    my $start_all = time;
    my $runner    = Parallel::Runner->new($self->{+PROCS});
    my $page_size = $ENV{PAGE_SIZE} // 2000;

    my $orm = $self->config->orm;
    mkdir("./dump") unless -d "./dump";

    my @procs;
    for my $table (@DUMP_ORDER) {
        my ($pk)  = @{$orm->db_map->table($table)->pk};
        my $count = $orm->handle($table)->count;
        my $pages = int(($count + $page_size - 1) / $page_size) || 1;
        my $len   = length($pages);
        my @files = map { "./dump/${table}-" . sprintf("%0${len}d", $_) . ".jsonl.bz2" } 1 .. $pages;
        die "Dump file '$_' already exists!\n" for grep { -e } @files;

        # Each page starts after the last primary key of the page before, so one process writes a table's pages in
        # order.
        my $proc = $runner->run(sub {
            my $rows = $orm->handle($table)->order_by($pk)->limit($page_size);
            my $last;
            for my $page (1 .. $pages) {
                my $file = $files[$page - 1];
                print "$$ $table STARTED ($page/$pages) -> $file\n";
                my $fh = IO::Compress::Bzip2->new($file) or die "Could not open log file: $IO::Compress::Bzip2::Bzip2Error";

                my $start_page = time;
                my @rows       = (defined($last) ? $rows->where({$pk => {'>' => $last}}) : $rows)->all;
                print $fh encode_json($_->export_data), "\n" for @rows;
                $last = $rows[-1]->field($pk) if @rows;

                $fh->close or die "Could not write '$file': $IO::Compress::Bzip2::Bzip2Error";

                print "$$ $table [" . format_duration(time - $start_page) . " / " . format_duration(time - $start_all) . "] ($page/$pages) +" . @rows . "\n";
            }
        });
        push @procs => [$table, $proc] if $proc;
    }

    $runner->finish();

    my @failed = map { $_->[0] } grep { $_->[1]->unix_exit } @procs;
    die "Could not dump table(s): @failed\n" if @failed;

    print "\nCompleted in " . format_duration(time - $start_all) . "\n";
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Dumper - Dump every table of a UI database to compressed JSONL files.

=head1 DESCRIPTION

Writes each table to F<./dump/TABLE-PAGE.jsonl.bz2>, one row per line, for
L<Test2::Harness::UI::Loader> to load into another database of any kind.

=head1 SYNOPSIS

    use Test2::Harness::UI::Dumper;

    Test2::Harness::UI::Dumper->new(config => $config, procs => 4)->dump();

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $dumper->config

Returns the L<Test2::Harness::UI::Config> of the database to dump.

=item $procs = $dumper->procs

Returns how many tables are dumped at once.

=item $dumper->dump()

Dumps every table, in pages of C<$ENV{PAGE_SIZE}> rows (2000 by default),
ordered by primary key. Dies if a page file already exists, or if a table
fails to dump. With C<procs> above 1 it dies after the other tables finish,
naming the tables that failed.

=back

=head1 NOTES

=over 4

=item 1.

Values are written as the database returned them, except UUIDs, which are strings. JSON fields are JSON text.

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
