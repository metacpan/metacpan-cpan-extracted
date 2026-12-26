#!/usr/bin/env perl
use strict;
use warnings;
use autodie;
use feature 'say';

# ------------------------------------------------------------
# make_release.pl — automate a CPAN release for FASTX-Reader
#
#   1. Verifies the version was bumped (compares git tag vs $VERSION)
#   2. Checks that Changes has an entry for the new version
#   3. Ensures working tree is clean
#   4. Builds and tests with dzil
#   5. Tags and pushes (triggers the GitHub Actions release workflow)
# ------------------------------------------------------------

my $module = 'lib/FASTX/Reader.pm';
my $changes_file = 'Changes';

# ---- Extract version from module -------------------------------------------
sub module_version {
    open my $fh, '<', $module;
    while (<$fh>) {
        if (/\$FASTX::Reader::VERSION\s*=\s*'([^']+)'/) {
            return $1;
        }
    }
    die "Could not find \$FASTX::Reader::VERSION in $module\n";
}

# ---- Find latest Changes entry ----------------------------------------------
sub changes_version {
    open my $fh, '<', $changes_file;
    while (<$fh>) {
        next if /^\s*$/ || /^#/ || /^This is/ || /^Some APIs/ || /^Version/;
        if (/^(\S+)/) {
            return $1;
        }
    }
    die "Could not find any version entry in $changes_file\n";
}

# ---- Checks -----------------------------------------------------------------
my $version   = module_version();
my $changes_v = changes_version();

say "Module version: $version";
say "Changes entry:  $changes_v";

if ($version ne $changes_v) {
    die "Version mismatch:\n  $module:       $version\n  $changes_file: $changes_v\n";
}

# Make sure the version tag doesn't already exist
my $tag = "v$version";
if (system("git rev-parse --verify refs/tags/$tag >/dev/null 2>&1") == 0) {
    die "Tag '$tag' already exists locally.\n";
}

# Check for uncommitted changes
my $git_status = `git status --porcelain`;
if ($git_status =~ /\S/) {
    print "Uncommitted changes:\n$git_status\n";
    die "Working tree is dirty. Commit or stash before releasing.\n";
}

# ---- Build & test -----------------------------------------------------------
say "\n--- Building distribution ---";
system("dzil build") && die "dzil build failed\n";

say "\n--- Running tests ---";
system("dzil test") && die "dzil test failed\n";

# ---- Tag & push -------------------------------------------------------------
say "\n--- Tagging $tag ---";
system("git tag $tag") && die "git tag failed\n";
system("git push origin master")     && die "git push failed\n";
system("git push origin $tag")       && die "git push tag failed\n";

say "\nRelease $tag pushed. GitHub Actions will now build and upload to PAUSE.";
