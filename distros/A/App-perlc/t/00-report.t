#!/usr/bin/env perl

use strict;
use warnings;

use Config;
use ExtUtils::MakeMaker ();
use FindBin qw($Bin);

use Test2::V0;
use Test2::Util::Table qw(table);

plan 1;

# Reports the test environment, so a failure from an unreachable machine, such
# as a CPAN Testers smoker, says what it ran on.  Runs first; never fails.
# Smokers set AUTOMATED_TESTING and show only stderr from a passing run, so
# the report goes there; elsewhere it shows under prove -v.

my %makefile_args = makefile_args("$Bin/../Makefile.PL");

report("\nDIAGNOSTICS INFO IN CASE OF FAILURE:\n");

my @environment = ( [ 'perl', $] ], [ 'OS', $Config{osname} ], [ 'git', git_version() ] );
report( report_table( [qw(ENVIRONMENT VERSION)], \@environment ) );

for my $phase ( [ CONFIGURE => 'CONFIGURE_REQUIRES' ], [ RUNTIME => 'PREREQ_PM' ], [ TEST => 'TEST_REQUIRES' ] ) {
    my ( $name, $key ) = @{$phase};
    my $prereqs = $makefile_args{$key} || {};

    my @rows = map { [ $_, $prereqs->{$_} || 'any', module_version($_) ] }
        sort { lc $a cmp lc $b } keys %{$prereqs};

    # Every phase has prerequisites: none found means parser lost track of Makefile.PL
    if ( !@rows ) {
        diag "No $key found in Makefile.PL";
        next;
    }

    report( report_table( [ "$name PREREQUISITE", 'WANTS', 'HAS' ], \@rows ) );
}

pass 'reported the environment';

# Prerequisite hashes of Makefile.PL's WriteMakefile call, from its text.  Each a
# literal hash, quoted module name to version, one a line: KEY => { 'Module::Name' => '1.23', ... }
sub makefile_args {
    my ($makefile_pl) = @_;

    open my $fh, '<', $makefile_pl or do {
        diag "Cannot read the prerequisites from $makefile_pl: $!";
        return;
    };
    my $source = do { local $/ = undef; <$fh> };
    close $fh or return;

    my %args;
    while ( $source =~ / \b ([A-Z_]+) \s* => \s* \{ ([^{}]*) \} /xg ) {
        my ( $key, $body ) = ( $1, $2 );

        $args{$key} = { $body =~ / '([\w:]+)' \s* => \s* '? ([\d._]+) '? /xg };
    }

    return %args;
}

sub git_version {
    open my $fh, '-|', 'git', '--version' or return 'N/A';
    my $output = <$fh> || '';
    close $fh or return 'N/A';

    my $git_version = $output =~ /(\d+(?:\.\d+)+)/ ? $1 : 'N/A';

    return $git_version;
}

sub module_version {
    my ($module) = @_;

    ( my $file = "$module.pm" ) =~ s{::}{/}g;

    # Read from the file, not loaded: loading one such as Test::Tester after
    # Test2 warns on stderr
    my ($module_path) = grep {-f} map {"$_/$file"} grep { !ref } @INC;
    my $parsed_version = defined $module_path ? MM->parse_version($module_path) : 'N/A';

    # parse_version's string for a file with no $VERSION
    my $module_version = $parsed_version eq 'undef' ? 'N/A' : $parsed_version;

    return $module_version;
}

sub report {
    my @lines = @_;

    return diag @lines if $ENV{AUTOMATED_TESTING};
    return note @lines;
}

# A smoker may have no terminal to measure, and nothing here is wider than 80
sub report_table {
    my ( $header, $rows ) = @_;

    return join "\n", table( max_width => 80, header => $header, rows => $rows );
}
