package Test2::Harness::UI::Manual::IndexMigration;
use strict;
use warnings;

our $VERSION = '0.001001';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Manual::IndexMigration - Tailor the index upgrade SQL to a long-lived database.

=head1 DESCRIPTION

How to bring the indexes of a long-lived yath-ui database up to the current
schema without duplicates or failed statements. Such a database often has
indexes an admin added by hand, or indexes an older release made under other
names. The upgrade SQL under F<schema/changes/> is bare C<CREATE INDEX>
statements, so applied as it is, it adds duplicates or stops at a name already
in use. Instead, you check the database, decide per finding, and apply SQL
written for that database.

=head1 SYNOPSIS

=for highlighter language=bash

    # 1. Check, with a user that can only read
    yath-ui-index-check.pl 'dbi:MariaDB:database=yath_ui;host=db.example.com' reader "$PASSWORD" > index-check.txt

    # 2. Write and review migration.sql (see below), then apply it with your DBA
    mysql yath_ui < migration.sql

    # 3. Check again
    yath-ui-index-check.pl 'dbi:MariaDB:database=yath_ui;host=db.example.com' reader "$PASSWORD"

=for highlighter language=text

    yath-ui index check, MySQL database. Read only, nothing was changed.
    21 of 25 indexes the schema declares are present under their own name.

    Present under another name (rename candidates): 1
      runs.run_status (status) is runs.my_run_status (status)

    Covered by a longer index (counts as present): 1
      reporting.reporting_job (job_key) is covered by reporting.reporting_job_run (job_key, run_id)

    Missing: 1
      run_fields.run_fields_name (name)

    Name clashes (our name, other columns): 1
      runs.run_added (added) but the database has runs.run_added (added, status)

    Duplicates (same columns twice): 1
      jobs.dup_job_file (test_file_id) and jobs.job_file (test_file_id)

    -- Suggested SQL for this database. Review it before running it. Nothing here was run.
    ...

=for highlighter language=sql

    -- migration.sql for yath_ui, from index-check.txt of 2026-12-07
    -- Rename: same columns, so later upgrade SQL that names the index still works
    ALTER TABLE `runs` RENAME INDEX `my_run_status` TO `run_status`;
    -- Add: build it without blocking writes
    CREATE INDEX `run_fields_name` ON `run_fields` (`name`) ALGORITHM=INPLACE LOCK=NONE;
    -- Skipped: reporting.reporting_job, covered by reporting_job_run

=head1 DECIDING PER FINDING

=over 4

=item * Present under another name: rename it to our name, or skip it to keep yours. The UI never uses index names, but later upgrade SQL and this guide refer to them.

=item * Covered by a longer index: skip it. The longer index serves the same queries.

=item * Missing: add it.

=item * Name clash: our name is taken by an index on other columns. Rename or drop that index, or create ours under another name.

=item * Duplicates: two indexes on the same columns. Dropping one saves space and write time, and is optional.

=back

For each upgrade script you want to apply, keep only the statements the
database does not already cover. The check compares only the indexes the
schema declares. It does not declare two optional indexes: C<events
(job_key, insert_ord)> in F<event_poll_indexes/> and C<run_fields (name, raw)>
in F<run_field_filter_indexes/>. Before adding either, look for an index on the
same leading columns of that table (C<SHOW INDEX FROM events> or C<SHOW INDEX
FROM run_fields> on MySQL, C<\d events> or C<\d run_fields> in C<psql>).

=head1 WRITING AND APPLYING THE MIGRATION

=over 4

=item 1.

Start from the suggested SQL the check prints. Give each statement a comment
saying what it does and why.

=item 2.

Review it with your DBA, and note which statements touch large tables.

=item 3.

Apply it to a copy of the database first, when you have one.

=item 4.

Apply it at a quiet time. On MySQL 8 and MariaDB, end C<CREATE INDEX> with
C<ALGORITHM=INPLACE LOCK=NONE>. The server then builds the index without
blocking writes, or refuses rather than locking. On PostgreSQL, use
C<CREATE INDEX CONCURRENTLY>, outside a transaction. Renames change only metadata and are quick.

=item 5.

Run the check again. Only the findings you chose to keep should remain.

=back

=head1 USING AN AI AGENT

=for highlighter language=bash

    SHARE=$(perl -MFile::ShareDir=dist_dir -e 'print dist_dir(q{Test2-Harness-UI})')
    ls "$SHARE/skills/yath-ui-index-migration/SKILL.md"

F<skills/yath-ui-index-migration/SKILL.md> in the installed share directory
is this procedure written for an AI agent, with its safety rules. The agent
works from the check's output, proposes SQL for you to review, and never runs
anything against your database. Point your agent at that file, or install it
where your agent finds skills.

=head1 SEE ALSO

L<Test2::Harness::UI::Manual::Upgrading>, for the upgrade SQL and what each
script does.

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
