#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 8;

use Capture::Tiny qw(capture);
use Config qw(%Config);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(
    run_perlc_in
    temp_dir
);

# perlc is started in $start_dir, with a temp dir of its own:
#
#     start/lib/NeedsDep.pm    use Dep;
#     start/deps/Dep.pm
#     start/deps/FromPerl5opt.pm    prints that it is loaded
#     start/setup/chdir.pl     changes to the root dir
#     start/where/Where.pm     prints the dir it is compiled in
#     start/find_bin/UsesFindBin.pm    prints FindBin's dir
#     system_temp/             TMPDIR, where the generated script goes
#     elsewhere/
my $start_dir       = temp_dir('start');
my $system_temp_dir = temp_dir('system_temp');
my $elsewhere_dir   = temp_dir('elsewhere');

my %start_files = (
    'lib/NeedsDep.pm'      => "package NeedsDep;\nuse strict;\nuse warnings;\nuse Dep;\n1;\n",
    'deps/Dep.pm'          => "package Dep;\nuse strict;\nuse warnings;\n1;\n",
    'deps/FromPerl5opt.pm' => <<'END_OF_PM',
package FromPerl5opt;
use strict;
use warnings;
print "FromPerl5opt loaded from deps\n";
1;
END_OF_PM
    'setup/chdir.pl' => q{chdir '/' or die "chdir /: $!";},
    'where/Where.pm' => <<'END_OF_PM',
package Where;
use strict;
use warnings;
use Cwd ();
BEGIN { print 'compiled in ', Cwd::getcwd(), "\n" }
1;
END_OF_PM
    'find_bin/UsesFindBin.pm' => <<'END_OF_PM',
package UsesFindBin;
use strict;
use warnings;
use FindBin ();
BEGIN { print "FindBin found $FindBin::Bin\n" }
1;
END_OF_PM
);

for my $file ( sort keys %start_files ) {
    $start_dir->child($file)->touchpath->spew_utf8( $start_files{$file} );
}

local $ENV{TMPDIR} = "$system_temp_dir";

# deps, before what this test's own perl needs
my $relative_perl5lib = join $Config{path_sep}, 'deps', grep { defined && length } $ENV{PERL5LIB};

subtest 'a relative PERL5LIB is looked up from where perlc is started' => sub {
    plan 2;

    local $ENV{PERL5LIB} = $relative_perl5lib;

    my $result = run_perlc_in( $start_dir, '--lib', 'lib' );

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    like( $result->{stderr}, qr/syntax OK/, 'Dep is found' );
};

subtest 'no module in the temp directory loads through a relative PERL5LIB' => sub {
    plan 2;

    # strict, the first module the generated script loads
    my $planted_deps_dir = $system_temp_dir->child('deps');
    $planted_deps_dir->child('strict.pm')->touchpath->spew_utf8(qq{die "loaded from the temp directory\\n";\n});

    local $ENV{PERL5LIB} = $relative_perl5lib;

    my $result = run_perlc_in( $start_dir, '--lib', 'lib' );

    $planted_deps_dir->remove_tree;

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    unlike( $result->{stderr}, qr/loaded from the temp directory/, 'the module in the temp directory is not loaded' );
};

subtest 'a module loaded by PERL5OPT is looked up from where perlc is started' => sub {
    plan 3;

    # With a space, as the script is then run by its full path
    my $spaced_temp_dir = $system_temp_dir->child('with space');
    $spaced_temp_dir->mkdir;

    local $ENV{TMPDIR}   = "$spaced_temp_dir";
    local $ENV{PERL5LIB} = $relative_perl5lib;
    local $ENV{PERL5OPT} = '-MFromPerl5opt';

    my $result     = run_perlc_in( $start_dir, '--lib', 'lib' );
    my @load_lines = $result->{stdout} =~ /^(FromPerl5opt loaded from deps)\n/mg;

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    like( $result->{stderr}, qr/syntax OK/, 'the modules are checked' );
    is( scalar @load_lines, 2, 'loaded in perlc and in the check' );
};

subtest 'no module in the temp directory loads through PERL5OPT and a relative PERL5LIB' => sub {
    plan 2;

    my $planted_deps_dir = $system_temp_dir->child('deps');
    $planted_deps_dir->child('FromPerl5opt.pm')->touchpath->spew_utf8(qq{die "loaded from the temp directory\\n";\n});

    local $ENV{PERL5LIB} = $relative_perl5lib;
    local $ENV{PERL5OPT} = '-MFromPerl5opt';

    my $result = run_perlc_in( $start_dir, '--lib', 'lib' );

    $planted_deps_dir->remove_tree;

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
    unlike( $result->{stderr}, qr/loaded from the temp directory/, 'the module in the temp directory is not loaded' );
};

subtest 'a --setup-do file can change directory' => sub {
    plan 2;

    my $result = run_perlc_in( $start_dir, '--lib', 'where', '--setup-do', '../setup/chdir.pl' );

    is( $result->{exit},   0,                                           'passes' ) or diag $result->{stderr};
    is( $result->{stdout}, 'compiled in ' . path('/')->realpath . "\n", 'the modules are compiled in that directory' );
};

# FindBin looks for $0, which a bare name wouldn't find from the start dir
subtest 'a module can use FindBin, which finds the generated script' => sub {
    plan 2;

    my $result = run_perlc_in( $start_dir, '--lib', 'find_bin' );

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};

    my ($found_dir) = $result->{stdout} =~ /^FindBin found (.+)\n/m;
    is( path( $found_dir || 'none' )->realpath->stringify, $system_temp_dir->realpath->stringify, 'in the temp directory' );
};

subtest 'messages name the generated script by its bare name' => sub {
    plan 2;

    my $passing = run_perlc_in( $start_dir, '--lib', 'where' );
    my $failing = run_perlc_in( $start_dir, '--lib', 'lib' );

    like( $passing->{stderr}, qr/^perlc_[\w.-]+\.pl syntax OK\n/m,                                   'syntax OK' );
    like( $failing->{stderr}, qr/^BEGIN failed--compilation aborted at perlc_[\w.-]+\.pl line \d+/m, 'an error' );
};

subtest 'the directory the modules are compiled in' => sub {
    my $script_only = run_perlc_in( $start_dir, '--lib', 'where', '--script-only' );
    chomp( my $script_path = $script_only->{stdout} );
    my $script = path($script_path);

    my @cases = (
        {   test_name    => 'run by perlc: where perlc is started',
            run          => sub { run_perlc_in( $start_dir, '--lib', 'where' ) },
            expected_dir => $start_dir,
        },
        {   test_name    => 'run by hand with its full path: where it is run',
            run          => sub { check_script_in( $elsewhere_dir, $script ) },
            expected_dir => $elsewhere_dir,
        },
        {   test_name    => 'run by hand from the temp directory by its bare name: where perlc was started',
            run          => sub { check_script_in( $system_temp_dir, $script->basename ) },
            expected_dir => $start_dir,
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args         = Local::NamedArgs->new(%$case);
        my $test_name    = $args->get_r('test_name');
        my $run          = $args->get_r('run');
        my $expected_dir = $args->get_r('expected_dir');

        $args->done;

        my $result = $run->();

        is( $result->{exit}, 0, "$test_name: passes" ) or diag $result->{stderr};

        # Real paths, as a temp dir may be behind a symlink, such as /var on macOS
        my ($compiled_in) = $result->{stdout} =~ /^compiled in (.+)\n/m;
        is( path( $compiled_in || 'none' )->realpath->stringify, $expected_dir->realpath->stringify, $test_name );
    }
};

# perl -c on the generated $script, as by hand, with cwd $dir
sub check_script_in {
    my ( $dir, $script ) = @_;

    my $cwd = App::perlc::Path->cwd;

    chdir $dir or die "chdir $dir: $!";
    my ( $stdout, $stderr, $status ) = capture { system $^X, '-wc', "$script"; $? };
    chdir $cwd or die "chdir $cwd: $!";

    my $result = {
        stdout => $stdout,
        stderr => $stderr,
        exit   => $status >> 8,
    };

    return $result;
}
