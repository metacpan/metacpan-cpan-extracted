#!/usr/bin/env perl
# Author: Dr Suman Khanal
use v5.36;
use FindBin;
use lib $FindBin::Bin;
use File::Spec;
use Cwd qw(abs_path);
use Getopt::Long qw(GetOptions);
use ReleaseTools qw(metadata documentation_plan changed_files apply_plan);
my ($check,$help);
GetOptions('check'=>\$check,'help'=>\$help) or die "Use --help\n";
die "Unexpected arguments\n" if @ARGV;
if ($help) { say 'Usage: perl maint/update-docs.pl [--check]'; exit }
my $root = abs_path("$FindBin::Bin/..") // die "Cannot resolve distribution root\n";
my $m = metadata($root);
die "Missing current release checklist; use prepare-release.pl or add it explicitly\n"
    unless -f "$root/docs/RELEASE-$m->{MODULE_VERSION}.md";
my @plan = documentation_plan($root,$m);
my @changes = changed_files($root,\@plan);
if ($check) {
    die "Stale generated documentation/workflow:\n".join('',map { "  $_->[0]\n" } @changes)
        if @changes;
    say 'Generated documentation and workflows are current';
} else {
    apply_plan($root,\@plan);
    say "Updated $_->[0]" for @changes;
    say 'Generated documentation and workflows are current' unless @changes;
}
