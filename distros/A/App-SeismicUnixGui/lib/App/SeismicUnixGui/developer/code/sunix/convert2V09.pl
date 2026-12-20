#!/usr/bin/env perl

use strict;
use warnings;

use File::Basename qw(basename);
use File::Copy qw(move);

# --------------------------------------------------
# Determine user's HOME directory
# --------------------------------------------------

my $HOME = $ENV{HOME}
    or die "HOME environment variable is not defined\n";

my $BASE = "$HOME/.L_SU";

# --------------------------------------------------
# Read active file
# --------------------------------------------------

my $active_file = "$BASE/configuration/active/Project.config";

open(my $fh, '<', $active_file)
    or die "Cannot open $active_file: $!\n";

my @lines = <$fh>;
close($fh);

die "Active file has fewer than two lines\n"
    if @lines < 2;

# --------------------------------------------------
# Extract PROJECT_HOME from second line
# --------------------------------------------------

my $project_line = $lines[1];

my ($PROJECT_HOME) =
    $project_line =~ /^\s*PROJECT_HOME\s*=\s*(\S+)/;

die "Cannot determine PROJECT_HOME\n"
    unless defined $PROJECT_HOME;

# Remove trailing slash, if present
$PROJECT_HOME =~ s{/$}{};

# Project name is last directory in PROJECT_HOME
my $project_name = basename($PROJECT_HOME);

print "HOME         = $HOME\n";
print "PROJECT_HOME = $PROJECT_HOME\n";
print "Project name = $project_name\n";

# --------------------------------------------------
# Configuration files to modify
# --------------------------------------------------

my @config_files = (
    "$BASE/configuration/active/Project.config",
    "$BASE/configuration/$project_name/Project.config",
);

# --------------------------------------------------
# Modify each configuration file
# --------------------------------------------------

foreach my $file (@config_files) {

    print "\nProcessing $file\n";

    open(my $in, '<', $file)
        or die "Cannot open $file: $!\n";

    my @content = <$in>;
    close($in);

    # Check whether madagascar already exists
    if (grep { /^\s*madagascar\s*=/ } @content) {
        print "madagascar already exists. Skipping.\n";
        next;
    }

    my $temp_file = "$file.tmp";

    open(my $out, '>', $temp_file)
        or die "Cannot create $temp_file: $!\n";

    my $inserted = 0;

    foreach my $line (@content) {

        print $out $line;

        if (!$inserted && $line =~ /^\s*grass\s*=/) {

            printf $out "%-35s= no\n", "madagascar";

            $inserted = 1;
        }
    }

    close($out)
        or die "Cannot close $temp_file: $!\n";

    unless ($inserted) {
        unlink($temp_file);
        warn "No grass entry found in $file\n";
        next;
    }

    # Preserve original file permissions
    my $mode = (stat($file))[2] & 07777;
    chmod($mode, $temp_file)
        or die "Cannot set permissions on $temp_file: $!\n";

    # Replace original file
    move($temp_file, $file)
        or die "Cannot replace $file: $!\n";

    print "Inserted madagascar = no\n";
}

print "\nFinished.\n";