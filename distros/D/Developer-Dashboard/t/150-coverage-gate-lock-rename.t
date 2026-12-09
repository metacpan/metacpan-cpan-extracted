#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Test::More;
use Capture::Tiny qw(capture_merged);
use Cwd qw(getcwd);
use Fcntl qw(:flock);
use File::Spec;
use File::Copy ();
use File::Path ();
use File::Temp qw(tempdir);

# A lock is only a mutex if every contender agrees on its name. When the gate's
# lock was renamed from one fixed path to one named after the database, gates
# already running still guarded the old name - so the two populations were each
# internally exclusive and mutually invisible, and four of them ran against one
# cover_db at once, each deleting the others' data.
#
# The bridge is that a gate on the DEFAULT database takes both names. This file
# holds only the old name, the way a pre-rename gate does, and requires the
# current gate to refuse.

my $source = File::Spec->catfile( getcwd(), 't', 'lib', 'Local', 'CoverageGate.pm' );

# Devel::Cover is an optional development tool, not a declared runtime dependency.
# Without it the gate takes a different and correct path - it reports that
# Devel::Cover::DB::IO could not be loaded - so this file's subject cannot be
# measured at all, and its assertions would report an environmental gap as a
# defect. The guard sits BEFORE any plan is declared: t/151 previously died after
# 3 of a planned 9, and "Bad plan. You planned 9 tests but ran 3" cannot tell a
# reader which assertions were unmet and which were never attempted. Gated by
# t/170-optional-tooling-skips.t, because CI carries Devel::Cover and would never
# notice this guard being removed.
# This guard runs FIRST, before the gate-presence guard below: a tree can lack
# both at once (a release tarball ships no t/lib gate modules, and a minimal
# host has no Devel::Cover), and the skip reason must name Devel::Cover
# whenever it is the missing piece, because that is the gap a reader can act
# on. The gate-presence guard runs second and names the gate when
# Devel::Cover is present but the gate itself is not.
plan skip_all => 'Devel::Cover is not installed, so the coverage gate cannot be exercised'
  if !eval { require Devel::Cover::DB::IO; 1 };

plan skip_all => "the coverage gate is not present at $source" if !-f $source;

# The behaviour under test is about the DEFAULT database - the only one that ever
# had a legacy lock name - so the test cannot simply pass --database and step out
# of the way. Instead it gives the gate a repository of its own: the gate
# resolves its root from its own location and chdirs there, so a copy of the
# module under a throwaway t/lib/Local makes 'cover_db', '.cover_db.lock' and
# '.coverage-gate.lock' all resolve inside that directory. The checker the gate
# requires from its own directory is copied beside it.
#
# The earlier version contended for the real repository lock and skipped itself
# whenever a gate was running. On this host that is almost always, so the one test
# that proves the bridge works was silently absent precisely when gates were
# running - which is the only time the bridge matters. A test that stands aside
# whenever the situation it describes is happening is not a test.
my $repository = tempdir( CLEANUP => 1 );
my $fixture_local = File::Spec->catdir( $repository, 't', 'lib', 'Local' );
File::Path::make_path($fixture_local);

for my $name (qw(CoverageGate.pm CoverageChecker.pm)) {
    my $from = File::Spec->catfile( getcwd(), 't', 'lib', 'Local', $name );
    my $to   = File::Spec->catfile( $fixture_local, $name );
    File::Copy::copy( $from, $to ) or die "cannot copy $name: $!";
}

# The module form expands the named test path before it reaches the lock, so
# the fixture carries one inert test file for the expansion to find; the
# refusal under test happens before any suite runs, so it never executes.
my $fixture_test = File::Spec->catfile( $repository, 't', '00-load.t' );
open my $tfh, '>', $fixture_test or die "cannot write $fixture_test: $!";
print {$tfh} "use Test::More; ok(1, 'fixture'); done_testing();\n";
close $tfh;

my $legacy = File::Spec->catfile( $repository, '.coverage-gate.lock' );

open my $held, '+>>', $legacy or die "cannot open $legacy: $!";

# Nothing else can hold this: it is inside a directory created moments ago. A
# refusal here means the locking is broken, so it must be fatal rather than a
# skip that would quietly report zero tests as success.
flock $held, LOCK_EX | LOCK_NB
    or die "cannot take a private legacy lock at $legacy: $!";

plan tests => 5;

truncate $held, 0;
seek $held, 0, 0;
print {$held} "$$\n";
$held->flush if $held->can('flush');

# Purpose: run the gate and collect what it said and how it ended.
# Input: the argument list.
# Output: the exit status and the combined output.
sub run_gate {
    my @arguments = @_;

    # List-form system through capture_merged: no shell is involved, so no
    # quoting of the gate path is needed. The old qx{} form built the command
    # with quotemeta, which cmd.exe on Windows does not unescape - perl then
    # received the literal doubled-backslash path and refused it with EINVAL.
    # The child loads the fixture's own copy of Local::CoverageGate and exits
    # with main()'s return, so the gate it runs grades the throwaway tree.
    my $tlib = File::Spec->catdir( $repository, 't', 'lib' );
    my ( $output, $status ) = capture_merged {
        system $^X, '-I', $tlib, '-MLocal::CoverageGate', '-e',
          'exit Local::CoverageGate::main(@ARGV)', '--', @arguments
    };

    return ( defined $output ? $output : '', $status >> 8 );
}

# Feature: a rename does not open a window in which the lock stops working.
# Scenario: a gate from before the rename holds the old name; a gate from after
# it starts on the same default database.
{
    my ( $output, $status ) = run_gate('t/00-load.t');

    is( $status, 4, 'a gate started after the rename is refused by one started before it' );
    like( $output, qr/refusing to run/, 'it refuses in words as well as in its exit code' );
    like( $output, qr/\Q$legacy\E/, 'it names the legacy lock, so the conflict is not a mystery' );
    like( $output, qr/pid $$\b/, 'it names the process holding that lock' );
}

# Scenario: a run with its own database never contended for the legacy name, so
# demanding it would refuse a run that conflicts with nothing - which is exactly
# the fault DD-526 was fixed to avoid, and it must not come back through the
# bridge.
{
    my $elsewhere = File::Temp::tempdir( CLEANUP => 1 );
    my ( undef, $status ) = run_gate( '--database', File::Spec->catdir( $elsewhere, 'cover_db' ), '--dry-run' );

    isnt( $status, 4, 'a run with its own database is not refused by the legacy lock it never shared' );
}

__END__

=head1 NAME

150-coverage-gate-lock-rename.t - prove the lock rename left no window in which
two gates can run

=head1 PURPOSE

Show that a gate holding only the pre-rename lock name still refuses a gate
started from the current gate, and that bridging the two names does not refuse
runs which never shared a database.

=head1 WHY IT EXISTS

DD-526 gave the gate a lock. A later commit renamed that lock from one fixed
repository-wide path to one named after the database it guards, which was the
right design and was also, for the duration of the changeover, a period in which
the lock did not work at all: processes started before the rename guarded the old
name and processes started after it guarded the new one, so the two groups were
mutually invisible. Four gates ran against one C<cover_db> as a result, each
deleting the others' accumulated data and each on course to report a number that
described nothing.

The general rule is worth more than the incident. A lock is only a mutex if every
contender agrees on its name, so renaming one is never a pure refactor - during
the changeover, old and new are unsynchronised by construction. The fix is to hold
both names for one release.

A second property was found at the same time and is recorded in the gate
alongside the constant: an C<flock>'s identity is an inode, not a path, so
deleting a lock file silently revokes exclusion for every process still holding
it. That is why nothing here unlinks these files.

=head1 WHEN TO USE

Run it while both names are still held, and delete it in the same change that
retires C<LEGACY_GATE_LOCK> - it is transitional by design, and a test for a
bridge that no longer exists is worse than no test.

It skips when a real gate holds the legacy lock, because on this project that is
a genuine run which must not be disturbed.

=head1 HOW TO USE

    prove -lv t/150-coverage-gate-lock-rename.t

=head1 WHAT USES IT

The full suite via C<prove -lr t>, the all-metric coverage gate, and the CI
workflow that runs both.

=head1 EXAMPLES

The pre-rename gate is impersonated rather than resurrected, since the old script
no longer exists to run. What made those processes exclusive was nothing more
than an C<flock> on a particular path, so holding that path reproduces them
exactly:

    open my $held, '+>>', $legacy;
    flock $held, LOCK_EX | LOCK_NB;
    print {$held} "$$\n";

    my ( $output, $status ) = run_gate('t/00-load.t');
    is( $status, 4, '...' );

The second scenario is the one that stops the fix over-reaching. Taking the
legacy lock for every run, rather than only for the default database, would
refuse runs that conflict with nothing - reintroducing the self-refusal bug that
made the gate unable to pass its own suite.

=cut
