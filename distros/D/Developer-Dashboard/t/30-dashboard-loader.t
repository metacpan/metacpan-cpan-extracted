#!/usr/bin/env perl
use strict;
use warnings;

use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Capture::Tiny qw(capture);
use Test::More;

use lib 'lib';
use Developer::Dashboard::PerlEnv;

my $repo_root = getcwd();
my $dashboard = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $d2        = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $source = _slurp($dashboard);

like( $source, qr/\A#!\/usr\/bin\/env perl\b/, 'd2 entrypoint uses /usr/bin/env perl' );
unlike( $source, qr/BOOKMARK:\s+\S+-dashboard/, 'd2 entrypoint no longer embeds extracted dashboard bookmark ids' );
unlike( $source, qr/Developer::Dashboard::CLI::SeededPages/, 'd2 entrypoint no longer loads the seeded bookmark loader directly' );
unlike( $source, qr/Developer::Dashboard::CLI::Query/, 'd2 entrypoint no longer loads the query CLI module directly' );
unlike( $source, qr/Developer::Dashboard::CLI::OpenFile/, 'd2 entrypoint no longer loads the open-file CLI module directly' );
unlike( $source, qr/Developer::Dashboard::CLI::Ticket/, 'd2 entrypoint no longer loads the ticket CLI module directly' );
unlike( $source, qr/\bif\s*\(\s*\$cmd\s+eq\s+'(?:encode|decode|indicator|collector|config|auth|init|cpan|page|action|docker|serve|stop|restart|shell|doctor|skills|skill)'\s*\)/, 'd2 entrypoint no longer embeds built-in command implementation branches' );
like( $source, qr/Developer::Dashboard::InternalCLI/, 'd2 entrypoint delegates built-in commands through InternalCLI staging' );
like( $source, qr/_exec_switchboard_command/, 'd2 entrypoint only resolves and execs staged commands' );
like( $source, qr/_custom_command_path/, 'd2 entrypoint resolves layered custom commands' );
like( $source, qr/_builtin_helper_path/, 'd2 entrypoint resolves staged private built-in helpers' );
like( $source, qr/_builtin_helper_path\('skills'\)/, 'dashboard dotted skill dispatch reuses the staged skills helper' );
like( $source, qr/_exec_switchboard_command\( \$helper_path, (?:\@helper_argv, )?'_exec', \$skill_name, \$skill_command, \@ARGV \)/, 'dashboard dotted skill dispatch hands skill commands through the internal skills exec route' );
like( $source, qr/Developer::Dashboard::PerlEnv->bootstrap_perl5lib/, 'd2 entrypoint bootstraps a safe Perl library order before helper dispatch' );

my $private_core = _slurp( File::Spec->catfile( $repo_root, 'share', 'private-cli', '_dashboard-core' ) );
like( $private_core, qr/Developer::Dashboard::PerlEnv->bootstrap_perl5lib/, 'private helper core bootstraps a safe Perl library order before loading command modules' );
like(
    $private_core,
    qr/\$docker->run_streaming\(/,
    'docker compose operational commands use the materializing streaming runner instead of bypassing it with raw exec',
);
like(
    $private_core,
    qr/_defer_service_discovery\s*=>\s*\$dry_run\s*\?\s*0\s*:\s*1/,
    'docker execution defers service discovery until the base Compose config has been resolved',
);

my $share_seeded_root = File::Spec->catdir( $repo_root, 'share', 'seeded-pages' );
ok(
    !-e $share_seeded_root || -d $share_seeded_root,
    'share/seeded-pages is either omitted from the dist or present as a directory outside the d2 entrypoint',
);
is_deeply(
    [ sort glob( File::Spec->catfile( $share_seeded_root, '*' ) ) ],
    [],
    'share/seeded-pages no longer ships extracted starter dashboard pages in core',
);

my $lib = File::Spec->catdir( $repo_root, 'lib' );
my $fake_lib = tempdir( CLEANUP => 1 );
my $fake_web_dir = File::Spec->catdir( $fake_lib, 'Developer', 'Dashboard', 'Web' );
make_path($fake_web_dir);
my $fake_web_app = File::Spec->catfile( $fake_web_dir, 'App.pm' );
open my $fake_web_fh, '>', $fake_web_app or die "Unable to write $fake_web_app: $!";
print {$fake_web_fh} <<'PERL';
package Developer::Dashboard::Web::App;
die "lazy-loader-regression: heavy web runtime was loaded for a lightweight command\n";
PERL
close $fake_web_fh;

local $ENV{HOME} = tempdir( CLEANUP => 1 );
local $ENV{PERL5OPT} = '-I' . $fake_lib;
my $jq_json = File::Spec->catfile( $ENV{HOME}, 'sample.json' );
open my $jq_fh, '>', $jq_json or die "Unable to write $jq_json: $!";
print {$jq_fh} qq|{"alpha":1}\n|;
close $jq_fh;

my $jq_output = qx{$^X -I$lib $d2 jq .alpha "$jq_json" 2>&1};
my $jq_exit = $? >> 8;
is( $jq_exit, 0, 'd2 jq stays on the lazy lightweight path without loading heavy web modules' )
  or diag $jq_output;
like( $jq_output, qr/\b1\b/, 'd2 jq still returns the requested value' );

my $version_output = qx{$^X -I$lib $d2 version 2>&1};
my $version_exit = $? >> 8;
is( $version_exit, 0, 'd2 version also stays on the lightweight path without loading heavy web modules' )
  or diag $version_output;
like( $version_output, qr/^\d+\.\d+\s*\z/, 'd2 version still prints the package version' );

my $lazy_home = tempdir( CLEANUP => 1 );
{
    local $ENV{HOME} = $lazy_home;
    my $init_output = qx{$^X -I$lib $d2 init 2>&1};
    my $init_exit = $? >> 8;
    is( $init_exit, 0, 'd2 init stages private helpers before the prompt lazy-load check' )
      or diag $init_output;
}
my $private_cli_root = File::Spec->catdir( $lazy_home, '.developer-dashboard', 'cli' );
my $private_dd_root  = File::Spec->catdir( $private_cli_root, 'dd' );
ok( -d $private_dd_root, 'd2 init creates the private dd helper namespace' );
ok( -f File::Spec->catfile( $private_dd_root, 'jq' ), 'd2 init keeps built-in helpers inside cli/dd' );
ok( !-e File::Spec->catfile( $private_cli_root, 'jq' ), 'd2 init does not leak built-in helpers into the user CLI root' );
ok( !-e File::Spec->catfile( $private_cli_root, '_dashboard-core' ), 'd2 init does not leak the private core runtime into the user CLI root' );
my $d2_home = tempdir( CLEANUP => 1 );
{
    local $ENV{HOME} = $d2_home;
    my $init_output = qx{$^X -I$lib $d2 init 2>&1};
    my $init_exit = $? >> 8;
    is( $init_exit, 0, 'd2 init stages private helpers before returning' )
      or diag $init_output;
}
my $d2_cli_root = File::Spec->catdir( $d2_home, '.developer-dashboard', 'cli' );
ok( -f File::Spec->catfile( $d2_cli_root, 'dd', 'jq' ), 'd2 init keeps built-in helpers inside cli/dd' );
ok( !-e File::Spec->catfile( $d2_cli_root, 'jq' ), 'd2 init does not leak built-in helpers into the user CLI root' );
my $lazy_lib = tempdir( CLEANUP => 1 );
my $lazy_cli_dir = File::Spec->catdir( $lazy_lib, 'Developer', 'Dashboard', 'CLI' );
my $lazy_skill_dir = File::Spec->catdir( $lazy_lib, 'Developer', 'Dashboard' );
my $lazy_file_dir = File::Spec->catdir( $lazy_lib, 'File' );
make_path( $lazy_cli_dir, $lazy_skill_dir, $lazy_file_dir );
_write_perl_module(
    File::Spec->catfile( $lazy_cli_dir, 'Suggest.pm' ),
    "package Developer::Dashboard::CLI::Suggest;\ndie qq(lazy-loader-regression: suggestion runtime loaded during d2 ps1\\n);\n",
);
_write_perl_module(
    File::Spec->catfile( $lazy_skill_dir, 'SkillManager.pm' ),
    "package Developer::Dashboard::SkillManager;\ndie qq(lazy-loader-regression: skill manager loaded during d2 ps1\\n);\n",
);
_write_perl_module(
    File::Spec->catfile( $lazy_skill_dir, 'SeedSync.pm' ),
    "package Developer::Dashboard::SeedSync;\ndie qq(lazy-loader-regression: seed sync loaded during d2 ps1\\n);\n",
);
_write_perl_module(
    File::Spec->catfile( $lazy_skill_dir, 'FileRegistry.pm' ),
    "package Developer::Dashboard::FileRegistry;\ndie qq(lazy-loader-regression: FileRegistry loaded for path-only config\\n);\n",
);
_write_perl_module(
    File::Spec->catfile( $lazy_file_dir, 'ShareDir.pm' ),
    "package File::ShareDir;\ndie qq(lazy-loader-regression: File::ShareDir loaded during d2 ps1\\n);\n",
);
my $lazy_capture_dir = File::Spec->catdir( $lazy_lib, 'Capture' );
make_path($lazy_capture_dir);
_write_perl_module(
    File::Spec->catfile( $lazy_capture_dir, 'Tiny.pm' ),
    "package Capture::Tiny;\ndie qq(lazy-loader-regression: Capture::Tiny loaded without a tmux ticket lookup\\n);\n",
);

{
    local $ENV{HOME} = $lazy_home;
    local $ENV{PERL5OPT} = '-I' . $lazy_lib;
    local $ENV{TMUX} = '';
    local $ENV{TICKET_REF};
    delete $ENV{TICKET_REF};
    my $ps1_output = qx{$^X -I$lib $d2 ps1 --cwd "$lazy_home" --mode compact --no-indicators 2>&1};
    my $ps1_exit = $? >> 8;
    is( $ps1_exit, 0, 'd2 ps1 stays on the lightweight helper path once helpers are already staged' )
      or diag $ps1_output;
    unlike( $ps1_output, qr/lazy-loader-regression:/, 'd2 ps1 does not load suggestion, skill, or helper-staging-only modules on the hot path' );

    my $paths_output = qx{$^X -I$lib $d2 paths -o json 2>&1};
    my $paths_exit = $? >> 8;
    is( $paths_exit, 0, 'd2 paths lists runtime paths without requiring FileRegistry' )
      or diag $paths_output;
    unlike( $paths_output, qr/lazy-loader-regression:/, 'd2 paths does not load FileRegistry for path-only config access' );
}

# Item 98 re-pin: this block once pinned the Perl helper's delegation
# to an installed IndicatorStore that predates collectors_need_sync -
# the helper was expected to load the Perl modules offered first on
# the include path and sync unconditionally when the need-sync
# question could not be asked. Under the one-system ruling there is
# no Perl implementation of the ps1 logic left to delegate to: the
# staged helper hands its arguments to the native engine, which owns
# the sync decision itself. The block therefore keeps its fixture -
# the same stub modules offered first on the include path - and pins
# the engine shape instead: the stubs are never consulted and the
# output is the engine's own render. The missing-state sync the old
# shape guarded is pinned directly by t/1081-ps1-output-battery.t.
{
    my $compat_home = tempdir( CLEANUP => 1 );
    {
        local $ENV{HOME} = $compat_home;
        my $init_output = qx{$^X -I$lib $d2 init 2>&1};
        my $init_exit = $? >> 8;
        is( $init_exit, 0, 'd2 init stages private helpers before the ps1 engine check' )
          or diag $init_output;
    }

    my $compat_lib = tempdir( CLEANUP => 1 );
    my $compat_dd_dir = File::Spec->catdir( $compat_lib, 'Developer', 'Dashboard' );
    make_path($compat_dd_dir);
    _write_perl_module(
        File::Spec->catfile( $compat_dd_dir, 'Config.pm' ),
        <<'PERL',
package Developer::Dashboard::Config;
sub new { bless {}, shift }
sub for_path_config { bless {}, shift }
sub collectors { return [] }
1;
PERL
    );
    _write_perl_module(
        File::Spec->catfile( $compat_dd_dir, 'FileRegistry.pm' ),
        <<'PERL',
package Developer::Dashboard::FileRegistry;
sub new { bless {}, shift }
1;
PERL
    );
    _write_perl_module(
        File::Spec->catfile( $compat_dd_dir, 'IndicatorStore.pm' ),
        <<'PERL',
package Developer::Dashboard::IndicatorStore;
sub new { bless { synced => 0, refreshed => 0 }, shift }
sub sync_collectors { $_[0]{synced}++; return [] }
sub refresh_core_indicators { $_[0]{refreshed}++; return 1 }
1;
PERL
    );
    _write_perl_module(
        File::Spec->catfile( $compat_dd_dir, 'PathRegistry.pm' ),
        <<'PERL',
package Developer::Dashboard::PathRegistry;
sub new { bless {}, shift }
1;
PERL
    );
    _write_perl_module(
        File::Spec->catfile( $compat_dd_dir, 'Prompt.pm' ),
        <<'PERL',
package Developer::Dashboard::Prompt;
sub new { bless {}, shift }
sub render { return "compat-ps1\n" }
sub render_tmux_status { return "compat-tmux\n" }
1;
PERL
    );

    my $compat_ps1 = File::Spec->catfile( $compat_home, '.developer-dashboard', 'cli', 'dd', 'ps1' );
    my $compat_output = qx{$^X -I$compat_lib -I$lib $compat_ps1 --cwd "$compat_home" --mode compact --no-indicators 2>&1};
    my $compat_exit = $? >> 8;
    is( $compat_exit, 0, 'staged ps1 runs the native engine with Perl modules offered on the include path' )
      or diag $compat_output;
    unlike( $compat_output, qr/compat-ps1/, 'staged ps1 does not delegate to a Perl Prompt offered on the include path' );
    like( $compat_output, qr/^\(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\) \[\Q$compat_home\E\]\n> $/,
        'staged ps1 renders the native engine prompt for the same home' );
}

{
    my $dashboard_lib = tempdir( CLEANUP => 1 );
    my $local_shadow  = tempdir( CLEANUP => 1 );
    my $extra_runtime = tempdir( CLEANUP => 1 );
    my $core_arch     = tempdir( CLEANUP => 1 );
    my $core_lib      = tempdir( CLEANUP => 1 );
    no warnings 'redefine';
    local *Developer::Dashboard::PerlEnv::core_inc_paths = sub { return ( $core_arch, $core_lib, $core_lib ) };
    local $ENV{PERL5LIB} = join( Developer::Dashboard::PerlEnv::path_separator(), $local_shadow, '/missing-shadow' );

    my @perl5lib = Developer::Dashboard::PerlEnv->perl5lib_list(
        dashboard_lib => $dashboard_lib,
        extra         => [ $extra_runtime, $extra_runtime, '/missing-extra' ],
    );
    is_deeply(
        \@perl5lib,
        [ $dashboard_lib, $extra_runtime, $core_arch, $core_lib, $local_shadow ],
        'PerlEnv keeps dashboard and runtime libs ahead of core dirs and inherited shadowing local libs while removing duplicates',
    );

    my @explicit_existing = Developer::Dashboard::PerlEnv->perl5lib_list(
        dashboard_lib => $dashboard_lib,
        extra         => [$extra_runtime],
        existing      => [ $local_shadow, $extra_runtime, '/missing-shadow' ],
    );
    is_deeply(
        \@explicit_existing,
        [ $dashboard_lib, $extra_runtime, $core_arch, $core_lib, $local_shadow ],
        'PerlEnv accepts an explicit existing path list without reparsing PERL5LIB from the environment',
    );

    is(
        Developer::Dashboard::PerlEnv->perl5lib_env(
            dashboard_lib => $dashboard_lib,
            extra         => [$extra_runtime],
        ),
        join( Developer::Dashboard::PerlEnv::path_separator(), $dashboard_lib, $extra_runtime, $core_arch, $core_lib, $local_shadow ),
        'PerlEnv joins the normalized path list back into one PERL5LIB string',
    );

    local %ENV = ( PERL5LIB => $local_shadow );
    my $bootstrapped = Developer::Dashboard::PerlEnv->bootstrap_perl5lib(
        dashboard_lib => $dashboard_lib,
        extra         => [$extra_runtime],
    );
    is( $ENV{PERL5LIB}, $bootstrapped, 'PerlEnv bootstrap writes the normalized PERL5LIB back into the environment' );

    local %ENV = ( PATH => join( Developer::Dashboard::PerlEnv::path_separator(), '/bin', '/usr/bin' ) );
    my $path = Developer::Dashboard::PerlEnv->path_with_current_perl;
    like(
        $path,
        qr/^\Q@{[ Developer::Dashboard::PerlEnv->current_perl_bin_dir ]}\E(?:\Q@{[ Developer::Dashboard::PerlEnv::path_separator() ]}\E|$)/,
        'PerlEnv keeps the current Perl interpreter directory at the front of PATH for child processes',
    );
    like(
        $path,
        qr/(?:^|\Q@{[ Developer::Dashboard::PerlEnv::path_separator() ]}\E)\Q@{[ Developer::Dashboard::PerlEnv->current_shell_bin_dir ]}\E(?:\Q@{[ Developer::Dashboard::PerlEnv::path_separator() ]}\E|$)/,
        'PerlEnv also keeps the active shell directory in PATH for shell-based child commands',
    );
    my $child_env = Developer::Dashboard::PerlEnv->dashboard_child_env(
        dashboard_lib => $dashboard_lib,
        extra         => [$extra_runtime],
    );
    is( $child_env->{PATH}, $path, 'PerlEnv child env reuses the PATH override that keeps the current Perl first' );
    like( $child_env->{PERL5LIB}, qr/\Q$dashboard_lib\E/, 'PerlEnv child env also carries the normalized PERL5LIB override' );
}

{
    my $dashboard_install_root = tempdir( CLEANUP => 1 );
    my $dashboard_perl5_root = File::Spec->catdir( $dashboard_install_root, 'perl5' );
    my $dashboard_arch_root = File::Spec->catdir( $dashboard_perl5_root, $Config::Config{archname} );
    make_path( $dashboard_perl5_root, $dashboard_arch_root );

    is_deeply(
        [ Developer::Dashboard::PerlEnv->dashboard_lib_roots($dashboard_install_root) ],
        [ $dashboard_install_root, $dashboard_perl5_root, $dashboard_arch_root ],
        'PerlEnv expands local::lib style dashboard installs into root, perl5, and arch library prefixes',
    );

    my @installed_perl5lib = Developer::Dashboard::PerlEnv->perl5lib_list(
        dashboard_lib => $dashboard_install_root,
        existing      => [],
    );
    is_deeply(
        [ @installed_perl5lib[ 0 .. 2 ] ],
        [ $dashboard_install_root, $dashboard_perl5_root, $dashboard_arch_root ],
        'PerlEnv keeps local::lib style dashboard install library roots at the front of PERL5LIB bootstrap ordering',
    );
}

{
    my @core_inc = Developer::Dashboard::PerlEnv->core_inc_paths;
    ok( @core_inc > 0, 'PerlEnv reports at least one existing core Perl library path for the active interpreter' );
}

my @perl_scripts = (
    File::Spec->catfile( $repo_root, 'bin', 'd2' ),
    File::Spec->catfile( $repo_root, 'bin', 'd2' ),
    File::Spec->catfile( $repo_root, 'app.psgi' ),
    (
    map { File::Spec->catfile( $repo_root, 'share', 'private-cli', $_ ) } qw(
      jq
      yq
      tomq
      propq
      iniq
      csvq
      xmlq
      of
      open-file
      file
      files
      path
      paths
      ps1
      _dashboard-core
      encode
      decode
      indicator
      collector
      config
      auth
      init
      cpan
      page
      action
      docker
      serve
      stop
      restart
      shell
      doctor
      skills
      which
    ),
    ),
    (
    map { File::Spec->catfile( $repo_root, 't', $_ ) } qw(
      19-skill-system.t
      20-skill-web-routes.t
    ),
    ),
);

push @perl_scripts,
  map { File::Spec->catfile( $repo_root, 'updates', $_ ) } qw(
    01-bootstrap-runtime.pl
    02-install-deps.pl
    03-shell-bootstrap.pl
  )
  if -d File::Spec->catdir( $repo_root, 'updates' );

push @perl_scripts, File::Spec->catfile( $repo_root, 'integration', 'blank-env', 'run-integration.pl' )
  if -d File::Spec->catdir( $repo_root, 'integration' );

for my $path (@perl_scripts) {
    my $content = _slurp($path);
    like( $content, qr/\A#!\/usr\/bin\/env perl\b/, "$path uses /usr/bin/env perl" );
}

{
    my $dispatch_home = tempdir( CLEANUP => 1 );
    my $skill_root = File::Spec->catdir( $dispatch_home, '.developer-dashboard', 'skills', 'foo' );
    my $skill_cli = File::Spec->catdir( $skill_root, 'cli' );
    my $runtime_root = File::Spec->catdir( $dispatch_home, '.developer-dashboard' );
    make_path( $skill_cli, $runtime_root );
    _write_perl_module( File::Spec->catfile( $runtime_root, '.env' ), "DD_T30_CALLER_PRECEDENCE=home\n" );
    _write_perl_module( File::Spec->catfile( $skill_root, '.env' ), "DD_T30_CALLER_PRECEDENCE=skill\n" );
    my $skill_command = File::Spec->catfile( $skill_cli, 'bash' );
    _write_perl_module(
        $skill_command,
        "#!/usr/bin/env perl\nuse strict;\nuse warnings;\nprint \$ENV{DD_T30_CALLER_PRECEDENCE} // '';\n",
    );
    chmod 0755, $skill_command or die "Unable to make $skill_command executable: $!";
    my $custom_cli_root = File::Spec->catdir( $runtime_root, 'cli' );
    make_path($custom_cli_root);
    my $custom_command = File::Spec->catfile( $custom_cli_root, 'p44-env' );
    _write_perl_module(
        $custom_command,
        "#!/usr/bin/env perl\nuse strict;\nuse warnings;\nprint \$ENV{DD_T30_CALLER_PRECEDENCE} // '';\n",
    );
    chmod 0755, $custom_command or die "Unable to make $custom_command executable: $!";

    my ( $switchboard_stdout, $switchboard_stderr, $switchboard_exit ) = capture {
        local $ENV{HOME} = $dispatch_home;
        local $ENV{DD_T30_CALLER_PRECEDENCE} = 'caller';
        system( $^X, "-I$lib", $dashboard, 'p44-env' );
    };
    is( $switchboard_exit >> 8, 0, 'the public switchboard command succeeds with an explicit environment override' )
      or diag $switchboard_stderr;
    is( $switchboard_stdout, 'caller', 'the public switchboard preserves its caller-provided environment value' );

    my ( $caller_stdout, $caller_stderr, $caller_exit ) = capture {
        local $ENV{HOME} = $dispatch_home;
        local $ENV{DD_T30_CALLER_PRECEDENCE} = 'caller';
        system( $^X, "-I$lib", $dashboard, 'foo.bash' );
    };
    is( $caller_exit >> 8, 0, 'd2 skill dispatch succeeds with an explicitly exported value' )
      or diag $caller_stderr;
    is( $caller_stdout, 'caller', 'an explicitly exported shell value wins over home and skill .env files' )
      or diag $caller_stderr;

    my ( $skill_stdout, $skill_stderr, $skill_exit ) = capture {
        local $ENV{HOME} = $dispatch_home;
        delete $ENV{DD_T30_CALLER_PRECEDENCE};
        system( $^X, "-I$lib", $dashboard, 'foo.bash' );
    };
    is( $skill_exit >> 8, 0, 'd2 skill dispatch still works without a shell override' )
      or diag $skill_stderr;
    is( $skill_stdout, 'skill', 'the skill .env continues to override the home default when no shell value exists' );
}

done_testing();

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content;
}

sub _write_perl_module {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh;
    return 1;
}

__END__

=head1 NAME

30-dashboard-loader.t - verify dashboard stays thin, lazy, and env-perl based

=head1 DESCRIPTION

This test keeps the public d2 entrypoint free from embedded bookmark
source, verifies lightweight commands avoid the heavy web runtime, and enforces
the C</usr/bin/env perl> shebang for shipped Perl scripts. It also runs real
switchboard and dotted skill commands under isolated homes to verify that
caller-exported environment values take precedence while ordinary skill values
still override home defaults.
It also blocks FileRegistry with a failing stub to prove the prompt and
C<d2 paths -o json> paths do not load file-registry code for config
operations that only require path resolution.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This test is the executable regression contract for the thin CLI, helper staging, and low-level runtime contracts. Read it when you need to understand the real fixture setup, assertions, and failure modes for this slice of the repository instead of guessing from the module names alone.

Its disposable command fixtures also protect the environment precedence
contract across the public helper exec boundary and the later skill-dispatch
boundary; no real user home configuration is read or modified.

=head1 WHY IT EXISTS

It exists because the thin CLI, helper staging, and low-level runtime contracts has enough moving parts that a code-only review can miss real regressions. Keeping those expectations in a dedicated test file makes the TDD loop, coverage loop, and release gate concrete.

=head1 WHEN TO USE

Use this file when changing the thin CLI, helper staging, and low-level runtime contracts, when a focused CI failure points here, or when you want a faster regression loop than running the entire suite.

=head1 HOW TO USE

Run it directly with C<prove -lv t/30-dashboard-loader.t> while iterating, then keep it green under C<prove -lr t> and the coverage runs before release. 

=head1 WHAT USES IT

Developers during TDD, the full C<prove -lr t> suite, the coverage gates, and the release verification loop all rely on this file to keep this behavior from drifting.

=head1 EXAMPLES

Example 1:

  prove -lv t/30-dashboard-loader.t

Run the focused regression test by itself while you are changing the behavior it owns.

Example 2:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lv t/30-dashboard-loader.t

Exercise the same focused test while collecting coverage for the library code it reaches.

Example 3:

  prove -lr t

Put the focused fix back through the whole repository suite before calling the work finished.

=for comment FULL-POD-DOC END

=cut
