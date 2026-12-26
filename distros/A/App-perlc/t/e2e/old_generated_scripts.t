#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 3;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
    temp_dir
);

# Each run deletes the generated scripts over 6 hours old from the system's
# temp directory, here one of the test's own

my $lib_dir = make_lib_dir( { 'Foo.pm' => "package Foo;\n1;\n" } );

subtest 'old scripts are deleted, recent ones and other files kept' => sub {
    plan 5;

    my $system_temp_dir = temp_dir('system_temp');

    my $old_script    = $system_temp_dir->child('perlc_old.pl');
    my $recent_script = $system_temp_dir->child('perlc_recent.pl');
    my $other_file    = $system_temp_dir->child('other_old.pl');

    $_->spew_utf8('') for $old_script, $recent_script, $other_file;

    set_age_in_hours( $old_script,    7 );
    set_age_in_hours( $recent_script, 5 );
    set_age_in_hours( $other_file,    7 );

    my $result = run_perlc_with_temp_dir($system_temp_dir);

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    unlike( $result->{stderr}, qr/old[ ]generated[ ]script/x, 'no warning' );
    ok( !$old_script->exists,   'an old script is deleted' );
    ok( $recent_script->exists, 'a recent script is kept' );
    ok( $other_file->exists,    'an old file that is not a generated script is kept' );
};

# Read-only stands in for another user's script, which takes root to make
subtest 'an old script the user cannot write to' => sub {
    my $system_temp_dir = temp_dir('system_temp');

    my $read_only_script = $system_temp_dir->child('perlc_read_only.pl');
    $read_only_script->spew_utf8('');
    set_age_in_hours( $read_only_script, 7 );
    chmod 0444, $read_only_script or die "chmod $read_only_script: $!";

    skip_all 'this user can write to a read-only file, as root can' if -w $read_only_script;

    plan 3;

    my $result = run_perlc_with_temp_dir($system_temp_dir);

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    unlike( $result->{stderr}, qr/old[ ]generated[ ]script/x, 'no warning' );
    ok( $read_only_script->exists, 'left in place' );
};

# A directory, as unlink fails on one everywhere
subtest 'an old script that could not be deleted' => sub {
    plan 3;

    my $system_temp_dir = temp_dir('system_temp');

    my $undeletable_script = $system_temp_dir->child('perlc_undeletable.pl');
    $undeletable_script->mkdir;
    set_age_in_hours( $undeletable_script, 7 );

    my $result = run_perlc_with_temp_dir($system_temp_dir);

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    like(
        $result->{stderr},
        qr/^Leaving[ ]the[ ]old[ ]generated[ ]script[ ].*perlc_undeletable\.pl,[ ]as[ ]it/mx,
        'warns, naming the script'
    );
    ok( $undeletable_script->exists, 'left in place' );
};

# Run perlc on the lib dir, with $dir as the system's temp directory
sub run_perlc_with_temp_dir {
    my ($dir) = @_;

    local $ENV{TMPDIR} = $dir->stringify;

    my $result = run_perlc( '--lib', $lib_dir );

    return $result;
}

sub set_age_in_hours {
    my ( $path, $hours ) = @_;

    my $modified_at = time - $hours * 60 * 60;
    utime $modified_at, $modified_at, $path->stringify or die "utime $path: $!";

    return;
}
