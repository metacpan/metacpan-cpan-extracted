#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 4;

use Config qw(%Config);
use Fcntl qw(:mode);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
    skip_reason_for_making_symlinks
    temp_dir
);

# How each run writes the generated script, perlc_mine.pl, in the system's temp
# directory, here one of the test's own

my $lib_dir = make_lib_dir( { 'Foo.pm' => "package Foo;\n1;\n" } );

my $uses_foo_re = qr/^BEGIN[ ].*[ ]use[ ]Foo[ ]\(\);/mx;

subtest 'permissions' => sub {
    skip_all 'Windows has no permissions for group and others' if $Config{osname} eq 'MSWin32';

    my @cases = (
        { test_name => 'no script yet',             has_old_script => 0 },
        { test_name => 'an old script others read', has_old_script => 1 },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args = Local::NamedArgs->new(%$case);

        my $test_name      = $args->get_r('test_name');
        my $has_old_script = $args->get_r('has_old_script');

        $args->done;

        my $system_temp_dir = temp_dir('system_temp');
        my $script          = $system_temp_dir->child('perlc_mine.pl');

        if ($has_old_script) {
            $script->spew_utf8("old script\n")->chmod(0644);
        }

        my $old_umask = umask 0022;
        my $result    = script_only_in_temp_dir($system_temp_dir);
        umask $old_umask;

        is( $result->{stdout}, "$script\n", "$test_name: named for its script id" ) or diag $result->{stderr};

        my $mode = S_IMODE( ( stat $script->stringify )[2] );
        is( sprintf( '%04o', $mode ), '0600', "$test_name: only its owner can read it" );
    }
};

# On Windows, an open file can't always be deleted, so the new script may have a
# random name
subtest 'an old script another run is still reading' => sub {
    plan 3;

    my $system_temp_dir = temp_dir('system_temp');
    my $old_script      = $system_temp_dir->child('perlc_mine.pl');
    $old_script->spew_utf8("old script\n");

    ## no critic (RequireBriefOpen) held open during the run, as another run would
    open my $old_script_fh, '<', $old_script->stringify or die "open $old_script: $!";

    my $result = script_only_in_temp_dir($system_temp_dir);

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};

    chomp( my $new_script = $result->{stdout} );
    like( path($new_script)->slurp_utf8, $uses_foo_re, 'the new script is written' );

    my $still_read = do { local $/ = undef; <$old_script_fh> };
    close $old_script_fh or die "close $old_script: $!";

    is( $still_read, "old script\n", 'the other run still reads the old one' );
};

subtest 'a link at the script name' => sub {
    if ( my $skip_reason = skip_reason_for_making_symlinks() ) {
        skip_all $skip_reason;
    }

    plan 4;

    my $system_temp_dir = temp_dir('system_temp');
    my $script          = $system_temp_dir->child('perlc_mine.pl');
    my $target          = temp_dir('elsewhere')->child('target');

    $target->spew_utf8("not a script\n");
    symlink $target, $script or die "symlink $script: $!";

    my $result = script_only_in_temp_dir($system_temp_dir);

    is( $result->{stdout}, "$script\n", 'named for its script id' ) or diag $result->{stderr};
    ok( !-l $script->stringify, 'the link is deleted' );
    like( $script->slurp_utf8, $uses_foo_re, 'the script is written' );
    is( $target->slurp_utf8, "not a script\n", 'the target of the link is left alone' );
};

# A directory, as unlink fails on one everywhere
subtest 'an old script that cannot be replaced' => sub {
    plan 4;

    my $system_temp_dir = temp_dir('system_temp');
    my $undeletable     = $system_temp_dir->child('perlc_mine.pl');
    $undeletable->mkdir;

    my $result = script_only_in_temp_dir($system_temp_dir);

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};

    chomp( my $script = $result->{stdout} );

    like( path($script)->basename,   qr/\Aperlc_\w{6}[.]pl\z/x, 'a random name' );
    like( path($script)->slurp_utf8, $uses_foo_re,              'the script is written there' );
    my $notice = "Writing the generated script to $script, as $undeletable could not be written: ";
    like( $result->{stderr}, qr/^\Q$notice\E\S/mx, 'says which name, and why' );
};

# Run perlc --script-only with $dir as the system's temp directory
sub script_only_in_temp_dir {
    my ($dir) = @_;

    local $ENV{TMPDIR} = $dir->stringify;

    my $result = run_perlc( '--lib', $lib_dir, '--script-only', '--script-id', 'mine' );

    return $result;
}
