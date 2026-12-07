#!/usr/bin/env perl
# Author: Dr Suman Khanal
use v5.36;
use FindBin;
use lib $FindBin::Bin;
use File::Spec;
use Cwd qw(abs_path);
use Getopt::Long qw(GetOptions);
use POSIX qw(strftime);
use version ();
use ReleaseTools qw(read_file metadata documentation_plan render apply_plan changed_files);
my ($target,$dry,$date,$help);
GetOptions('version=s'=>\$target,'dry-run'=>\$dry,'date=s'=>\$date,'help'=>\$help)
    or die "Use --help\n";
die "Unexpected arguments\n" if @ARGV;
if ($help) {
    say 'Usage: perl maint/prepare-release.pl --version 0.81 [--dry-run] [--date YYYY-MM-DD]';
    exit;
}
die "Require --version with two-place decimal format (for example 0.81)\n"
    unless defined($target) && $target =~ /\A(?:0|[1-9]\d*)\.\d{2}\z/ &&
        version::is_strict($target);
my $root = abs_path("$FindBin::Bin/..") // die "Cannot resolve distribution root\n";
my $current = metadata($root);
die "New version must be higher than $current->{MODULE_VERSION}\n"
    unless version->parse($target) > version->parse($current->{MODULE_VERSION});
$date //= strftime('%Y-%m-%d',localtime);
die "Invalid release date\n" unless $date =~ /\A(\d{4})-(\d{2})-(\d{2})\z/;
my ($year,$month,$day) = ($1+0,$2+0,$3+0);
my @days = (31,28+($year%4 == 0 && ($year%100 != 0 || $year%400 == 0)),31,30,31,30,31,31,30,31,30,31);
die "Invalid release date\n" unless $year >= 1970 && $month >= 1 && $month <= 12 &&
    $day >= 1 && $day <= $days[$month-1];
my $changes = read_file("$root/Changes");
my $number = qr/(?:0|[1-9]\d*)\.\d+(?:_\d+)?/;
my $heading = qr/^$number(?:[ \t]+\d{4}-\d{2}-\d{2})?[ \t]*$/m;
for my $old ($changes =~ /^($number)(?:[ \t]+\d{4}-\d{2}-\d{2})?[ \t]*$/mg) {
    die "Version must exceed recorded release $old\n"
        unless version->parse($target) > version->parse($old);
}
my ($notes,$history) = $changes =~ /\AUnreleased[ \t]*\n(.*?)($heading.*)\z/ms;
die "Changes must start with Unreleased followed by release history\n" unless defined $history;
$notes =~ s/\A\s*\n//; $notes =~ s/\s+\z//;
die "Write actual release notes under Unreleased first\n" unless $notes =~ /\S/;
my $checklist = "docs/RELEASE-$target.md";
die "Refusing to overwrite existing $checklist\n" if -e "$root/$checklist" || -l "$root/$checklist";
my $source = read_file("$root/lib/Math/Rmath.pm");
$source =~ s/^our \$VERSION = '[^']+';$/our \$VERSION = '$target';/m
    or die "Cannot replace authoritative VERSION\n";
my $m = metadata($root,$target);
$m->{RELEASE_DATE} = $date;
my @plan = (
    ['lib/Math/Rmath.pm',$source],
    ['Changes',"Unreleased\n\n$target  $date\n$notes\n\n$history"],
    [$checklist,render(read_file("$root/maint/templates/release-checklist.md.in"),$m)],
    documentation_plan($root,$m),
);
my $manifest = read_file("$root/MANIFEST");
$manifest .= "\n" unless $manifest =~ /\n\z/;
$manifest .= "$checklist\n" unless $manifest =~ /^\Q$checklist\E(?:\s|$)/m;
push @plan,['MANIFEST',$manifest];
my @changes = changed_files($root,\@plan);
say(($dry ? 'DRY RUN: ' : '')."$current->{MODULE_VERSION} -> $target; date $date");
say "  $_->[0]" for @changes;
if ($dry) { say 'No files changed; no tests, tags, pushes or uploads performed'; exit }
apply_plan($root,\@plan);
say 'Prepared source only. Cleanly rebuild, verify --dist, review, then tag/upload separately.';
