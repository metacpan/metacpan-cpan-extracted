use strict;
use warnings;

use Cwd qw(abs_path);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($RealBin);
use Config;
use Capture::Tiny qw(capture);
use JSON::XS ();
use Test::More;
use version ();
use Archive::Tar;
use Developer::Dashboard::CLI::Help ();

plan skip_all => 'source-tree release metadata/citation gate; installed tarballs omit checkout-only files'
    if !-e '.git';

my $ROOT = abs_path( File::Spec->catdir( $RealBin, File::Spec->updir ) );
my %tracked_repo_paths = _tracked_repo_paths();

my $pm = _slurp( _repo_path('lib', 'Developer', 'Dashboard.pm') );
my $version_pm = _slurp( _repo_path( 'lib', 'Developer', 'Dashboard', 'Version.pm' ) );
my $readme = _slurp_optional( _repo_path('README.md') );

# Item 36 Phase 1 (R489): the product manual is no longer one file. The
# front door stays in Dashboard.pm and the deep topics live in the Guide
# pods under lib/Developer/Dashboard/Guide/, so behaviour assertions that
# used to run against README.md and Dashboard.pm - each of which held the
# whole manual - now run against the manual set as a whole.
my @guide_pod_paths   = _guide_pod_paths();
my $collectors_guide  = _slurp( _repo_path( 'lib', 'Developer', 'Dashboard', 'Guide', 'Collectors.pod' ) );
my $namespacing_guide = _slurp( _repo_path( 'lib', 'Developer', 'Dashboard', 'Guide', 'Namespacing.pod' ) );
my $faq_guide         = _slurp( _repo_path( 'lib', 'Developer', 'Dashboard', 'Guide', 'FAQ.pod' ) );
my $manual            = join( "\n", $pm, map { _slurp($_) } @guide_pod_paths );
my $plain_readme = _slurp_optional( _repo_path('README') );
my $skill_guide = _slurp_optional( _repo_path('SKILL.md') );
my $release_doc = _slurp_optional( _repo_path( 'doc', 'update-and-release.md' ) );
my $collector_cron_doc = _slurp_optional( _repo_path( 'doc', 'collector-cron-scheduling.txt' ) );
my $security_checks_doc = _slurp_optional( _repo_path('SECURITY_CHECKS.md') );
my $security_doc = _slurp_optional( _repo_path( 'doc', 'security.md' ) );
my $owasp_sow_doc = _slurp_optional( _repo_path( 'doc', 'owasp-compliance-sow.md' ) );
my $housekeeper_rotation_doc = _slurp_optional( _repo_path( 'doc', 'housekeeper-rotation.md' ) );
my $install_bootstrap_doc = _slurp_optional( _repo_path( 'doc', 'install-bootstrap.md' ) );
my $layered_env_doc = _slurp_optional( _repo_path( 'doc', 'layered-env-loading.md' ) );
my $testing_doc = _slurp_optional( _repo_path( 'doc', 'testing.md' ) );
my $readme_sync_script = _repo_path( 'script', 'sync-readme-from-pod' );
my $changes = _slurp( _repo_path('Changes') );
my $problem_report = _slurp( _repo_path( 'doc', 'problem-report.md' ) );
my $problem_history = _slurp( _repo_path( 'doc', 'problem-report.txt' ) );
my $dist = _slurp_optional( _repo_path('dist.ini') );
my $meta = _slurp_optional( _repo_path('META.json') );
my $cpanfile = _slurp( _repo_path('cpanfile') );
my $makefile = _slurp( _repo_path('Makefile.PL') );

my $pbkdf2_module = _slurp( _repo_path( 'lib', 'Developer', 'Dashboard', 'Crypto', 'PBKDF2.pm' ) );
my $watch_module = _slurp( _repo_path( 'lib', 'Developer', 'Dashboard', 'IndicatorStore', 'Watch.pm' ) );
my $agents_override = _slurp_optional( _repo_path('AGENTS.override.md') );
my $security_pod = _slurp_optional( _repo_path('SECURITY.pod') );
my $contributing_pod = _slurp_optional( _repo_path('CONTRIBUTING.pod') );
my @doc_paths = grep {
    -e $_ && $tracked_repo_paths{ _tracked_key($_) }
} (
    _repo_path('README.md'),
    _repo_path('SKILL.md'),
    _repo_path('FIXED_BUGS.md'),
    _repo_path('MISTAKE.md'),
    _repo_path('CONTRIBUTING.md'),
    _repo_path('CONTRIBUTING.pod'),
    _repo_path('SECURITY.pod'),
    _repo_path('SOFTWARE_SPEC.md'),
    _repo_path('TEST_PLAN.md'),
    _repo_path( 'doc', 'architecture.md' ),
    _repo_path( 'doc', 'command-suggestions.md' ),
    _repo_path( 'doc', 'docker-cli.md' ),
    _repo_path( 'doc', 'docker-service-toggle.md' ),
    _repo_path( 'doc', 'housekeeper-rotation.md' ),
    _repo_path( 'doc', 'install-bootstrap.md' ),
    _repo_path( 'doc', 'layered-env-loading.md' ),
    _repo_path( 'doc', 'owasp-compliance-sow.md' ),
    _repo_path( 'doc', 'path-inventory-api.md' ),
    _repo_path( 'doc', 'shell-bootstrap.md' ),
    _repo_path( 'doc', 'integration-test-plan.md' ),
    _repo_path( 'doc', 'which-command.md' ),
    _repo_path( 'doc', 'security.md' ),
    _repo_path( 'doc', 'skills.md' ),
    _repo_path( 'doc', 'static-file-serving.md' ),
    _repo_path( 'doc', 'testing.md' ),
    _repo_path( 'doc', 'update-and-release.md' ),
    _repo_path( 'doc', 'upgrade.md' ),
    _repo_path( 'doc', 'web-readonly-mode.md' ),
);
my @pod_paths = (
    _repo_path( 'lib', 'Developer', 'Dashboard.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'SKILLS.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'CLI', 'Query.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'DataHelper.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'Doctor.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'File.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'Folder.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'PageRuntime.pm' ),
    _repo_path( 'lib', 'Developer', 'Dashboard', 'Zipper.pm' ),
);
my $skills_pm = _slurp( _repo_path( 'lib', 'Developer', 'Dashboard', 'SKILLS.pm' ) );
my $skills_pod = _extract_pod($skills_pm);

my @problem_report_numbers = $problem_report =~ /^### Problem (\d+):/gm;
is_deeply(
    \@problem_report_numbers,
    [ 1 .. 49 ],
    'problem-report.md has one ordered entry for every numbered problem 1 through 49, including explicitly unassigned numbers',
);
my %problem_history_numbers = map { $_ => 1 } $problem_history =~ /^Problem (\d+):/gm;
is_deeply(
    [ sort { $a <=> $b } keys %problem_history_numbers ],
    [ 1 .. 49 ],
    'problem-report.txt records evidence or an explicit unassigned entry for every numbered problem 1 through 49',
);
like(
    $dist,
    qr/^exclude_match = \^even-terminal-\.\*\\\.log\$$/m,
    'Dist::Zilla excludes generated terminal transcript logs from the release archive',
);

like( $version_pm, qr/our \$VERSION = '([^']+)'/, 'lightweight version module declares the distribution version' );
my ($version) = $version_pm =~ /our \$VERSION = '([^']+)'/;
like( $pm, qr/our \$VERSION = \$Developer::Dashboard::Version::VERSION;/, 'main module exposes the shared lightweight version scalar' );
my ($dist_version) = $dist =~ /^version = (\S+)$/m;
is( $version, $dist_version, 'release version matches dist.ini, including the security fixes already released' );
like( $pm, qr/^\Q$version\E$/m, 'main POD version matches the module version' );
{
    my @module_files;
    find(
        {
            wanted   => sub { push @module_files, $File::Find::name if /\.pm\z/ },
            no_chdir => 1,
        },
        File::Spec->catdir( $ROOT, 'lib' ),
    );
    @module_files = sort @module_files;
    cmp_ok( scalar(@module_files), '>', 1, 'release version gate walks the full lib module tree' );
    for my $module_file (@module_files) {
        my $module_source = _slurp($module_file);
        my ($module_version) = $module_source =~ /our \$VERSION = '([^']+)'/;
        my $relative = File::Spec->abs2rel( $module_file, $ROOT );
        $module_version = $version
          if !defined $module_version
          && $relative eq File::Spec->catfile( 'lib', 'Developer', 'Dashboard.pm' )
          && $module_source =~ /our \$VERSION = \$Developer::Dashboard::Version::VERSION;/;
        is( $module_version, $version, "$relative carries the repo release version so no packaged module can drift behind a bump" );
    }
}
unlike( $readme, qr/\A=(?:pod|head\d|over|item|back|cut)\b/m, 'README.md is Markdown instead of raw POD' ) if $readme ne '';
like( $readme, qr/\A(?:<!--.*?-->\n\n)?#\s+/s, 'README.md begins with Markdown headings' ) if $readme ne '';
like(
    $readme,
    qr/\A<!-- Generated from lib\/Developer\/Dashboard\.pm POD by script\/sync-readme-from-pod\. Do not edit manually\. -->\n\n#/,
    'README.md is generated from the canonical POD source',
) if $readme ne '';
like( $collectors_guide, qr/once at the start of every hour.*0 \*\/1 \* \* \*/is,
    'Guide::Collectors gives the correct minute-zero expression for one run each hour' );
like( $collectors_guide, qr/\* \*\/1 \* \* \*.*every minute/is,
    'Guide::Collectors explains that a wildcard minute field runs every minute' );
like( $collector_cron_doc, qr/once at the start of every hour.*0 \*\/1 \* \* \*/is,
    'collector cron reference gives the correct minute-zero expression for one run each hour' );
like( $collector_cron_doc, qr/\* \*\/1 \* \* \*.*every minute/is,
    'collector cron reference explains that a wildcard minute field runs every minute' );
like( $dist, qr/^\[Prereqs \/ ConfigureRequires\]$/m, 'dist.ini declares explicit configure prerequisites for packaged installs' );
like(
    $dist,
    qr/^\[Prereqs \/ TestRequires\]\n.*?^Test::Harness = 3\.48$/ms,
    'dist.ini declares the TAP harness version required by nested Windows test runs',
);
like(
    $dist,
    qr/^\[Prereqs \/ TestRequires\]\n.*?^Devel::Cover = 0$/ms,
    'dist.ini declares Devel::Cover for release-tarball coverage gate tests',
);
like(
    $cpanfile,
    qr/^on 'test' => sub \{\n.*?requires 'Test::Harness', '3\.48';/ms,
    'cpanfile declares the TAP harness version required by nested Windows test runs',
);
like(
    $cpanfile,
    qr/^on 'test' => sub \{\n.*?requires 'Devel::Cover' if \$\^O ne 'MSWin32';.*?^\};/ms,
    'cpanfile declares Devel::Cover for coverage-gate tests except on unsupported Windows runners',
);
like(
    $makefile,
    qr/my\s+%test_requires\s*=\s*\(\s*'Test::Harness'\s*=>\s*'3\.48'/s,
    'Makefile.PL exports the TAP harness test prerequisite for checkout-based CI installs',
);
like(
    $makefile,
    qr/\$test_requires\{'Devel::Cover'\}\s*=\s*0\s+if\s+\$\^O\s+ne\s+'MSWin32'.*?TEST_REQUIRES\s*=>\s*\\%test_requires/s,
    'Makefile.PL omits Devel::Cover on Windows while preserving it for supported checkout CI installs',
);
like(
    $dist,
    qr/^exclude_match = \^cover_db\(\?:\[-_\]\[\^\/\]\+\)\?\(\?:\/\|\$\)/m,
    'dist.ini excludes root coverage databases and their contents from the release tarball',
);
like( $dist, qr/^File::ShareDir::Install = 0$/m, 'dist.ini declares File::ShareDir::Install as a configure prerequisite so packaged installs refresh shipped helper assets' );
like( $dist, qr/^\[UploadToCPAN\]$/m, 'dist.ini configures an explicit CPAN releaser for the deliberate release command' );
like( $cpanfile, qr/on 'configure' => sub \{\s*requires 'File::ShareDir::Install';\s*\};/s, 'cpanfile declares File::ShareDir::Install during configure so local cpanm installs refresh shipped helper assets' );
ok( -f $readme_sync_script, 'checkout README sync script is tracked' );
if ( $readme ne '' ) {
    SKIP: {
        skip 'pod2markdown is not available on PATH for the exact README sync assertion', 3
          if !_command_on_path('pod2markdown');

        my ( $generated_stdout, $generated_stderr, $generated_exit ) = capture {
            system( $^X, $readme_sync_script, '--stdout' );
            return $? >> 8;
        };
        is( $generated_exit, 0, 'README sync script can render the checkout manual to stdout' );
        is( $generated_stderr, q{}, 'README sync script does not emit stderr while rendering the checkout manual' );
        is( $readme, $generated_stdout, 'README.md exactly matches the generated output from the canonical POD source' );
    }
}
is(
    _repo_search_without_self( join q{|}, 'api' . '[ -]?' . 'dashboard', 'sql' . '[ -]?' . 'dashboard' ),
    '',
    'core code, docs, POD, tests, and share assets no longer mention extracted API or SQL dashboards',
);
if ( $dist ne '' ) {
    like( $dist, qr/^version = \Q$version\E$/m, 'dist.ini version matches the module version in the source tree' );
    like( $dist, qr/^prune_directory = \^\\\.developer-dashboard\$$/m,
        'dist.ini prunes the local runtime tree before gathering files for a distribution build' );
    like( $dist, qr/^license = MIT$/m, 'dist.ini declares the canonical MIT distribution license' );
    {
        my $fixture = tempdir( CLEANUP => 1 );
        make_path( File::Spec->catdir( $fixture, 'lib', 'Developer' ) );
        copy( _repo_path('Makefile.PL'), File::Spec->catfile( $fixture, 'Makefile.PL' ) )
          or die "Unable to copy Makefile.PL into $fixture: $!";
        copy(
            _repo_path( 'lib', 'Developer', 'Dashboard.pm' ),
            File::Spec->catfile( $fixture, 'lib', 'Developer', 'Dashboard.pm' ),
          ) or die "Unable to copy Developer::Dashboard into $fixture: $!";
        make_path( File::Spec->catdir( $fixture, 'lib', 'Developer', 'Dashboard' ) );
        copy(
            _repo_path( 'lib', 'Developer', 'Dashboard', 'Version.pm' ),
            File::Spec->catfile( $fixture, 'lib', 'Developer', 'Dashboard', 'Version.pm' ),
          ) or die "Unable to copy Developer::Dashboard::Version into $fixture: $!";
        copy( _repo_path('HtmlEscape.xs'), File::Spec->catfile( $fixture, 'HtmlEscape.xs' ) )
          or die "Unable to copy HtmlEscape.xs into $fixture: $!";
        make_path( File::Spec->catdir( $fixture, 'share' ) );
        my $fake_bin = File::Spec->catdir( $fixture, 'fake-bin' );
        make_path($fake_bin);
        my $fake_pkg_config = File::Spec->catfile( $fake_bin, 'pkg-config' );
        open my $pkg_config_handle, '>', $fake_pkg_config
          or die "Unable to write pkg-config fixture '$fake_pkg_config': $!";
        print {$pkg_config_handle} <<'PKG_CONFIG_FIXTURE';
#!/usr/bin/env perl
use strict;
use warnings;
exit ( ( $ENV{DD_TEST_PKG_CONFIG_STATUS} // 1 ) == 0 ? 0 : 1 );
PKG_CONFIG_FIXTURE
        close $pkg_config_handle
          or die "Unable to close pkg-config fixture '$fake_pkg_config': $!";
        chmod 0755, $fake_pkg_config
          or die "Unable to make pkg-config fixture executable '$fake_pkg_config': $!";

        my ( $configure_stdout, $configure_stderr, $configure_exit ) = capture {
            my $original = Cwd::cwd();
            chdir $fixture or die "Unable to chdir to $fixture: $!";
            local $ENV{HOME} = $fixture;
            local $ENV{PATH} = join $Config{path_sep}, $fake_bin, ( $ENV{PATH} // q{} );
            local $ENV{DD_TEST_PKG_CONFIG_STATUS} = 1;
            system( $^X, 'Makefile.PL' );
            my $exit = $? >> 8;
            chdir $original or die "Unable to return to $original: $!";
            return $exit;
        };
        is( $configure_exit, 0, 'Makefile.PL generates metadata in a temporary source fixture' )
          or diag("stdout:\n$configure_stdout\nstderr:\n$configure_stderr");
        unlike( $configure_stderr, qr/Setting VERSION via file .* failed/,
            'MakeMaker obtains the version from the lightweight version module without warnings' );

        my $mymeta_path = File::Spec->catfile( $fixture, 'MYMETA.json' );
        ok( -f $mymeta_path, 'Makefile.PL writes MYMETA.json' );
        my $generated_meta = JSON::XS->new->decode( _slurp($mymeta_path) );
        is_deeply( $generated_meta->{license}, ['mit'], 'generated MakeMaker metadata declares only the canonical MIT license' );
        my $generated_makefile = _slurp( File::Spec->catfile( $fixture, 'Makefile' ) );
        if ( $^O eq 'linux' ) {
            unlike( $generated_makefile, qr/^build-system-menu-helper:/m,
                'Linux Makefile omits the native helper build when pkg-config reports missing GTK/Ayatana modules' );
            like( $configure_stdout, qr/System Menu helper.*not built.*pkg-config/is,
                'Linux Makefile.PL visibly explains why the optional helper was not built' );
        }
        else {
            pass('Linux-only optional GTK helper assertions are not applicable on this platform');
            pass('Linux-only optional GTK helper notice is not applicable on this platform');
        }

        if ( $^O eq 'linux' ) {
            my ( $available_stdout, $available_stderr, $available_exit ) = capture {
                my $original = Cwd::cwd();
                chdir $fixture or die "Unable to chdir to $fixture: $!";
                local $ENV{HOME} = $fixture;
                local $ENV{PATH} = join $Config{path_sep}, $fake_bin, ( $ENV{PATH} // q{} );
                local $ENV{DD_TEST_PKG_CONFIG_STATUS} = 0;
                local $ENV{DD_REQUIRE_SYSTEM_MENU_HELPER} = 1;
                system( $^X, 'Makefile.PL' );
                my $exit = $? >> 8;
                chdir $original or die "Unable to return to $original: $!";
                return $exit;
            };
            is( $available_exit, 0,
                'Linux configure succeeds when GTK/Ayatana modules are available and the helper is required' )
              or diag("stdout:\n$available_stdout\nstderr:\n$available_stderr");
            $generated_makefile = _slurp( File::Spec->catfile( $fixture, 'Makefile' ) );
            like( $generated_makefile, qr/^build-system-menu-helper:/m,
                'Linux Makefile retains the native helper target when both pkg-config modules exist' );

            my ( $required_stdout, $required_stderr, $required_exit ) = capture {
                my $original = Cwd::cwd();
                chdir $fixture or die "Unable to chdir to $fixture: $!";
                local $ENV{HOME} = $fixture;
                local $ENV{PATH} = join $Config{path_sep}, $fake_bin, ( $ENV{PATH} // q{} );
                local $ENV{DD_TEST_PKG_CONFIG_STATUS} = 1;
                local $ENV{DD_REQUIRE_SYSTEM_MENU_HELPER} = 1;
                system( $^X, 'Makefile.PL' );
                my $exit = $? >> 8;
                chdir $original or die "Unable to return to $original: $!";
                return $exit;
            };
            isnt( $required_exit, 0,
                'Linux configure fails when the required native helper dependencies are missing' );
            like( "$required_stdout\n$required_stderr",
                qr/Required Linux System Menu helper cannot be built.*gtk/i,
                'required-helper failure names the missing native dependency setup' );
        }
    }
    like( $makefile, qr/VERSION_FROM\s*=>\s*'lib\/Developer\/Dashboard\/Version\.pm'/,
        'Makefile.PL reads version metadata from the lightweight version module' );
    like( $dist, qr/^skip = \^Module::CPANTS::Analyse\$$/m, 'dist.ini skips release-only Module::CPANTS::Analyse from generated install-time prereqs' );
    like( $dist, qr/^skip = \^Module::CPANTS::Kwalitee\$$/m, 'dist.ini skips release-only Module::CPANTS::Kwalitee from generated install-time prereqs' );
like(
    $dist,
    qr/^skip = \^\(\?:Inline\|MCE::Map\|SPVM\|SPVM::Digest::SHA\)\$$/m,
    'dist.ini keeps optional Problem 48 benchmark engines out of required install prerequisites',
);
    like( $dist, qr/^exclude_filename = LICENSE$/m, 'dist.ini excludes the tracked LICENSE so dzil does not build duplicate LICENSE files' );
    like( $dist, qr/^exclude_match = \^cover_db\(\?:\[-_\]\[\^\/\]\+\)\?\(\?:\/\|\$\)$/m, 'dist.ini excludes root coverage databases and their contents from release tarballs' );
    like( $dist, qr/^package = env$/m, 'dist.ini prevents the env helper package from being advertised as a standalone module' );
    like( $dist, qr/^package = Developer::Dashboard::Handle::Proxy$/m, 'dist.ini prevents the nested handle proxy package from being advertised as a standalone module' );
    like( $dist, qr/^exclude_match = \^node_modules\/$/m, 'dist.ini excludes node_modules so JavaScript dependency trees do not leak into release tarballs' );
    like( $dist, qr/^exclude_match = \^test_by_michael\/$/m, 'dist.ini excludes test_by_michael so private scratch fixtures do not leak into release tarballs' );
    like( $dist, qr/^exclude_match = \^updates\/$/m, 'dist.ini excludes checkout-only update scripts so user-defined update remains the installed runtime contract' );
    like( $dist, qr/^exclude_match = \^dogfood-output\/$/m, 'dist.ini excludes dogfood-output so browser QA evidence and screenshots do not leak into release tarballs' );
    like( $dist, qr/^exclude_match = \^\\\.worktrees\/$/m, 'dist.ini excludes .worktrees so ticket worktrees do not leak into release tarballs' );
    like( $dist, qr/^exclude_match = \^\\\.developer-dashboard\/$/m, 'dist.ini excludes .developer-dashboard so operator runtime state does not leak into release tarballs' );
    like( $dist, qr/^exclude_match = \^_developer-dashboard\/$/m, 'dist.ini excludes _developer-dashboard so a non-dot rename of the runtime root does not leak into release tarballs (DD-432 class)' );
    unlike( $dist, qr/^exclude_match = \\.md\$$/m, 'dist.ini excludes Markdown by path-specific patterns, never a blanket .md extension rule, so every exclusion stays sampled and no pattern can sweep up a .pod file' );
    like( $dist, qr/^\[ShareDir\]$/m, 'dist.ini installs the seeded share assets into the built distribution' );
    unlike( $dist, qr/^Test::Pod = 0$/m, 'dist.ini does not ship Test::Pod as a distribution test prerequisite' );
}
else {
        like( $meta, qr/"version"\s*:\s*"\Q$version\E"/, 'META.json version matches the module version in the built distribution' );
    }
like( $changes, qr/^\Q$version\E\s+\d{4}-\d{2}-\d{2}$/m, 'Changes top entry matches the bumped version' );
ok( $plain_readme ne '', 'plain README is tracked for release kwalitee compatibility' );
like( $plain_readme, qr/Developer Dashboard/, 'plain README identifies the distribution clearly' );
ok( $security_pod ne '', 'SECURITY.pod is tracked so the release tarball ships a security policy document' );
ok( $contributing_pod ne '', 'CONTRIBUTING.pod is tracked so the release tarball ships contribution guidance' );
like( $security_pod, qr/security\@manif3station\.local/i, 'SECURITY.pod includes a concrete private security contact address' );

for my $path (
    qw(
    bin/pjq
    bin/pyq
    bin/ptomq
    bin/pjp
    bin/jq
    bin/yq
    bin/tomq
    bin/propq
    bin/iniq
    bin/csvq
    bin/xmlq
    bin/of
    bin/open-file
    )
  )
{
    ok( !-e _repo_path($path), "$path is no longer shipped as a public executable" );
}

ok( -f _repo_path( 'bin', 'd2' ), 'bin/d2 is shipped as the real short d2 entrypoint' );
# Perl's -x on Windows goes by the file extension, so it is false for the
# extensionless bin/d2 whatever the file is. There the same property is
# read where it really lives: the executable bit recorded in the git index.
ok(
    $^O eq 'MSWin32' ? _git_index_mode( 'bin/d2' ) eq '100755' : -x _repo_path( 'bin', 'd2' ),
    'bin/d2 is shipped as an executable',
);

for my $module (
    qw(
    Developer::Dashboard::Folder
    Developer::Dashboard::DataHelper
    Developer::Dashboard::Zipper
    Developer::Dashboard::Runtime::Result
    )
  )
{
    like( $namespacing_guide, qr/\Q$module\E/, "Guide::Namespacing documents $module" );
}

unlike( $makefile, qr/bin\/pjq|bin\/pyq|bin\/ptomq|bin\/pjp|bin\/jq|bin\/yq|bin\/tomq|bin\/propq|bin\/iniq|bin\/csvq|bin\/xmlq|bin\/of|bin\/open-file/, 'Makefile.PL does not install generic helper commands into the global PATH' );
unlike( $makefile, qr/install\.sh|install\.ps1/, 'Makefile.PL does not install checkout bootstrap scripts into the CPAN script namespace' );
unlike( $makefile, qr/["']Test::Pod["']\s*=>\s*0/, 'Makefile.PL does not ship Test::Pod as a runtime prerequisite' );
unlike( $makefile, qr/["']HTTP::Daemon["']\s*=>\s*0/, 'Makefile.PL no longer declares unused HTTP::Daemon metadata' );
unlike( $makefile, qr/["']HTTP::Status["']\s*=>\s*0/, 'Makefile.PL no longer declares unused HTTP::Status metadata' );
like( $makefile, qr/["']HTTP::Tiny["']\s*=>\s*["']0\.096["']/, 'Makefile.PL pins Plack\x27s transitive HTTP::Tiny dependency at the fixed security release' );
my ($makefile_runtime_prereqs) = $makefile =~ /PREREQ_PM\s*=>\s*\{(.*?)\n\s*\},/s;
unlike( $makefile_runtime_prereqs // q{}, qr/["']FFI::(?:Platypus|CheckLib)["']\s*=>/, 'Makefile.PL has no FFI runtime prerequisite' );
unlike( $makefile, qr/FFI::(?:Platypus|CheckLib)/, 'Makefile.PL has no FFI recommendation or dependency' );
unlike( $cpanfile, qr/requires ['"]Test::Pod['"];/, 'cpanfile does not ship Test::Pod as an install-time prerequisite' );
like( $cpanfile, qr/requires ['"]HTTP::Tiny['"]\s*,\s*['"]0\.096['"];/, 'cpanfile pins Plack\x27s transitive HTTP::Tiny dependency at the fixed security release' );
like( $dist, qr/^HTTP::Tiny = 0\.096$/m, 'dist.ini pins Plack\x27s transitive HTTP::Tiny dependency at the fixed security release' );
my ($dist_runtime_prereqs) = $dist =~ /^\[Prereqs\]\s*\n(.*?)(?=^\[|\z)/ms;
unlike( $dist_runtime_prereqs // q{}, qr/^FFI::(?:Platypus|CheckLib)\s*=/m, 'dist.ini has no FFI runtime prerequisite' );
unlike( $dist // q{}, qr/FFI::(?:Platypus|CheckLib)/, 'dist.ini has no FFI recommendation or dependency' );
unlike( $cpanfile, qr/FFI::(?:Platypus|CheckLib)/, 'cpanfile has no FFI dependency or recommendation' );
unlike( $pbkdf2_module, qr/FFI::(?:Platypus|CheckLib)/, 'PBKDF2 runtime module does not load an FFI package' );
unlike( $watch_module, qr/FFI::(?:Platypus|CheckLib)/, 'watch runtime module does not load an FFI package' );

my %runtime_prereq_minimum = (
    'JSON::XS'               => '4.04',
    'YAML::XS'               => '0.903.0',
    'TOML::Parser'           => '0',
    'Capture::Tiny'          => '0.24',
    'Getopt::Long'           => '0',
    'Digest::MD5'            => '2.25',
    'Digest::SHA'            => '5.96',
    'Archive::Tar'           => '3.10',
    'Archive::Zip'           => '1.61',
    'MIME::Base64'           => '0',
    'Compress::Raw::Zlib'    => '2.220',
    'IO::Compress::Gzip'     => '2.220',
    'IO::Uncompress::Gunzip' => '2.220',
    'Cpanel::JSON::XS'       => '4.80',
    'Dancer2'                => '2.2.0',
    'YAML'                   => '1.30',
    'Plack'                  => '1.0056',
    'Socket'                 => '2.041',
    'Starman'                => '0.4019',
    'Storable'               => '3.41',
    'HTML::Parser'           => '3.84',
    'HTTP::Date'             => '6.08',
    'HTTP::Parser::XS'       => '0.18',
    'HTTP::Request'          => '0',
    'LWP::Protocol::https'   => '6.07',
    'LWP::UserAgent'         => '6.83',
    'Template'               => '3.103',
    'URI'                    => '5.36',
    'URI::Escape'            => '5.36',
    'XML::Parser'            => '2.48',
);
for my $module ( sort keys %runtime_prereq_minimum ) {
    my $minimum = $runtime_prereq_minimum{$module};
    my $makefile_value = $minimum eq '0' ? '0' : "['\"]\Q$minimum\E['\"]";
    my $cpanfile_re = $minimum eq '0'
        ? qr/requires ['"]\Q$module\E['"];/
        : qr/requires ['"]\Q$module\E['"]\s*,\s*['"]\Q$minimum\E['"];/;
    like( $makefile, qr/["']\Q$module\E["']\s*=>\s*$makefile_value/, "Makefile.PL declares runtime prerequisite $module at $minimum" );
    like( $cpanfile, $cpanfile_re, "cpanfile declares runtime prerequisite $module at $minimum" );
    like( $dist, qr/^\Q$module\E = \Q$minimum\E$/m, "dist.ini declares runtime prerequisite $module at $minimum" ) if $dist ne '';
}

# DD-789: URI below 5.36 carries CVE-2026-19953, so an unversioned requirement is
# a declaration that a vulnerable resolution is acceptable. The loop above already
# pins all three manifests to the SAME version, which is a consistency check - it
# would pass just as happily if this floor were lowered to 0 in every one of them
# at once. These assertions add the security constraint the consistency check
# cannot express, and they compare numerically so raising the floor later keeps
# passing while lowering or removing it fails.
#
# URI::Escape ships inside the URI distribution and tracks its version, so both
# are floored: advisories are published against distributions while manifests
# declare modules, and a floor on only one of them silently stops constraining
# the distribution the day the other requirement is removed.
for my $uri_module (qw(URI URI::Escape)) {
    my $declared = $runtime_prereq_minimum{$uri_module};
    ok(
        defined $declared && $declared ne '0' && version->parse($declared) >= version->parse('5.36'),
        "the canonical runtime floor for $uri_module is at least 5.36, so the declared chain cannot permit CVE-2026-19953"
    ) or diag( "canonical floor for $uri_module is " . ( defined $declared ? "'$declared'" : 'undefined' ) );
}
for my $helper (qw(_dashboard-core jq yq tomq propq iniq csvq xmlq of open-file workspace path paths ps1 encode decode indicator collector config auth api ask init cpan page action docker serve stop restart shell doctor housekeeper skills which upgrade)) {
    ok( -f _repo_path( 'share', 'private-cli', $helper ), "share/private-cli/$helper is shipped as a private helper asset" );
}
ok( -f _repo_path( 'share', 'public', 'js', 'jquery-4.0.0.min.js' ), 'share/public/js/jquery-4.0.0.min.js is shipped as a bundled public asset' );
ok( -f _repo_path( 'share', 'public', 'others', 'favicon.ico' ), 'share/public/others/favicon.ico is shipped as a bundled public asset' );
ok( -f _repo_path('install.sh'), 'repo-root install.sh is tracked for bootstrap installs' );
ok( -f _repo_path('install.ps1'), 'repo-root install.ps1 is tracked for Windows bootstrap installs' );
ok( -f _repo_path('aptfile'), 'repo-root aptfile is tracked for bootstrap installs' );
ok( -f _repo_path('apkfile'), 'repo-root apkfile is tracked for bootstrap installs' );
ok( -f _repo_path('brewfile'), 'repo-root brewfile is tracked for bootstrap installs' );

# Operator-local rule/planning files must never ship. .gitignore does not
# protect the tarball (Dist::Zilla's GatherDir gathers from disk, not git), so
# every one of these must be individually excluded in dist.ini and absent from
# any built release tarball.
my @operator_local_files = qw(
    agents.md
    AGENTS.md
    AGENTS.override.md
    CLAUDE.md
    DASHBOARD_IMPROVEMENT_PLAN.md
    ELLEN.md
    FIX.md
    FIXED_BUGS.md
    MISTAKE.md
    SCORECARD_ACTIONS.md
    SECURITY_CHECKS.md
    SKILL.md
    SKILLS.md
    SOFTWARE_SPEC.md
    TEST_PLAN.md
    TEST_PLAN_RESULTS.md
);
{
    my $dist = _slurp( _repo_path('dist.ini') );
    like(
        $dist,
        qr/^exclude_filename = nytprof\.out$/m,
        'dist.ini excludes a stray nytprof.out profiling artifact from release tarballs (DD-950)',
    );
    my $gitignore = _slurp( _repo_path('.gitignore') );
    for my $nytprof_pattern (qw(nytprof.out nytprof/)) {
        like(
            $gitignore,
            qr/^\Q$nytprof_pattern\E$/m,
            "$nytprof_pattern is git-ignored so a stray profiler run does not create an untracked leak candidate (DD-950)",
        );
    }
    for my $operator_file (@operator_local_files) {
        like(
            $dist,
            qr/^exclude_filename = \Q$operator_file\E$/m,
            "dist.ini excludes operator-local $operator_file from release tarballs",
        );
    }
}


# Text assertions alone only pin that the exclusion LINES exist; they cannot
# catch a pattern that is present but does not actually match the paths it is
# meant to stop. Compile every exclude_match out of dist.ini and apply it, so
# the exclusions are gated by meaning and not by spelling.
{
    my $dist_ini = _slurp( _repo_path('dist.ini') );
    my @exclude_match = map { qr/$_/ } ( $dist_ini =~ /^exclude_match = (.+)$/mg );
    ok( scalar @exclude_match > 0, 'dist.ini declares gatherable exclude_match patterns to apply' );

    my $excluded = sub {
        my ($path) = @_;
        return scalar grep { $path =~ $_ } @exclude_match;
    };

    my @must_be_excluded = qw(
        cover_db/coverage.html
        cover_db-p48-focus/coverage.html
        cover_db_named/coverage.html
        local/lib/perl5/Net/SSLeay.pod
        audit-local/lib/perl5/CPANSA/DB.pm
        logs/ft99.log
        even-terminal-2026-10-08T16-51-27-525Z.log
        Developer-Dashboard-9.99/lib/Developer/Dashboard.pm
        dogfood-output/screenshot.png
        pax-output/d2
        .worktrees/dd-432/lib/Developer/Dashboard.pm
        .developer-dashboard/config/auth.json
        _developer-dashboard/config/auth.json
        node_modules/left-pad/index.js
        bin/jq
        .claude/rules/tira-board-contract.md
        docs/gate-map.md
        examples/sample-dashboard.pl
        .github/workflows/test.yml
        nytprof/e-1-line.csv
        OLD_CODE/legacy-helper.pl
        Archive/lib/Developer/Dashboard.pm
        OldFiles/operator-data.json
        CODE/src/main.cpp
        test_by_michael/Dockerfile
        updates/2026-01-01-migrate.pl
        blogs/2026-release-notes.md
        script/coverage-gate
        integration/blank-env/run-integration.pl
        doc/testing.md
        README.md
        SECURITY.md
        README
    );
    ok( $excluded->($_), "dist.ini exclusions actually match $_ so it cannot be gathered" ) for @must_be_excluded;

    my @prune_directory = map { qr/$_/ } ( $dist_ini =~ /^prune_directory = (.+)$/mg );
    my $pruned = sub {
        my ($directory) = @_;
        return scalar grep { $directory =~ $_ } @prune_directory;
    };
    ok( $pruned->($_), "dist.ini prunes excluded generated directory $_ before walking it" )
      for qw(.worktrees node_modules test_by_michael cover_db-p48-focus cover_db_named Archive OldFiles CODE);

    # DERIVE BOTH HALVES, NOT ONE. The patterns above are compiled out of
    # dist.ini, so a new exclusion is picked up automatically - but the sample
    # paths are a hardcoded list, so a pattern nothing samples is compiled,
    # applied to nothing, and passes in silence. Nine of seventeen were in that
    # state, including ^docs/, ^\.claude/ and ^OLD_CODE/ (DD-766). This asserts
    # every declared exclusion is exercised, so adding an exclude_match without
    # a sample FAILS instead of quietly reducing what this block covers.
    for my $pat (@exclude_match) {
        ok( scalar( grep { $_ =~ $pat } @must_be_excluded ),
            "at least one sample path exercises the exclusion $pat" );
    }

    my @must_be_shipped = qw(
        lib/Developer/Dashboard.pm
        bin/d2
        t/15-release-metadata.t
        share/public/js/jquery-4.0.0.min.js
        CONTRIBUTING.pod
        SECURITY.pod
        install.sh
    );
    ok( !$excluded->($_), "dist.ini exclusions leave $_ in the release tarball" ) for @must_be_shipped;
}

# MANIFEST.SKIP is a separate exclusion mechanism from dist.ini's GatherDir
# exclude_match (used by the `make dist`/MakeMaker MANIFEST path rather than
# dzil's own build), and until now carried no test coverage of its own -
# assert both spellings of the runtime state root are excluded there too, the
# same way DD-432 excluded both hermes spellings in both files at once.
{
    my $manifest_skip = _slurp( _repo_path('MANIFEST.SKIP') );
    my @skip_pattern = map { qr/$_/ } split /\n/, $manifest_skip;
    like( $manifest_skip, qr/^\^\\\.developer-dashboard\/$/m, 'MANIFEST.SKIP excludes .developer-dashboard so operator runtime state does not leak into a MANIFEST-built tarball' );
    like( $manifest_skip, qr/^\^_developer-dashboard\/$/m, 'MANIFEST.SKIP excludes _developer-dashboard so a non-dot rename does not leak into a MANIFEST-built tarball (DD-432 class)' );
    for my $spelling (qw(.developer-dashboard _developer-dashboard)) {
        ok(
            ( scalar grep { "$spelling/config/auth.json" =~ $_ } @skip_pattern ),
            "MANIFEST.SKIP patterns actually match $spelling/config/auth.json, not merely name it",
        );
    }
}

my @required_tarball_paths = (
    "Developer-Dashboard-$version/install.sh",
    "Developer-Dashboard-$version/install.ps1",
    "Developer-Dashboard-$version/aptfile",
    "Developer-Dashboard-$version/apkfile",
    "Developer-Dashboard-$version/brewfile",
    "Developer-Dashboard-$version/share/public/js/jquery-4.0.0.min.js",
    "Developer-Dashboard-$version/share/public/others/favicon.ico",
);
my $matching_tarball = _repo_path("Developer-Dashboard-$version.tar.gz");
SKIP: {
    skip "matching release tarball $matching_tarball has not been built yet",
      10 + scalar(@required_tarball_paths) + scalar(@operator_local_files)
      if !-f $matching_tarball;

    my $tar = Archive::Tar->new;
    ok( $tar->read($matching_tarball), 'matching release tarball can be read for content assertions' );
    my @files = $tar->list_files;
    ok( scalar @files > 0, 'matching release tarball lists packaged files' );
    like( $files[0], qr{^Developer-Dashboard-\Q$version\E(?:/|\z)}, 'matching release tarball root matches the repo version' );
    my %files = map { $_ => 1 } @files;
    for my $required (@required_tarball_paths) {
        ok( $files{$required}, "$required is packaged into the release tarball" );
    }
    for my $operator_file (@operator_local_files) {
        ok(
            !$files{"Developer-Dashboard-$version/$operator_file"},
            "release tarball does not leak operator-local $operator_file",
        );
    }
# Per-ticket worktree sandboxes must be git-ignored, not merely untracked.
#
# Every ticket is worked in its own worktree cut from origin/master, named for
# the ticket reference, and merged back at the git gate. Each sandbox therefore
# holds an ENTIRE second checkout of this repository. Untracked was never
# protection: it relied on nobody ever running `git add -A` from the repo root,
# which is a convention rather than a guarantee, and one stray add would commit
# a whole checkout into master. dogfood-output/ is the same class - build spew
# and browser QA screenshots of the operator's machine.
{
    my $gitignore = _slurp( _repo_path('.gitignore') );
    for my $sandbox (qw(.worktrees dogfood-output)) {
        like(
            $gitignore,
            qr{^\Q$sandbox\E/$}m,
            "$sandbox/ is git-ignored so a stray add cannot commit a sandbox into master",
        );
    }

    my @tracked = grep { m{^\.worktrees/} || m{^dogfood-output/} }
      sort keys %tracked_repo_paths;
    is_deeply( \@tracked, [], 'no sandbox file is tracked in this repository' );
}

# .claude/ (93KB+ of operator rules) is excluded from the release TARBALL by
# dist.ini's exclude_match, but that is a claim about the build, not about the
# git INDEX (DD-673). `git add -f` bypasses .gitignore, so nothing before this
# assertion would have caught an accidental commit of operator tooling into
# this project's public history - it would have passed the tarball-exclusion
# gate (correctly excluded from the build) and every other existing check
# silently. Distinct from the owner's Q-057 decision, which accepted the risk
# of .claude/ having no backup - a question about loss, not publication.
{
    my $gitignore = _slurp( _repo_path('.gitignore') );
    like(
        $gitignore,
        qr{^\Q.claude/\E$}m,
        '.claude/ is git-ignored so a stray add cannot commit operator tooling into master',
    );

    my @tracked = grep { m{^\.claude/} }
      sort keys %tracked_repo_paths;
    is_deeply( \@tracked, [], 'no .claude/ file is tracked in this repository' );
}

    # Untracked-but-not-ignored working directories are the same leak class as
    # the operator files above: GatherDir reads the disk, so .gitignore never
    # protects the tarball. dogfood-output/ in particular holds browser QA
    # evidence and screenshots of the operator's machine.
    # local/ and audit-local/ are the CI's own dependency trees, created by
    # `cpanm -L local` and `cpanm -L audit-local` in the workflow that then builds
    # the tarball. dzil gathers from disk, so a build running after a dependency
    # install ships the dependencies: the PUBLISHED v4.25 carried 1206 local/ and
    # 47 audit-local/ members, including Net::SSLeay's compiled .so built for the
    # runner, and weighed 5.7MB against v4.22's 1.0MB (DD-522). It had never
    # shipped before only because no release since v4.22 ever reached the build
    # step at all.
    for my $leak_prefix (qw(dogfood-output .worktrees local audit-local)) {
        my @leaked = grep { m{^Developer-Dashboard-\Q$version\E/\Q$leak_prefix\E/} } @files;
        is(
            scalar @leaked,
            0,
            "release tarball carries no $leak_prefix/ member",
        );
    }
    # DD-950: a stray NYTProf profiling artifact leaked into the 4.46 tarball
    # because nothing named it - dist.ini gathers from disk (GatherDir), so an
    # untracked, ungitignored file left behind by a local `perl -d:NYTProf` run
    # ships exactly like a real source file. Same class of gap as the operator
    # files above, different cause (a dev-tool artifact, not a rules file).
    my @nytprof_leaked = grep { m{^Developer-Dashboard-\Q$version\E/nytprof(?:\.out|/)} } @files;
    is( scalar @nytprof_leaked, 0, 'release tarball carries no nytprof.out or nytprof/ member' );

    my @coverage_leaked = grep {
        m{^Developer-Dashboard-\Q$version\E/cover_db(?:[-_][^/]+)?(?:/|$)}
    } @files;
    is( scalar @coverage_leaked, 0,
        'release tarball carries no default or named Devel::Cover database members' );

    my $meta_member = "Developer-Dashboard-$version/META.json";
    ok( $files{$meta_member}, 'matching release tarball ships META.json for packaged prerequisite assertions' );
    my $meta_content = $tar->get_content($meta_member);
    unlike( $meta_content, qr/"Plack::Test"\s*:/, 'packaged metadata does not ship Plack::Test as an install prerequisite' );
    unlike( $meta_content, qr/"Test::Pod"\s*:/, 'packaged metadata does not ship Test::Pod as an install prerequisite' );
}

for my $doc ( grep { defined && $_ ne '' } ($manual) ) {
    like( $doc, qr/~\/\.developer-dashboard\/cli/, 'docs describe private helper extraction under the runtime cli root' );
    like( $doc, qr/\bof\b.*~\/\.developer-dashboard\/cli|~\/\.developer-dashboard\/cli.*\bof\b/s, 'docs describe private of/open-file helper staging' );
    like( $doc, qr/\bworkspace\b.*~\/\.developer-dashboard\/cli|~\/\.developer-dashboard\/cli.*\bworkspace\b/s, 'docs describe private workspace helper staging' );
    like( $doc, qr/d2 jq/, 'docs describe the renamed jq subcommand' );
    like( $doc, qr/d2 yq/, 'docs describe the renamed yq subcommand' );
    like( $doc, qr/d2 tomq/, 'docs describe the renamed tomq subcommand' );
    like( $doc, qr/d2 propq/, 'docs describe the renamed propq subcommand' );
    like( $doc, qr/d2 of \. jq|jq\.js.*jquery\.js|jquery\.js.*jq\.js/s, 'docs describe the scoped open-file ranking behaviour' );
    like( $doc, qr/Ok\\\.js\$|ok\.json|case-insensitive regex/i, 'docs describe regex-based scoped open-file matching explicitly' );
    like( $doc, qr/javax\.jws\.WebService|Maven source jar|~\/\.developer-dashboard\/cache\/open-file/i, 'docs describe Java source lookup through archives and cached Maven downloads' );
    like( $doc, qr/vim -p|C<vim -p>/, 'docs describe vim tab mode for blank-enter open-all' );
    like( $doc, qr/stream_data\(url, target, options, formatter\)|C<stream_data\(url, target, options, formatter\)>/, 'docs describe the bookmark stream_data helper' );
    like( $doc, qr/XMLHttpRequest/, 'docs describe incremental browser streaming through XMLHttpRequest' );
    like( $doc, qr/request-specific\s+token\s+form|carry(?:ing)?\s+those\s+token\s+values\s+across\s+matching\s+placeholders|(?:`\{\{token\}\}`|C<\{\{token\}\}>|\{\{token\}\})\s+placeholders/s, 'docs describe the request-token carry-over workflow' );
    like( $doc, qr/below\s+the\s+response\s+`pre`|below\s+the\s+response\s+C<pre>/s, 'docs describe the response tabs below the response pre box' );
    like( $doc, qr/d2 cpan(?: <Module\.\.\.>| E<lt>Module\.\.\.E<gt>)?|C<d2 cpan E<lt>Module\.\.\.E<gt>>/, 'docs describe the runtime-local d2 cpan command' );
    like( $doc, qr/ssl_subject_alt_names/, 'docs describe configured extra SSL SAN aliases and IPs' );
    like( $doc, qr/config\/api\.json|F<config\/api\.json>/, 'docs describe layered config/api.json machine auth for saved ajax routes' );
    like( $doc, qr/d2 api(?: add| rm| ls)?/, 'docs describe the d2 api management command for layered machine auth' );
    like( $doc, qr/X-DD-API-Key|x-dd-api-key/i, 'docs describe the API key header for saved ajax machine auth' );
    like( $doc, qr/X-DD-API-Secret|x-dd-api-secret/i, 'docs describe the API secret header for saved ajax machine auth' );
    like( $doc, qr/bin\/dashboard|d2 entrypoint|C<d2> entrypoint/, 'docs describe the d2 cpan implementation as entrypoint-local' );
    like( $doc, qr/config\/config\.json.*intact|preserves an existing .*config\/config\.json/s, 'docs describe non-destructive d2 init reruns' );
    like( $doc, qr/cli\/dd/, 'docs describe the dedicated dd helper namespace under the home runtime CLI root' );
    like( $doc, qr/config\.json.*\{\}|creates it as `\{\}`|creates it as C<\{\}>/s, 'docs describe empty-object config bootstrapping instead of example collector seeding' );
    like( $doc, qr/preserve(?:s|d)?\s+.*user-owned.*~\/\.developer-dashboard\/cli|~\/\.developer-dashboard\/cli.*user-owned.*preserve|non-destructive.*~\/\.developer-dashboard\/cli/s, 'docs describe non-destructive preservation of user-owned files under the home runtime CLI root' );
    like( $doc, qr/MD5.*skip(?:s|ping)?.*rewrit|skip(?:s|ping)?.*MD5.*rewrit/s, 'docs describe MD5-based skipping for unchanged managed init files' );
    like( $doc, qr/indicator\.icon.*Template Toolkit|TT-backed collector icons|icon_template/s, 'docs describe TT-backed collector icon rendering and persistence' );
    unlike( $doc, qr/(?:[A-Z_]+_IMPORT_FIXTURE|config\/[A-Za-z-]*dashboard)/, 'core docs and POD no longer mention extracted dashboard feature artifacts' );
    like( $doc, qr/cdr.*regex|regex.*cdr|which_dir.*regex/i, 'docs describe regex-based cdr and which_dir narrowing' );
    like( $doc, qr/sort keys %\$d|Perl expression.*\$d|\$d.*Perl expression/is, 'docs describe Perl-expression query support through $d' );
    like( $doc, qr/_attributes|_text|decoded XML tree|xmlq.*root\.value/is, 'docs describe decoded XML query output instead of a raw xml wrapper' );
    like( $doc, qr/share\/seeded-pages/, 'docs describe shipped seeded bookmark assets outside the main command script' );
    like( $doc, qr/distribution share dir|distribution share directory|cpanm install.*source checkout/s, 'docs describe installed seeded bookmark asset lookup through the dist share directory' );
    like( $doc, qr/stays thin for all built-in commands|thin for all built-in commands.*_dashboard-core|_dashboard-core.*share\/private-cli/s, 'docs describe the thin lazy loader path for all built-in commands' );
    like( $doc, qr/DD-OOP-LAYERS/, 'docs describe the layered runtime inheritance contract explicitly' );
    like( $doc, qr/placeholder.*missing|default .*missing placeholder/is, 'docs describe the placeholder missing collector-indicator state explicitly' );
    like( $doc, qr/inherited real collector state|parent-layer .*ok result/is, 'docs describe inherited collector indicator fallback when a child DD-OOP-LAYER only has placeholder missing state' );
    like( $doc, qr/raw TT\/HTML fragment files under `nav\/` also work|raw TT\/HTML fragment files under C<nav\/> also work|raw `nav\/\*\.tt` TT\/HTML fragment rendering/i, 'docs describe raw nav tt fragment support explicitly' );
    like( $doc, qr/local\/lib\/perl5/, 'docs describe layered runtime local Perl library exposure' );
    like( $doc, qr/LAST_RESULT/, 'docs describe the immediate previous-hook LAST_RESULT payload' );
    like( $doc, qr/RESULT_FILE|LAST_RESULT_FILE/, 'docs describe file-backed hook result overflow handling' );
    like( $doc, qr/\[\[STOP\]\]/, 'docs describe the explicit stderr stop marker for hook chains' );
    like( $doc, qr/\.go.*go run|go run.*\.go/s, 'docs describe direct executable Go command and hook dispatch through go run' );
    like( $doc, qr/\.js.*node|node.*\.js/s, 'docs describe direct executable JavaScript command and hook dispatch through node' );
    like( $doc, qr/\.py.*python|python.*\.py/s, 'docs describe direct executable Python command and hook dispatch through python' );
    like( $doc, qr/\.java.*javac.*java|javac.*\.java.*java/s, 'docs describe direct executable Java command and hook dispatch through javac and java' );
    like( $doc, qr/d2 hi|d2 foo/, 'docs include concrete custom-command examples for source-backed CLI dispatch' );
    unlike( $doc, qr/CPANManager/, 'docs do not describe a dedicated CPAN manager module for a removed browser workspace runtime driver flow' );
    like( $doc, qr/Developer::Dashboard::SKILLS/, 'docs point readers at the shipped skill POD module' );
    unlike( $doc, qr/standalone `of` and `open-file`|standalone of and open-file/, 'docs no longer advertise public standalone of/open-file executables' );
    unlike( $doc, qr/standalone `ticket` executable|standalone ticket executable/, 'docs no longer advertise a public standalone ticket executable' );
    like( $doc, qr/Developer::Dashboard::Runtime::Result/, 'docs use the namespaced Runtime::Result module name' );
    like( $doc, qr/Developer::Dashboard::Folder/, 'docs use the namespaced Folder module name' );
    like( $doc, qr/Folder->all|all_paths|new_from_all_folders|Collector->new_from_all_folders/, 'docs mention the public Perl path inventory API' );
    like( $doc, qr/d2 which/, 'docs mention the command inspection helper explicitly' );
    like( $doc, qr/COMMAND \/full\/path|HOOK \/full\/path/, 'docs describe the COMMAND and HOOK output shape for d2 which' );
    like( $doc, qr/--edit.*d2 open-file|d2 open-file.*--edit/s, 'docs describe d2 which --edit re-entering d2 open-file' );
    like( $doc, qr/Developer::Dashboard::EnvAudit/, 'docs mention the env provenance audit API' );
    like( $doc, qr/\.env\.pl|\.env/, 'docs describe layered env files explicitly' );
    like( $doc, qr/skill-local env files (?:load|are loaded) only when a skill command|skill env files only load when a skill command/i, 'docs describe skill-local env loading isolation' );
    like( $doc, qr/\.env.*before.*\.env\.pl|\.env\.pl.*after.*\.env/s, 'docs describe same-level .env before .env.pl ordering' );
    like( $doc, qr/\$NAME|\$\{NAME:-default\}|\$\{Namespace::function\(\):-default\}/, 'docs describe supported plain env expansion forms' );
    like( $doc, qr/whole-line `\/\/` comments|whole-line C<\/\/> comments|block comments.*multiple lines|block comments.*multi-line/i, 'docs describe supported .env comment syntax including // and block comments' );
    like( $doc, qr/vX\.XX\S*\s+tag\s+so\s+the\s+tag-triggered\s+GitHub\s+release\s+workflow/s, 'docs describe pushing a vX.XX tag as the trigger for the tag-driven GitHub release workflow' );
    like( $doc, qr/tarball,\s+checksum,\s+and\s+detached\s+signature\s+assets/s, 'docs name the tarball, checksum and detached signature assets that the release workflow publishes' );
    like( $doc, qr/Signed-Releases/, 'docs name the Signed-Releases Scorecard check that the published release assets back' );
    like( $doc, qr/\.intoto\.jsonl/, 'docs name the provenance asset, because signing alone leaves Signed-Releases capped below full marks' );
    like( $doc, qr/build\s+provenance/i, 'docs describe the release as carrying build provenance and not merely a signature' );
}

for my $doc (
    [ 'lib/Developer/Dashboard/Guide/Collectors.pod', $collectors_guide ],
    [ 'doc/housekeeper-rotation.md', $housekeeper_rotation_doc ],
  )
{
    my ( $label, $content ) = @{$doc};
    next if !defined $content || $content eq '';
    like(
        $content,
        qr/local .* explicit numeric timezone offset|explicit numeric timezone offset .* local/s,
        "$label documents that collector-visible timestamps follow the machine local timezone with an explicit offset",
    );
}

for my $doc ( grep { defined && $_ ne '' } ( $skill_guide, $skills_pod ) ) {
    like( $doc, qr/d2 skills install/, 'skill authoring docs explain installation' );
    like( $doc, qr/d2 skills install browser foo\/bar git\@github\.com:user\/example-skill\.git/, 'skill authoring docs explain multi-source skill installs' );
    like( $doc, qr/d2 skill list|C<d2 skill>/, 'skill authoring docs explain the singular skill management alias' );
    like( $doc, qr/\.gitignore.*skills\/<repo-name>\/|\.gitignore.*skills\/E<lt>repo-nameE<gt>\//s, 'skill authoring docs explain home gitignore skill tree registration' );
    like( $doc, qr/\/absolute\/path\/to\/example-skill/, 'skill authoring docs explain direct local skill installs' );
    like( $doc, qr/\.git\/.*\.env.*VERSION|\.env.*VERSION.*\.git\//is, 'skill authoring docs explain local skill qualification' );
    like( $doc, qr/d2 example-skill\.hello/, 'skill authoring docs explain dotted command dispatch' );
    unlike( $doc, qr/d2 skill example-skill/, 'skill authoring docs no longer describe the removed singular dispatcher' );
    like( $doc, qr{~/.developer-dashboard/skills/<repo-name>/|F<~/.developer-dashboard/skills/E<lt>repo-nameE<gt>/>}, 'skill authoring docs describe the isolated skill root' );
    like( $doc, qr/DD-OOP-LAYERS.*skill|skill.*DD-OOP-LAYERS/is, 'skill authoring docs describe layered skill lookup through DD-OOP-LAYERS' );
    like( $doc, qr/deepest.*shadow|shadow.*deepest|deepest matching repo name/is, 'skill authoring docs describe deepest-layer skill shadowing' );
    like( $doc, qr/cli\/<command>\.d|cli\/E<lt>commandE<gt>\.d/, 'skill authoring docs explain skill hook directories' );
    like( $doc, qr/dashboards\//, 'skill authoring docs explain skill bookmark storage' );
    like( $doc, qr{/app/<repo-name>|/app/E<lt>repo-nameE<gt>|/skill/<repo-name>/bookmarks/<id>|/skill/E<lt>repo-nameE<gt>/bookmarks/E<lt>idE<gt>}, 'skill authoring docs explain skill bookmark routes' );
    like( $doc, qr{/ajax/<repo-name>/|/ajax/E<lt>repo-nameE<gt>/|/js/<repo-name>/|/css/<repo-name>/|/others/<repo-name>/}, 'skill authoring docs explain skill-local ajax and public asset routes' );
    like( $doc, qr/TITLE:.*BOOKMARK:.*HTML:.*CODE1:/s, 'skill authoring docs explain bookmark section syntax' );
    like( $doc, qr/fetch_value\(|stream_value\(|stream_data\(/, 'skill authoring docs explain bookmark browser helpers' );
    like( $doc, qr/Ajax\(file\s*=>\s*'name'|C<Ajax\(file =E<gt> 'name'/, 'skill authoring docs explain saved Ajax endpoints' );
    like( $doc, qr/nav\/\*\.tt|nav\/foo\.tt/, 'skill authoring docs explain nav bookmark structure' );
    like( $doc, qr{~/.developer-dashboard/cli/<command>\.d|~/.developer-dashboard/cli/E<lt>commandE<gt>\.d}, 'skill authoring docs explain dashboard-wide custom CLI hooks' );
    like( $doc, qr/DEVELOPER_DASHBOARD_SKILL_ROOT/, 'skill authoring docs explain the skill command environment' );
    like( $doc, qr/LAST_RESULT/, 'skill authoring docs explain previous-hook payloads' );
    like( $doc, qr/RESULT_FILE|LAST_RESULT_FILE/, 'skill authoring docs explain file-backed hook result overflow handling' );
    like( $doc, qr/\[\[STOP\]\]/, 'skill authoring docs explain explicit hook stop markers' );
    like( $doc, qr/_example-skill|_<repo-name>|_E<lt>repo-nameE<gt>|_something/, 'skill authoring docs explain underscored skill config merge keys' );
    like( $doc, qr/aptfile/, 'skill authoring docs explain isolated apt dependency installation' );
    like( $doc, qr/cpanfile/, 'skill authoring docs explain isolated dependency installation' );
    like( $doc, qr/config\/docker/, 'skill authoring docs explain skill docker roots' );
    like( $doc, qr/FAQ/i, 'skill authoring docs include an FAQ section' );
    unlike( $doc, qr/FORM\.TT:|FORM:/, 'skill authoring docs no longer document removed FORM bookmark directives' );
}

for my $path (@doc_paths) {
    my $doc = _slurp($path);
    unlike( _strip_legacy_namespace_mentions($doc), qr/\blegacy\b/i, "$path no longer mentions the retired internal wording" );
    unlike( $doc, qr/`FORM\.TT:`|`FORM:`|\bFORM\.TT\b/, "$path no longer documents removed FORM bookmark directives" );
}

for my $path (@pod_paths) {
    my $pod = _extract_pod( _slurp($path) );
    unlike( _strip_legacy_namespace_mentions($pod), qr/\blegacy\b/i, "$path POD no longer mentions the retired internal wording" );
    unlike( $pod, qr/C<FORM\.TT:>|C<FORM:>|\bFORM\.TT\b/, "$path POD no longer documents removed FORM bookmark directives" );
}

# DD-434: the auth regression test's own POD is security documentation, so it
# must describe the DNS-rebinding admin-trust invariant as enforced rather than
# as an open gap, and must not describe an unfinished action item the file
# does not carry. DD-387 closed that gap; the POD went stale behind it and
# told readers a loopback admin-elevation hole was merely "documented" and
# still open.
{
    my $auth_hunt      = _slurp( _repo_path( 't', '57-hunt-auth.t' ) );
    my $auth_hunt_pod  = _extract_pod($auth_hunt);
    my $auth_hunt_body = $auth_hunt;
    $auth_hunt_body =~ s/\n__END__\n.*\z//s;

    unlike( $auth_hunt_pod, qr/gap that remains/i, 'auth regression POD no longer calls the DNS-rebinding gap outstanding' );
    unlike( $auth_hunt_pod, qr/\bresidual\b/i,     'auth regression POD no longer calls the DNS-rebinding trust decision residual' );
    unlike( $auth_hunt_pod, qr/still[- ]open/i,    'auth regression POD no longer calls the DNS-rebinding tightening still open' );
    unlike( $auth_hunt_pod, qr/\bTODO\b/,          'auth regression POD no longer cites a TODO block' );
    unlike( $auth_hunt_body, qr/\bTODO\b/,         'auth regression test body carries no TODO block for its POD to cite' );
    like( $auth_hunt_pod, qr/DNS-rebinding/,       'auth regression POD still names the DNS-rebinding invariant it guards' );
    like( $auth_hunt_body, qr/DNS-rebinding admin-trust/, 'auth regression test body still pins the DNS-rebinding admin-trust invariant' );
}

for my $doc ( grep { defined && $_ ne '' } ($manual) ) {
    like( $doc, qr/install\.sh/, 'manual documents the repo bootstrap installer' );
    like( $doc, qr/cpanm --no-wget --notest Developer::Dashboard/, 'manual documents the repo bootstrap installer cpanm contract' );
    like( $doc, qr/aptfile.*apkfile.*brewfile|aptfile.*brewfile.*apkfile|apkfile.*aptfile.*brewfile|apkfile.*brewfile.*aptfile|brewfile.*aptfile.*apkfile|brewfile.*apkfile.*aptfile/is, 'manual documents the repo bootstrap package manifests' );
    like( $doc, qr/checkout-only.*install\.sh|install\.sh.*checkout-only/is, 'manual documents install.sh as a checkout-only bootstrap script instead of an installed CPAN command' );
    like( $doc, qr/checkout-only.*install\.ps|install\.ps.*checkout-only/is, 'manual documents install.ps1 as a checkout-only bootstrap script instead of an installed CPAN command' );
    like( $doc, qr/PowerShell.*install\.ps|install\.ps.*PowerShell/is, 'manual documents install.ps1 as the Windows bootstrap entrypoint' );
    like( $doc, qr/d2 skills install/, 'manual documents skill installation' );
    like( $doc, qr/d2 skills install browser foo\/bar git\@github\.com:user\/example-skill\.git/, 'manual documents multi-source skill installation' );
    like( $doc, qr/d2 skill list|`d2 skill`/, 'manual documents the singular skill management alias' );
    like( $doc, qr/\.gitignore.*skills\/<repo-name>\//s, 'manual documents home gitignore skill tree registration' );
    like( $doc, qr/d2 skills install \/absolute\/path\/to\/example-skill/, 'manual documents direct local skill installation' );
    like( $doc, qr/d2 skills uninstall/, 'manual documents skill uninstallation' );
    like( $doc, qr/Update registered skills.*d2 skills install/s, 'manual documents bare install as the registered-skill update command' );
    like( $doc, qr/-o json.*raw result payload|raw result payload.*-o json/s, 'manual documents JSON output as an explicit skill install option' );
    like( $doc, qr/d2 skills enable/, 'manual documents skill enablement' );
    like( $doc, qr/d2 skills disable/, 'manual documents skill disablement' );
    like( $doc, qr/d2 skills usage/, 'manual documents skill usage inspection' );
    like( $doc, qr/d2 skills list -o json|d2 skills usage example-skill -o json|default output is a readable multi-section summary|default output is a padded table/is, 'manual documents the human-summary plus explicit JSON contract for skill inspection' );
    like( $doc, qr/d2 skills list -o json/, 'manual documents explicit JSON output for the skills list' );
    like( $doc, qr/default output is a padded table|default output is a .*table/i, 'manual documents table as the default skills list output' );
    like( $doc, qr/d2 example-skill\.somecmd/, 'manual documents dotted isolated skill command dispatch' );
    like( $doc, qr/d2 example-skill\.foo\.bar\.baz|skills\/foo\/skills\/bar\/cli\/baz/, 'manual documents dotted dispatch for multi-level nested skills/<repo>/cli commands' );
    unlike( $doc, qr/d2 skill example-skill/, 'README no longer documents the removed singular dispatcher' );
    like( $doc, qr/aptfile/, 'manual documents skill apt dependency bootstrap' );
    like( $doc, qr/_example-skill|_<repo-name>/, 'manual documents underscored skill config merge keys' );
    like( $doc, qr{/app/<repo-name>|/app/<repo-name>/<page>}, 'manual documents app-style skill routes' );
    like( $doc, qr{/ajax/<repo-name>/|/ajax/E<lt>repo-nameE<gt>/|/js/<repo-name>/|/css/<repo-name>/|/others/<repo-name>/}, 'manual documents skill-local ajax and public asset routes' );
    like( $doc, qr/disabled skills.*re-enabled|re-enabled.*disabled skills/is, 'manual documents disabled-skill runtime exclusion and restoration' );
    like( $doc, qr/DD-OOP-LAYERS.*skills|skills.*DD-OOP-LAYERS/is, 'manual documents layered skill lookup through DD-OOP-LAYERS' );
    like( $doc, qr/deepest.*shadow|shadow.*deepest|deepest matching repo name/is, 'manual documents deepest-layer skill shadowing' );
    like( $doc, qr/fix -> test -> commit -> push -> rerun scorecard/, 'manual documents the post-commit Scorecard enforcement loop explicitly' );
    like( $doc, qr/git-push-mf|~\/bin\/git-push-mf/, 'manual documents the authenticated push helper in the Scorecard timing flow' );
    like( $doc, qr/Do not treat Scorecard as a pre-commit local gate/, 'manual documents that live Scorecard runs happen after local gates and commit/push' );
    like( $doc, qr/after the\s+normal\s+`prove -lr t`\s+test gate|after the\s+normal\s+C<prove -lr t>\s+test gate/is, 'manual documents the explicit post-test numeric coverage QA gate ordering' );
    like( $doc, qr/every change, not only releases|not only releases.*every change|every change.*not only releases/is, 'manual documents the per-change numeric coverage QA gate scope' );
    like( $doc, qr/target is 100\.0 on all four metrics/is, 'manual documents numeric 100 percent library coverage as a completion gate on every metric' );
}
like( $release_doc, qr/dzil build/, 'release doc still documents the dzil build step' ) if $release_doc ne '';
like( $release_doc, qr/OWASP ASVS 5\.0|ASVS 5\.0/, 'release doc references the current OWASP ASVS gate version' ) if $release_doc ne '';
like( $release_doc, qr/OWASP Top 10/i, 'release doc references OWASP Top 10 coverage as part of the security gate' ) if $release_doc ne '';
like( $release_doc, qr/tag pushes.*signed GitHub release path|signed GitHub release path.*tag pushes/is, 'release doc keeps vX.XX tags dedicated to the signed GitHub release path' ) if $release_doc ne '';
like( $release_doc, qr/CPAN upload workflow.*manual-only|manual-only.*CPAN upload workflow/is, 'release doc states that GitHub-hosted CPAN upload stays manual-only' ) if $release_doc ne '';
like( $release_doc, qr/exactly one unpacked\s+`Developer-Dashboard-X\.XX\/`\s+build directory and exactly one matching\s+`Developer-Dashboard-X\.XX\.tar\.gz`\s+tarball/s, 'release doc describes the enforced single-build-dir and single-tarball invariant' ) if $release_doc ne '';
like(
    $release_doc,
    qr/cpanm .*--notest.*Developer-Dashboard-(?:X\.XX|\d+\.\d+)\.tar\.gz|cpanm .*Developer-Dashboard-(?:X\.XX|\d+\.\d+)\.tar\.gz.*--notest/,
    'release doc still documents tarball installation verification with cpanm --notest after the source-tree gates',
) if $release_doc ne '';
like( $install_bootstrap_doc, qr/install\.sh/, 'bootstrap install doc names the repo installer entrypoint' ) if $install_bootstrap_doc ne '';
like(
    $install_bootstrap_doc,
    qr/cpanm --no-wget --notest(?:\s+\.)?|DD_INSTALL_CPAN_TARGET.*cpanm --no-wget --notest|clone(?:d)? GitHub `master` checkout/is,
    'bootstrap install doc explains the current user-space cpanm install contract',
) if $install_bootstrap_doc ne '';
like( $install_bootstrap_doc, qr/aptfile.*apkfile.*brewfile|aptfile.*brewfile.*apkfile|apkfile.*aptfile.*brewfile|apkfile.*brewfile.*aptfile|brewfile.*aptfile.*apkfile|brewfile.*apkfile.*aptfile/is, 'bootstrap install doc explains all bootstrap package manifests' ) if $install_bootstrap_doc ne '';
like( $testing_doc, qr/after the\s+normal\s+`prove -lr t`\s+test gate/is, 'testing doc documents the explicit post-test numeric coverage QA gate ordering' ) if $testing_doc ne '';
like( $testing_doc, qr/every change, not only releases|not only releases.*every change|every change.*not only releases/is, 'testing doc documents the per-change numeric coverage QA gate scope' ) if $testing_doc ne '';
like( $testing_doc, qr/target is 100\.0 on \*\*all four\*\* metrics/is, 'testing doc documents numeric 100 percent library coverage as a completion gate on every metric' ) if $testing_doc ne '';
like( $security_checks_doc, qr/ASVS 5\.0|OWASP ASVS 5\.0/, 'security checks doc references the current OWASP ASVS gate version explicitly' ) if $security_checks_doc ne '';
like( $security_checks_doc, qr/V1 .*Architecture|V14 .*Configuration/s, 'security checks doc covers the full OWASP ASVS chapter span instead of only a narrow baseline subset' ) if $security_checks_doc ne '';
like( $security_checks_doc, qr/OWASP Top 10/i, 'security checks doc cross-maps the repo gate to the OWASP Top 10' ) if $security_checks_doc ne '';
like( $security_doc, qr/ASVS 5\.0|OWASP ASVS 5\.0/, 'security guidance doc references the current OWASP ASVS gate version explicitly' ) if $security_doc ne '';
like( $security_doc, qr/V1 .*Architecture|V14 .*Configuration/s, 'security guidance doc covers the full OWASP ASVS chapter span' ) if $security_doc ne '';
like( $security_doc, qr/OWASP Top 10/i, 'security guidance doc references OWASP Top 10 coverage' ) if $security_doc ne '';
like( $owasp_sow_doc, qr/OWASP ASVS 5\.0|ASVS 5\.0/, 'OWASP SOW doc names the current ASVS generation explicitly' ) if $owasp_sow_doc ne '';
like( $owasp_sow_doc, qr/V1 .*Architecture|V14 .*Configuration/s, 'OWASP SOW doc covers the full ASVS chapter span' ) if $owasp_sow_doc ne '';
like( $owasp_sow_doc, qr/OWASP Top 10/i, 'OWASP SOW doc cross-maps the work to OWASP Top 10' ) if $owasp_sow_doc ne '';
like( $owasp_sow_doc, qr/OWASP-aligned|OWASP-gated/i, 'OWASP SOW doc states the currently safe public claim wording' ) if $owasp_sow_doc ne '';
like( $owasp_sow_doc, qr/Do not claim .*OWASP compliant|blanket .*OWASP compliant/i, 'OWASP SOW doc forbids an unqualified compliance claim until the closure criteria are met' ) if $owasp_sow_doc ne '';
like( $agents_override, qr/DD-OOP-LAYERS/, 'AGENTS.override.md documents the layered runtime contract' ) if $agents_override ne '';
like( $agents_override, qr/FULL-POD-DOC/, 'AGENTS.override.md documents the FULL-POD-DOC rule' ) if $agents_override ne '';
unlike( $readme, qr/FULL-POD-DOC/, 'README no longer embeds the contributor-only FULL-POD-DOC contract in the product manual' ) if $readme ne '';
unlike( $pm, qr/FULL-POD-DOC/, 'main module POD no longer embeds the contributor-only FULL-POD-DOC contract' );
unlike( $readme, qr/\b[A-Za-z0-9_\/.-]+\.md\b/, 'README does not point readers at repo-internal markdown filenames' ) if $readme ne '';
unlike( $pm, qr/\b[A-Za-z0-9_\/.-]+\.md\b/, 'main module POD does not point readers at repo-internal markdown filenames' );
unlike( $readme, qr/real\s+inputs.*outputs|outputs.*real\s+inputs/is, 'README no longer carries file-level FULL-POD-DOC contributor guidance' ) if $readme ne '';
unlike( $pm, qr/real\s+inputs.*outputs|outputs.*real\s+inputs/is, 'main module POD no longer carries file-level FULL-POD-DOC contributor guidance' );
unlike( $readme, qr/common\s+path.*edge|edge.*common\s+path/is, 'README no longer carries the contributor example-bank wording' ) if $readme ne '';
unlike( $pm, qr/common\s+path.*edge|edge.*common\s+path/is, 'main module POD no longer carries the contributor example-bank wording' );
like( $faq_guide, qr/How is the browser UI served\?|browser UI runs as the dashboard web service.*d2 serve/is, 'Guide::FAQ explains the browser service entrypoint instead of framing it as a framework requirement' );
unlike( $pm, qr/=head2 Does it require a web framework\?/m, 'main module no longer carries the misleading web framework FAQ heading' );
unlike( $readme, qr/minimal HTTP layer implemented with core Perl-oriented modules/i, 'README no longer claims the web stack avoids a framework' ) if $readme ne '';
unlike( $pm, qr/minimal HTTP layer implemented with core Perl-oriented modules/i, 'main module no longer claims the web stack avoids a framework' );
like( $faq_guide, qr/LWP::UserAgent.*open-file|open-file.*LWP::UserAgent/is, 'Guide::FAQ describes active LWP::UserAgent usage' );
unlike( $readme, qr/no outbound HTTP client in the core runtime/i, 'README no longer claims outbound HTTP is unused' ) if $readme ne '';
unlike( $pm, qr/no outbound HTTP client in the core runtime/i, 'main module POD no longer claims outbound HTTP is unused' );

my $main_see_also = _section_body( $pm, 'SEE ALSO' );
like( $main_see_also, qr/L<Developer::Dashboard::Guide::Namespacing>/, 'main module SEE ALSO links to the namespacing guide, home of Main Concepts' );
like( $main_see_also, qr/L<Developer::Dashboard::Guide::Collectors>/, 'main module SEE ALSO links to the collectors guide' );
like( $main_see_also, qr/L<Developer::Dashboard::Guide::Runtime>/, 'main module SEE ALSO links to the runtime guide' );
like( $main_see_also, qr/L<Developer::Dashboard::Guide::Skills>/, 'main module SEE ALSO links to the skills guide' );
unlike(
    $main_see_also,
    qr/L<Developer::Dashboard::PathRegistry>|L<Developer::Dashboard::PageStore>|L<Developer::Dashboard::CollectorRunner>|L<Developer::Dashboard::Prompt>/,
    'main module SEE ALSO avoids brittle private-module links that can degrade into broken rendered targets',
);
unlike(
    $pm,
    qr/L<Developer::Dashboard::(?!Guide::)[A-Za-z:]+>/,
    'main module product manual avoids brittle private-module POD links and stays self-contained, the Guide pods aside',
);

# R497 (item 38): the documentation standard as standing rules, so a future
# change cannot drift from it silently. Rule 1: every shipped module and
# helper carries a distinct, non-stock NAME abstract. Rule 2: every image
# referenced from any POD file exists in docs/images/ at the path its
# reference names, carries alt text (the caption carrier, per Michael's
# ruling), and has its source beside it. Rule 3: a built-in command or a
# public option named in the code must appear in the manual set, with a
# shrink-only known-missing register for the pre-existing gaps.

# The stock patterns are data: when a documentation phase names a line it
# removes as stock, the pattern joins this list and any file still carrying
# it fails. Seeded with the pure-filler template - an abstract that says
# nothing beyond "module for the Developer Dashboard".
my @STOCK_ABSTRACT_PATTERNS = (
    qr/\A(?:perl\s+)?(?:module|helper|utility|utilities)\s+for\s+(?:the\s+)?(?:developer\s+dashboard|d2)\z/i,
    qr/\Aprivate built-in command wrapper for Developer Dashboard\z/,
    qr/\Aprivate open-file helper for Developer Dashboard\z/,
);

# The known-non-distinct register: share/private-cli helpers that still
# carry a shared stock abstract. Phase 2 (PR #130) burned the original 20
# entries down; what remains is listed here. An entry is valid only while
# the file's abstract is unchanged and still shared, so the register can
# only shrink as each helper gets its own abstract.
my %KNOWN_NON_DISTINCT_ABSTRACT = (
    'share/private-cli/of' => 'private open-file helper for Developer Dashboard',
    'share/private-cli/open-file' => 'private open-file helper for Developer Dashboard',
);

my %abstract_owner;
my %abstract_by_path;
my @shipped_doc_paths = _shipped_perl_doc_paths();
for my $path (@shipped_doc_paths) {
    my $abstract = _name_abstract( _extract_pod( _slurp($path) ) );
    $abstract_by_path{$path} = $abstract;
    # The owner tally governs the distinctness check, which registered
    # files never face - so registered paths stay out of the tally and
    # the count reflects only the unregistered population (R537).
    $abstract_owner{$abstract}++
        if defined $abstract && $abstract ne ''
        && !exists $KNOWN_NON_DISTINCT_ABSTRACT{ _tracked_key($path) };
}
for my $path (@shipped_doc_paths) {
    my $abstract = $abstract_by_path{$path};
    ok( defined $abstract && $abstract ne '', "$path carries a NAME abstract" )
        or diag( "$path: " . _name_abstract_problem( _extract_pod( _slurp($path) ) ) );
    next if !defined $abstract || $abstract eq '';
    if ( exists $KNOWN_NON_DISTINCT_ABSTRACT{ _tracked_key($path) } ) {
        ok(
            $abstract eq $KNOWN_NON_DISTINCT_ABSTRACT{ _tracked_key($path) },
            "$path NAME abstract is a registered shared stock abstract (register must shrink)",
        );
        next;
    }
    ok( $abstract_owner{$abstract} == 1, "$path NAME abstract is distinct" )
        or diag "abstract shared by $abstract_owner{$abstract} files: $abstract";
    for my $pattern (@STOCK_ABSTRACT_PATTERNS) {
        unlike( $abstract, $pattern, "$path NAME abstract is not a stock line" );
    }
}
for my $key ( sort keys %KNOWN_NON_DISTINCT_ABSTRACT ) {
    my ($path) = grep { _tracked_key($_) eq $key } @shipped_doc_paths;
    ok( defined $path, "known-non-distinct entry '$key' still names a shipped file (register must shrink)" );
}

# Rule 2. A reference is an img tag or a docs/images/ path named in the POD.
# Michael's ruling: alt text alone satisfies the standard - the alt text is
# the caption carrier (R506, collapsed to a single check by R520), so a
# reference with missing or empty alt fails the one alt text check; a bare
# path reference carries no alt text and fails it, by design.
my @image_references;
for my $path ( _perl_doc_paths(), _guide_pod_paths() ) {
    my $pod = $path =~ /\.pod\z/ ? _slurp($path) : _extract_pod( _slurp($path) );
    for my $ref ( _pod_image_references($pod) ) {
        push @image_references, { %{$ref}, from => $path };
    }
}

# Population guard: the extractor must find a reference in a known string,
# so an empty real population cannot pass silently because extraction broke.
# The extractor has two paths - the img-tag path and the bare docs/images/
# prose path - and each is guarded separately (R521), so one path breaking
# cannot hide behind the other still working. A count alone cannot tell the
# paths apart (a broken img-tag path still yields one reference, found by
# the bare path with no alt text), so the img-tag guard also asserts the
# alt text, which only the img-tag path captures.
my @img_guard_refs = _pod_image_references('<img src="https://raw.githubusercontent.com/manif3station/developer-dashboard/master/docs/images/guard.png" alt="guard" title="guard caption">');
is(
    scalar(@img_guard_refs),
    1,
    'image reference extractor finds a known img-tag reference (population guard)',
);
is(
    $img_guard_refs[0]{alt} // '',
    'guard',
    'and reads its alt text, which only the img-tag path captures (population guard)',
);
is(
    scalar( _pod_image_references('The flow is drawn in docs/images/guard-bare.png beside the text.') ),
    1,
    'image reference extractor finds a known bare-path reference (population guard)',
);

for my $ref ( sort { $a->{file} cmp $b->{file} || $a->{from} cmp $b->{from} } @image_references ) {
    my $file = $ref->{file};
    ok( -e _repo_path( 'docs', 'images', $file ), "referenced image docs/images/$file exists (referenced from $ref->{from})" );
    # Michael's ruling: alt text alone satisfies the standard.
    ok( defined $ref->{alt} && $ref->{alt} ne '', "docs/images/$file reference carries alt text (the caption, per Michael's ruling) (referenced from $ref->{from})" );
    my ($stem) = $file =~ /\A(.+)\.[^.]+\z/;
    # The source conventions, as the visuals programme actually keeps them
    # (R505): a screenshot's session text sits beside it as <stem>-session.txt,
    # a diagram's draw script lives at script/draw-<stem>.py, and a bare
    # <stem>.<ext> beside the image still counts. Anything else is source-less
    # and fails, so the widened matcher keeps its bite.
    my @sources = grep { -e $_ } (
        ( map { _repo_path( 'docs', 'images', "$stem.$_" ) } qw(txt md pl py sh) ),
        _repo_path( 'docs', 'images', "$stem-session.txt" ),
        _repo_path( 'script', "draw-$stem.py" ),
    );
    ok( scalar(@sources) >= 1, "docs/images/$file has its source beside it (session text or draw script)" );
}

# Rule 3. The code side is the CLI::Help registry itself: command_names,
# actions_for and the rendered help text carry every built-in command path
# and every public option the code names. The module is loaded with the use
# declarations at the top of this file (R523), so a load failure is a
# compile-time error, never a die mid-test-stream.
my %registry_path;
my %registry_option;
for my $command ( Developer::Dashboard::CLI::Help::command_names() ) {
    $registry_path{$command} = 1;
    for my $action ( Developer::Dashboard::CLI::Help::actions_for($command) ) {
        $registry_path{"$command $action"} = 1;
    }
    my $help = Developer::Dashboard::CLI::Help::help_text($command);
    while ( $help =~ /(--[A-Za-z][A-Za-z0-9_-]*)/g ) {
        $registry_option{$1} = 1;
    }
}

# The known-missing register: pre-existing manual gaps, triaged by hand at
# R497. An entry fails the moment it stops being missing or stops existing
# in the registry, so the register can only shrink and never goes stale.
my @KNOWN_MISSING_PATHS = (
    'ask',
    'auth list-users',
    'collector inspect',
    'collector job',
    'collector start',
    'collector write-result',
    'config show',
    'decode',
    'encode',
    'file locate',
    'indicator refresh-core',
    'indicator set',
    'page source',
    'page urls',
    'path cdr',
    'path complete-cdr',
    'path locate',
    'shell powershell',
    'shell pwsh',
    'upgrade',
);

my @KNOWN_MISSING_OPTIONS = (
    '--claude',
    '--codex',
    '--color',
    '--copilot',
    '--cwd',
    '--docker',
    '--docs',
    '--endit',
    '--file',
    '--gemini',
    '--indicator',
    '--max-age',
    '--model',
    '--new',
    '--no-color',
    '--no-dry-run',
    '--no-edit',
    '--no-fix',
    '--no-foreground',
    '--no-memory',
    '--no-no-indicators',
    '--no-online',
    '--no-print',
    '--no-ssl',
    '--nova',
    '--online',
    '--output',
    '--reset',
    '--width',
);

my %known_missing_path   = map { $_ => 1 } @KNOWN_MISSING_PATHS;
my %known_missing_option = map { $_ => 1 } @KNOWN_MISSING_OPTIONS;

for my $path ( sort keys %registry_path ) {
    next if $known_missing_path{$path};
    ok( _manual_documents_path( $manual, $path ), "manual documents the built-in command path '$path'" );
}
for my $path (@KNOWN_MISSING_PATHS) {
    ok(
        exists $registry_path{$path} && !_manual_documents_path( $manual, $path ),
        "known-missing command path '$path' is still missing and still in the registry (register must shrink)",
    );
}
# The option match is a full token, never a prefix (R522 assessment, R526
# widening): the lookahead rejects a following character from the whole
# token alphabet - letters of either case, digits, hyphen, underscore - so
# --no-edit does not match the manual's --no-editor, and --output does not
# match --outputFoo.
for my $option ( sort keys %registry_option ) {
    next if $known_missing_option{$option};
    ok( $manual =~ /\Q$option\E(?![A-Za-z0-9_-])/, "manual documents the public option '$option'" );
}
for my $option (@KNOWN_MISSING_OPTIONS) {
    ok(
        exists $registry_option{$option} && $manual !~ /\Q$option\E(?![A-Za-z0-9_-])/,
        "known-missing option '$option' is still missing and still in the registry (register must shrink)",
    );
}

for my $path ( _perl_doc_paths() ) {
    my $content = _slurp($path);
    like( $content, qr/^__END__$/m, "$path keeps Perl POD after __END__" );
    like( $content, qr/^=head1 NAME$/m, "$path documents NAME" );
    unlike( _extract_pod($content), qr/\b[A-Za-z0-9_\/.-]+\.md\b/, "$path POD does not point readers at repo-internal markdown filenames" );
    next if _same_path( $path, _repo_path( 'lib', 'Developer', 'Dashboard.pm' ) );
    like( $content, qr/^=head1 PURPOSE$/m, "$path documents PURPOSE" );
    like( $content, qr/^=head1 WHY IT EXISTS$/m, "$path documents WHY IT EXISTS" );
    like( $content, qr/^=head1 WHEN TO USE$/m, "$path documents WHEN TO USE" );
    like( $content, qr/^=head1 HOW TO USE$/m, "$path documents HOW TO USE" );
    like( $content, qr/^=head1 WHAT USES IT$/m, "$path documents WHAT USES IT" );
    like( $content, qr/^=head1 EXAMPLES$/m, "$path documents EXAMPLES" );
}

my @forbidden_full_pod_boilerplate = (
    qr/Perl module in the Developer Dashboard codebase\./,
    qr/Private helper script in the Developer Dashboard codebase\./,
    qr/Open this file when you need the implementation, regression coverage, or runtime entrypoint for that responsibility rather than guessing which part of the tree owns it\./,
    qr/It exists to keep this responsibility in reusable Perl code instead of hiding it in the thin C<d2> switchboard, bookmark text, or duplicated helper scripts\./,
    qr/Use this file when you are changing the underlying runtime behaviour it owns, when you need to call its routines from another part of the project, or when a failing test points at this module as the real owner of the bug\./,
    qr/Load C<Developer::Dashboard::[A-Za-z:]+> from Perl code under C<lib\/> or from a focused test, then use the public routines documented in the inline function comments and existing SYNOPSIS\/METHODS sections\./,
    qr/This file is used by whichever runtime path owns this responsibility:/,
    qr/That example is only a quick load check\./,
);

for my $path (@shipped_doc_paths) {
    my $content = _slurp($path);
    for my $pattern (@forbidden_full_pod_boilerplate) {
        unlike( $content, $pattern, "$path no longer uses the generic FULL-POD-DOC boilerplate" );
    }

    next if _same_path( $path, _repo_path( 'lib', 'Developer', 'Dashboard.pm' ) );

    my $how_to_use = _section_body( $content, 'HOW TO USE' );
    my $normalized_how_to_use = $how_to_use;
    $normalized_how_to_use =~ s/\s+/ /g;
    $normalized_how_to_use =~ s/^\s+|\s+$//g;
    cmp_ok(
        length($normalized_how_to_use),
        '>=',
        140,
        "$path documents HOW TO USE with enough operational detail",
    );

    my $examples = _section_body( $content, 'EXAMPLES' );
    my @example_lines = grep { /\S/ } map { s/^\s+//r } split /\n/, $examples;
    cmp_ok(
        scalar(@example_lines),
        '>=',
        2,
        "$path documents at least two concrete examples",
    );
}

# Every test file a document cites must exist at exactly that path. The
# upgrade test was renamed twice (t/107 -> t/122 -> t/136) and two documents
# kept the first number for months; nothing caught it because a later test
# took the t/122- prefix, so the stale name looked plausible to a reader and
# no check ever resolved the token. Prefix similarity is not resolution.
{
    my @citation_population = _test_citation_population();
    cmp_ok( scalar(@citation_population), '>', 0, 'test-citation guard reads a non-empty set of documents' );

    my @documents = map { [ File::Spec->abs2rel( $_, $ROOT ) => _slurp($_) ] } @citation_population;
    my %cited = map { $_ => 1 } map { _cited_test_paths( $_->[1] ) } @documents;
    cmp_ok( scalar( keys %cited ), '>', 0, 'test-citation guard found at least one cited test path to resolve' );

    my %unresolved = _unresolved_test_citations(@documents);
    if (%unresolved) {
        for my $token ( sort keys %unresolved ) {
            fail("cited test $token does not exist at that path - cited by: " . join( ', ', @{ $unresolved{$token} } ));
        }
    }
    else {
        pass('every test path cited by the documentation and POD exists at exactly that path');
    }

    # Control pair, so the resolver is known to discriminate. The stale token
    # is assembled at runtime: this file is in the population it scans, and a
    # guard that exempted its own text would have a hole exactly where the
    # next person copies from.
    my $stale_token   = join '', 't/122-', 'upgrade-cli.t';
    my $current_token = 't/136-upgrade-cli.t';
    my @prefix_holders = glob( _repo_path( 't', '122-*' ) );
    cmp_ok( scalar(@prefix_holders), '>', 0, 'control precondition: another test owns the t/122- prefix' );
    ok( !-f _repo_path( split m{/}, $stale_token ), 'control precondition: the stale token itself does not exist' );

    my %control_stale = _unresolved_test_citations( [ 'control' => "prove -lv $stale_token" ] );
    is_deeply( [ sort keys %control_stale ], [$stale_token], 'control: a prefix match does not resolve a stale test citation' );

    my %control_current = _unresolved_test_citations( [ 'control' => "prove -lv $current_token" ] );
    is_deeply( [ sort keys %control_current ], [], 'control: an existing test path resolves' );
}

done_testing();

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content;
}

sub _slurp_optional {
    my ($path) = @_;
    return '' if !-f $path;
    return _slurp($path);
}

sub _repo_path {
    return File::Spec->catfile( $ROOT, @_ );
}

# Purpose: say whether two paths name the same file, whatever separator each
# was spelt with. File::Find joins with a forward slash and File::Spec with
# the platform separator, so on Windows the same file arrives in two
# spellings and a plain string comparison never matches.
# Input: two path strings. Output: true when both canonicalise to one path.
sub _same_path {
    my ( $left, $right ) = @_;
    return File::Spec->canonpath($left) eq File::Spec->canonpath($right);
}

# Purpose: turn an absolute path into the key git ls-files uses for it.
# git always answers with forward slashes; File::Spec->abs2rel answers with
# backslashes on Windows, so the raw value never matched a tracked path there
# and the tracked-only walks came back almost empty.
# Input: absolute path. Output: repository-relative path, forward slashes.
sub _tracked_key {
    my ($path) = @_;
    my $relative = File::Spec->abs2rel( $path, $ROOT );
    $relative =~ s{\\}{/}g if $^O eq 'MSWin32';
    return $relative;
}

# Purpose: read the file mode git records in its index for one tracked path.
# Input: repository-relative path with forward slashes. Output: the mode
# string such as 100755, or an empty string when the path is not tracked.
sub _git_index_mode {
    my ($relative) = @_;
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'git', '-C', $ROOT, 'ls-files', '-s', '--', $relative );
    };
    die "git ls-files -s failed while reading the index mode of $relative: $stderr"
      if $exit != 0 || $stderr ne '';
    return $stdout =~ /\A([0-7]{6}) / ? $1 : '';
}

sub _tracked_repo_paths {
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'git', '-C', $ROOT, 'ls-files', '-z' );
    };
    die "git ls-files failed while checking tracked release inputs: $stderr"
      if $exit != 0 || $stderr ne '';
    return map { $_ => 1 } grep { $_ ne '' } split /\0/, $stdout;
}

# DD-941 (owner decision, Q-179: widen the allow-list to the phrase, not just
# the identifier): the retired-internal-wording gate below bans the bare word
# "legacy" case-insensitively, but __PAX_RUNTIME_LEGACY_NAMESPACE__ is a real,
# current, shipping identifier, and FIXED_BUGS.md's append-only entries also
# describe it in prose as a "legacy-namespace alias" without the identifier
# literally present on that line (e.g. the DD-931 4.37 entry). Both are the
# same real technical term, not leftover retired wording, so both are exempt
# here - everything else still trips the plain /\blegacy\b/i check.
sub _strip_legacy_namespace_mentions {
    my ($text) = @_;
    $text =~ s/__PAX_RUNTIME_LEGACY_NAMESPACE__//gi;
    $text =~ s/legacy-namespace//gi;
    return $text;
}

sub _extract_pod {
    my ($content) = @_;
    return '' if $content !~ /\n__END__\n/s;
    $content =~ /\n__END__\n(.*)\z/s;
    return $1 // '';
}

sub _perl_doc_paths {
    my @paths;
    my @roots = (
        _repo_path('lib'),
        _repo_path('t'),
        _repo_path('share', 'private-cli'),
        _repo_path('updates'),
        _repo_path('integration'),
    );
    push @paths, grep { -f $_ && $tracked_repo_paths{ _tracked_key($_) } } (
        _repo_path('app.psgi'),
        _repo_path('bin', 'd2'),
    );

    for my $root (@roots) {
        next if !-d $root;
        find(
            {
                no_chdir => 1,
                wanted   => sub {
                    return if !-f $_;
                    # Concurrent tests create and remove transient Perl fixtures.
                    # A release metadata sweep must read tracked sources only.
                    return if !$tracked_repo_paths{ _tracked_key($File::Find::name) };
                    return if $_ =~ m{/OLD_CODE/};
                    return if $_ !~ /\.(?:pm|pl|t)\z/ && $_ !~ m{/share/private-cli/[^/]+\z};
                    push @paths, $File::Find::name;
                },
            },
            $root,
        );
    }

    my %seen;
    return sort grep { !$seen{$_}++ } @paths;
}

# Purpose: list the Guide pods that make up the decomposed product manual
# under lib/Developer/Dashboard/Guide/ (item 36 Phase 1).
# Input: none. Output: sorted list of absolute, tracked .pod paths.
sub _guide_pod_paths {
    my @paths;
    my $root = _repo_path( 'lib', 'Developer', 'Dashboard', 'Guide' );
    return @paths if !-d $root;
    find(
        {
            no_chdir => 1,
            wanted   => sub {
                return if !-f $_;
                return if !$tracked_repo_paths{ _tracked_key($File::Find::name) };
                return if $_ !~ /\.pod\z/;
                push @paths, $File::Find::name;
            },
        },
        $root,
    );
    return sort @paths;
}

# Purpose: extract the NAME abstract (the text after "Module::Name - ") from
# extracted POD, joining a wrapped abstract onto one line.
# Input: POD text. Output: the abstract, or undef when the NAME section does
# not carry one in the standard form.
sub _name_abstract {
    my ($pod) = @_;
    my $body = _section_body( $pod, 'NAME' );
    return undef if !defined $body || $body eq '';
    $body =~ s/\A\s+//;
    my ($paragraph) = split /\n\s*\n/, $body;
    return undef if !defined $paragraph;
    $paragraph =~ s/\A\s+//;
    $paragraph =~ s/\s*\n\s*/ /g;
    $paragraph =~ s/\s+\z//;
    return $1 if $paragraph =~ /^.+?\s+-\s+(.+)$/;
    return undef;
}

# _name_abstract_problem($pod)
# Names why _name_abstract found no abstract, for the failure diagnostic
# (R536): the undef modes - no NAME paragraph at all, and a paragraph with
# no separator - must be distinguishable in the test output.
# Input: POD text.
# Output: a short problem string.
sub _name_abstract_problem {
    my ($pod) = @_;
    return undef if defined _name_abstract($pod);
    my $body = _section_body( $pod, 'NAME' );
    return 'no NAME paragraph' if !defined $body || $body eq '';
    $body =~ s/\A\s+//;
    my ($paragraph) = split /\n\s*\n/, $body;
    return 'no NAME paragraph' if !defined $paragraph || $paragraph eq '';
    return 'NAME paragraph carries no " - " separator';
}

# Purpose: find image references in POD text - img tags and docs/images/
# paths named in prose or links.
# Input: POD text. Output: list of hashrefs with file (the docs/images/
# basename), alt and title (from the img tag when the reference is one).
sub _pod_image_references {
    my ($pod) = @_;
    my @refs;
    my @img_spans;
    while ( $pod =~ /<img\s+((?:[^>"']|"[^"]*"|'[^']*')+)>/gi ) {
        push @img_spans, [ $-[0], $+[0] ];
        my $attrs = $1;
        next if $attrs !~ /docs\/images\/([A-Za-z0-9._-]+\.(?:png|jpe?g|svg|gif))/i;
        my $file = $1;
        my ($alt)   = $attrs =~ /alt="([^"]*)"/;
        my ($title) = $attrs =~ /title="([^"]*)"/;
        push @refs, { file => $file, alt => $alt, title => $title };
    }
    while ( $pod =~ /docs\/images\/([A-Za-z0-9._-]+\.(?:png|jpe?g|svg|gif))/gi ) {
        my $file  = $1;
        my $start = $-[0];
        # A bare-path hit inside an img tag's own span is that tag's src,
        # already returned by the img loop above - not a second reference.
        # Every other hit is a reference of its own (R536): references are
        # kept per occurrence, never deduplicated by filename, so a second
        # reference to an image is checked like the first.
        next if grep { $start >= $_->[0] && $start < $_->[1] } @img_spans;
        push @refs, { file => $file, alt => undef, title => undef };
    }
    return @refs;
}

# Purpose: decide whether the manual set documents a built-in command path -
# in its "d2 <path>" form, or, for an action path, as the bare phrase.
# Input: manual corpus text, command path. Output: true or false.
sub _manual_documents_path {
    my ( $manual, $path ) = @_;
    return 1 if $manual =~ /\bd2\s+\Q$path\E\b/;
    return 1 if $path =~ / / && $manual =~ /\b\Q$path\E\b/;
    # A single-token path counts only in its "d2 <cmd>" form (R522
    # assessment): the bare words are ordinary prose in the manual - "ask"
    # is a verb, "decode" and "encode" appear for the page subcommands -
    # so a bare-word match would pass commands the manual never documents.
    return 0;
}

# Purpose: list every document whose test citations must resolve - markdown
# under doc/ and docs/, README.md, and every Perl file _perl_doc_paths() walks.
# Input: none. Output: sorted, de-duplicated list of absolute paths.
sub _test_citation_population {
    my @paths = grep { -f $_ } ( _repo_path('README.md') );
    for my $root ( _repo_path('doc'), _repo_path('docs') ) {
        next if !-d $root;
        find(
            {
                no_chdir => 1,
                wanted   => sub {
                    return if !-f $_;
                    return if !$tracked_repo_paths{ _tracked_key($File::Find::name) };
                    return if $_ !~ /\.md\z/;
                    # This locally ignored coverage work log is intentionally
                    # outside the shipped/repository documentation set while
                    # Problem 20 is paused; its historical PAX test references
                    # describe tests removed with the retired subsystem.
                    return if _same_path( $File::Find::name, _repo_path( 'doc', 'problem-20-report.md' ) );
                    push @paths, $File::Find::name;
                },
            },
            $root,
        );
    }
    push @paths, _perl_doc_paths();

    # Item 36 Phase 1 (R489): the Guide pods joined the manual in the POD
    # decomposition, and the citations in the moved content stay guarded -
    # they do not leave the checked set just because the content moved.
    push @paths, _guide_pod_paths();

    my %seen;
    return sort grep { !$seen{$_}++ } @paths;
}

# Purpose: extract every repo-relative test path a piece of text cites.
# Input: the text. Output: list of distinct tokens shaped t/NN-name.t, in
# order of first appearance. A token is a citation whatever surrounds it -
# a prose mention counts exactly as much as a prove command.
sub _cited_test_paths {
    my ($content) = @_;
    my %seen;
    return grep { !$seen{$_}++ } ( $content =~ m{(?<![\w./-])(t/[0-9]{2,3}-[A-Za-z0-9_.-]+\.t)\b}g );
}

# Purpose: resolve every cited test path against the repository at its EXACT
# path and report the ones that do not exist. Input: a list of [label, text]
# pairs. Output: hash of unresolved token => [labels that cite it]. A test
# sharing only the numeric prefix with the token is not a match.
sub _unresolved_test_citations {
    my (@documents) = @_;
    my %unresolved;
    for my $document (@documents) {
        my ( $label, $content ) = @{$document};
        for my $token ( _cited_test_paths($content) ) {
            next if -f _repo_path( split m{/}, $token );
            push @{ $unresolved{$token} }, $label;
        }
    }
    return %unresolved;
}

sub _shipped_perl_doc_paths {
    my @paths;
    push @paths, grep { -f $_ && $tracked_repo_paths{ _tracked_key($_) } } (
        _repo_path('app.psgi'),
        _repo_path('bin', 'd2'),
    );

    for my $root ( _repo_path('lib'), _repo_path( 'share', 'private-cli' ) ) {
        next if !-d $root;
        find(
            {
                no_chdir => 1,
                wanted   => sub {
                    return if !-f $_;
                    # Same tracked filter as _perl_doc_paths (R523): an
                    # untracked on-disk file is not shipped documentation,
                    # and sweeping it in would fail rule 1 on files the
                    # distribution does not carry - or silently satisfy
                    # the register with a file that is not really there.
                    return if !$tracked_repo_paths{ _tracked_key($File::Find::name) };
                    return if $_ =~ m{/OLD_CODE/};
                    return if $_ !~ /\.(?:pm|pl)\z/ && $_ !~ m{/share/private-cli/[^/]+\z};
                    push @paths, $File::Find::name;
                },
            },
            $root,
        );
    }

    my %seen;
    return sort grep { !$seen{$_}++ } @paths;
}

sub _section_body {
    my ( $content, $section ) = @_;
    return '' if !defined $content || !defined $section;

    if ( $content =~ /^=head1 \Q$section\E\s*\n(.*?)(?=^=head1 |\z)/ms ) {
        return $1;
    }

    return '';
}

sub _repo_search_without_self {
    my ($pattern) = @_;
    my $self  = _repo_path( 't', '15-release-metadata.t' );
    my $regex = qr/$pattern/i;
    my @roots = (
        _repo_path('bin'),
        _repo_path('lib'),
        _repo_path('doc'),
        _repo_path('README.md'),
        _repo_path('share'),
        _repo_path('t'),
    );
    my @files;

    for my $root (@roots) {
        next if !-e $root;
        if ( -f $root ) {
            push @files, $root;
            next;
        }

        find(
            {
                no_chdir => 1,
                wanted   => sub {
                    return if !-f $_;
                    push @files, $File::Find::name;
                },
            },
            $root,
        );
    }

    my %seen;
    my @matches;
    FILE:
    for my $path ( sort grep { !$seen{$_}++ && $tracked_repo_paths{ _tracked_key($_) } } @files ) {
        next if _same_path( $path, $self );
        next if $path =~ m{/t/fixtures/};
        my $content = _slurp($path);
        my @lines   = split /\n/, $content, -1;
        for my $index ( 0 .. $#lines ) {
            next if $lines[$index] !~ $regex;
            push @matches, sprintf '%s:%d:%s', $path, $index + 1, $lines[$index];
            next FILE;
        }
    }

    return join "\n", @matches;
}

sub _command_on_path {
    my ($name) = @_;
    return 0 if !defined $name || $name eq '';

    # File::Spec->path splits PATH on the platform's own separator. Splitting
    # on a colon can never find a command on Windows, where PATH is joined
    # with semicolons, so the README sync checks skipped there even with
    # pod2markdown installed. On Windows the name is also tried with each
    # PATHEXT extension, because a command there is a file such as
    # pod2markdown.bat and Perl's -x goes by that extension.
    my $is_windows = $^O eq 'MSWin32';
    my @extensions = $is_windows
      ? grep { length } split /;/, ( $ENV{PATHEXT} || '.COM;.EXE;.BAT;.CMD' )
      : (q{});
    for my $dir ( File::Spec->path ) {
        next if !defined $dir || $dir eq '';
        for my $extension (@extensions) {
            my $candidate = File::Spec->catfile( $dir, $name . $extension );
            next if !-f $candidate;
            return 1 if $is_windows || -x $candidate;
        }
    }

    return 0;
}

__END__

=head1 NAME

15-release-metadata.t - verify release metadata and repository documentation records

=head1 DESCRIPTION

This test keeps the shipped version metadata, public executable list, core
documentation, and numbered problem-report index aligned for the private-helper
and isolated-skill packaging model. It also pins the declared runtime dependency floors, so a
distribution carrying a published advisory cannot be permitted by the manifests
even where no current advisory database is installed to notice.
It configures isolated MakeMaker fixtures with mocked pkg-config results to
verify optional Linux System Menu helper handling, including the strict mode
used by CI.
It also resolves every C<t/NN-name.t> path cited in the README, the markdown under
C<doc/> and C<docs/>, and the POD of every Perl file, so a renamed test file
cannot leave a stale citation behind in the documentation. The collector cron
assertions distinguish a once-hourly expression from a wildcard-minute,
per-minute expression in the plain reference, canonical POD, and generated
README.

=for comment FULL-POD-DOC START

=head1 PURPOSE

Test file in the Developer Dashboard codebase. This file verifies release metadata, shipped assets, docs, and contributor guardrails.
Open this file when you need the implementation, regression coverage, or runtime entrypoint for that responsibility rather than guessing which part of the tree owns it.

=head1 WHY IT EXISTS

It exists to enforce the TDD contract for this behaviour, stop regressions from shipping, and keep the mandatory coverage and release gates honest.

=head1 WHEN TO USE

Use this file when you are reproducing or fixing behaviour in its area, when you want a focused regression check before the full suite, or when you need to extend coverage without waiting for every unrelated test.

=head1 HOW TO USE

Run it directly with C<prove -lv t/15-release-metadata.t> while iterating, then keep it green under C<prove -lr t> before release. Add or update assertions here before changing the implementation that it covers. The metadata contract distinguishes required runtime modules from optional runtime recommendations, including FFI acceleration with an established Perl fallback.

=head1 WHAT USES IT

It is used by developers during TDD, by the full C<prove -lr t> suite, by coverage runs, and by release verification before commit or push.

=head1 EXAMPLES

Example 1:

  prove -lv t/15-release-metadata.t

Run the release metadata, documentation, and optional native-helper configure
contract checks by themselves while editing docs, version metadata, or build
prerequisites.

Example 2:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lv t/15-release-metadata.t

Confirm the metadata and mocked native-helper configuration guardrails still
behave under the covered test path.

Example 3:

  dzil build

The cron documentation assertions fail until the canonical POD and plain
collector scheduling reference explain C<0 */1 * * *> as hourly and
C<* */1 * * *> as per-minute. The generated README is checked both for those
examples and against the canonical POD renderer.

Follow the metadata assertions with a real distribution build, because this test protects the release contract.

Example 4:

  prove -lr t

Run the whole suite after the focused metadata check to keep the documentation contract aligned with runtime behavior.


=for comment FULL-POD-DOC END

=cut
