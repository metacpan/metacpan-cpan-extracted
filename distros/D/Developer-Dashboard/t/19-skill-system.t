#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

# `use lib` must come before the first Developer::Dashboard use: Result
# loads Platform, and PathRegistry (loaded below) imports the new ACL
# exports from it. With the prove -I blib ahead of lib, a Dashboard module
# loaded first pins the stale blib Platform and the import dies.
use lib 'lib';

use Capture::Tiny qw(capture);
use Cwd qw(abs_path getcwd);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS qw(decode_json);
use Developer::Dashboard::Runtime::Result;
use Test::More;

sub _without_private_var_prefix {
    my ($value) = @_;
    $value =~ s{/private(?=/var/folders/)}{}g if defined $value;
    return $value;
}

# These dependency fixtures deliberately exercise Debian package installation.
# Set the simulated host explicitly so macOS does not select Homebrew instead.
local $ENV{DD_TEST_OS} = 'linux';
local $ENV{DD_TEST_DEBIAN_LIKE} = 1;

use Developer::Dashboard::Config;
use Developer::Dashboard::EnvAudit;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::PerlEnv;
use Developer::Dashboard::Platform qw(command_in_path);
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::SkillManager;

local $ENV{HOME} = tempdir( CLEANUP => 1 );
my $repo_root = getcwd();
my $repo_bin  = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $test_cwd = tempdir( CLEANUP => 1 );
chdir $test_cwd or die "Unable to chdir to $test_cwd: $!";
my $test_repos = tempdir( CLEANUP => 1 );
my $fake_bin = tempdir( CLEANUP => 1 );
my $cpanm_log = File::Spec->catfile( $fake_bin, 'cpanm.log' );
my $apt_log = File::Spec->catfile( $fake_bin, 'apt.log' );
my $apk_log = File::Spec->catfile( $fake_bin, 'apk.log' );
my $dnf_log = File::Spec->catfile( $fake_bin, 'dnf.log' );
my $brew_log = File::Spec->catfile( $fake_bin, 'brew.log' );
my $winget_log = File::Spec->catfile( $fake_bin, 'winget.log' );
my $npx_log = File::Spec->catfile( $fake_bin, 'npx.log' );
my $python_log = File::Spec->catfile( $fake_bin, 'python.log' );
my $sudo_log = File::Spec->catfile( $fake_bin, 'sudo.log' );
my $dashboard_log = File::Spec->catfile( $fake_bin, 'dashboard.log' );
my $dependency_log = File::Spec->catfile( $fake_bin, 'dependency-install.log' );
my $runtime_path = join ':', grep { defined && $_ ne '' && $_ ne $fake_bin } split /:/, ( $ENV{PATH} || '' );
_write_file(
    File::Spec->catfile( $fake_bin, 'cpanm' ),
    <<"SH",
#!/bin/sh
printf 'PERL_MM_USE_DEFAULT=%s NONINTERACTIVE_TESTING=%s PERL_CANARY_STABILITY_NOPROMPT=%s\\n' "\${PERL_MM_USE_DEFAULT:-}" "\${NONINTERACTIVE_TESTING:-}" "\${PERL_CANARY_STABILITY_NOPROMPT:-}" >> "$cpanm_log"
printf '%s\\n' "\$*" >> "$cpanm_log"
printf 'CPANM:%s\\n' "\$*" >> "$dependency_log"
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Windows cannot execute the extensionless sh fake above: CreateProcess
    # skips it, so the install's cpanm step would fail instead of logging.
    # A .bat twin with the same logging behaviour is what Windows actually
    # runs (t/05 pattern, build #50). The env line puts its redirect FIRST:
    # cmd.exe expands a %VAR% directly before >> to empty (micro-probes
    # 19g/19h on win-ts), so the trailing variable would log blank.
    _write_file(
        File::Spec->catfile( $fake_bin, 'cpanm.bat' ),
        <<"BAT",
\@echo off
>>"$cpanm_log" echo PERL_MM_USE_DEFAULT=%PERL_MM_USE_DEFAULT% NONINTERACTIVE_TESTING=%NONINTERACTIVE_TESTING% PERL_CANARY_STABILITY_NOPROMPT=%PERL_CANARY_STABILITY_NOPROMPT%
echo %*>>"$cpanm_log"
echo CPANM:%*>>"$dependency_log"
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'brew' ),
    <<"SH",
#!/bin/sh
printf '%s\\n' "\$*" >> "$brew_log"
printf 'BREW:%s\\n' "\$*" >> "$dependency_log"
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above: the sh fake is invisible
    # to CreateProcess, so a brew step would fail instead of logging.
    _write_file(
        File::Spec->catfile( $fake_bin, 'brew.bat' ),
        <<"BAT",
\@echo off
echo %*>>"$brew_log"
echo BREW:%*>>"$dependency_log"
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'winget' ),
    <<"SH",
#!/bin/sh
printf '%s\\n' "\$*" >> "$winget_log"
printf 'WINGET:%s\\n' "\$*" >> "$dependency_log"
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above: without it the real
    # winget would run (or the step would fail) instead of logging.
    _write_file(
        File::Spec->catfile( $fake_bin, 'winget.bat' ),
        <<"BAT",
\@echo off
echo %*>>"$winget_log"
echo WINGET:%*>>"$dependency_log"
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'npx' ),
    <<"SH",
#!/bin/sh
printf '%s|cwd=%s\\n' "\$*" "\$PWD" >> "$npx_log"
printf 'NPM:%s\\n' "\$*" >> "$dependency_log"
shift
shift
shift
for spec in "\$@"; do
  name=\${spec%%@*}
  mkdir -p "\$PWD/node_modules/\$name"
done
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above, in the exact t/05 shape:
    # the %*^|cwd=%CD% line, three shifts, then a node_modules mkdir per
    # remaining spec with the @version stripped (build #50 pattern).
    _write_file(
        File::Spec->catfile( $fake_bin, 'npx.bat' ),
        <<"BAT",
\@echo off
echo %*^|cwd=%CD%>>"$npx_log"
echo NPM:%*>>"$dependency_log"
shift
shift
shift
:loop
if "%~1"=="" goto done
for /f "delims=@ tokens=1" %%a in ("%~1") do mkdir "%CD%\\node_modules\\%%a" 2>nul
shift
goto loop
:done
exit /b 0
BAT
        0644,
    );
}
if ( $^O ne 'MSWin32' ) {
    # The extensionless POSIX script is NOT written on Windows: command_in_path
    # returns the bare path first, before the PATHEXT variants, so on Windows
    # it would resolve the shell script instead of the python.bat twin and
    # CreateProcessA would fail with error 193 (not a valid Win32 application).
    _write_file(
        File::Spec->catfile( $fake_bin, 'python' ),
        <<"SH",
#!/bin/sh
printf '%s|cwd=%s\\n' "\$*" "\$PWD" >> "$python_log"
printf 'PYTHON:%s\\n' "\$*" >> "$dependency_log"
exit 0
SH
        0755,
    );
}
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above: without it the install's
    # python step would fail instead of logging.
    _write_file(
        File::Spec->catfile( $fake_bin, 'python.bat' ),
        <<"BAT",
\@echo off
echo %*^|cwd=%CD%>>"$python_log"
echo PYTHON:%*>>"$dependency_log"
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'sudo' ),
    <<"SH",
#!/bin/sh
printf '%s\\n' "\$*" >> "$sudo_log"
exec "\$@"
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Defensive twin only: the product never prefixes sudo on Windows
    # ($> is 0 there), but the sh fake is invisible to CreateProcess.
    _write_file(
        File::Spec->catfile( $fake_bin, 'sudo.bat' ),
        <<"BAT",
\@echo off
echo %*>>"$sudo_log"
%*
exit /b %ERRORLEVEL%
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'd2' ),
    <<"SH",
#!/bin/sh
printf '%s\\n' "\$*" >> "$dashboard_log"
manifest="\${DEVELOPER_DASHBOARD_DEPENDENCY_MANIFEST:-ddfile}"
if [ "\$manifest" = "ddfile.local" ]; then
  printf 'DDFILE_LOCAL:%s\\n' "\$*" >> "$dependency_log"
else
  printf 'DDFILE:%s\\n' "\$*" >> "$dependency_log"
fi
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above: without it the ddfile
    # step's `d2 skills install` would fail instead of logging.
    _write_file(
        File::Spec->catfile( $fake_bin, 'd2.bat' ),
        <<"BAT",
\@echo off
echo %*>>"$dashboard_log"
if "%DEVELOPER_DASHBOARD_DEPENDENCY_MANIFEST%"=="ddfile.local" (
  echo DDFILE_LOCAL:%*>>"$dependency_log"
) else (
  echo DDFILE:%*>>"$dependency_log"
)
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'apt-get' ),
    <<"SH",
#!/bin/sh
printf '%s\\n' "\$*" >> "$apt_log"
printf 'APT:%s\\n' "\$*" >> "$dependency_log"
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above: this is the build #179
    # failure itself - without it the install dies with
    # 'apt-get' is not recognized as an internal or external command.
    _write_file(
        File::Spec->catfile( $fake_bin, 'apt-get.bat' ),
        <<"BAT",
\@echo off
echo %*>>"$apt_log"
echo APT:%*>>"$dependency_log"
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'dpkg-query' ),
    <<'SH',
#!/bin/sh
eval "package=\${$#}"
case ",${DD_TEST_APT_INSTALLED:-}," in
  *,"$package",*)
    printf '%s' 'install ok installed'
    exit 0
    ;;
esac
exit 1
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above. The FOR loop takes the
    # last argument as the package (the product always passes it last),
    # and the second FOR walks the comma list the same way the sh case
    # statement does; <nul set /p prints the status with no newline,
    # exactly like the sh printf '%s'. Proven by micro-probe 19d on win-ts.
    _write_file(
        File::Spec->catfile( $fake_bin, 'dpkg-query.bat' ),
        <<"BAT",
\@echo off
set "pkg="
for %%A in (%*) do set "pkg=%%A"
for %%X in (%DD_TEST_APT_INSTALLED%) do if "%%X"=="%pkg%" (
  <nul set /p="install ok installed"
  exit /b 0
)
exit /b 1
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'apk' ),
    <<"SH",
#!/bin/sh
if [ "\$1" = "info" ] && [ "\$2" = "-e" ]; then
  case ",\${DD_TEST_APK_INSTALLED:-}," in
    *,"\$3",*) exit 0 ;;
  esac
  exit 1
fi
printf '%s\\n' "\$*" >> "$apk_log"
printf 'APK:%s\\n' "\$*" >> "$dependency_log"
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above, with the same FOR-loop
    # membership check as the dpkg-query twin (micro-probe 19d).
    _write_file(
        File::Spec->catfile( $fake_bin, 'apk.bat' ),
        <<"BAT",
\@echo off
if "%~1"=="info" if "%~2"=="-e" (
  for %%X in (%DD_TEST_APK_INSTALLED%) do if "%%X"=="%~3" exit /b 0
  exit /b 1
)
echo %*>>"$apk_log"
echo APK:%*>>"$dependency_log"
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'dnf' ),
    <<"SH",
#!/bin/sh
printf '%s\\n' "\$*" >> "$dnf_log"
printf 'DNF:%s\\n' "\$*" >> "$dependency_log"
exit 0
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above.
    _write_file(
        File::Spec->catfile( $fake_bin, 'dnf.bat' ),
        <<"BAT",
\@echo off
echo %*>>"$dnf_log"
echo DNF:%*>>"$dependency_log"
exit /b 0
BAT
        0644,
    );
}
_write_file(
    File::Spec->catfile( $fake_bin, 'rpm' ),
    <<'SH',
#!/bin/sh
if [ "$1" = "-q" ] && [ "$2" = "--quiet" ]; then
  case ",${DD_TEST_DNF_INSTALLED:-}," in
    *,"$3",*) exit 0 ;;
  esac
  exit 1
fi
exit 1
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Same Windows twin as the cpanm fake above, with the same FOR-loop
    # membership check as the dpkg-query twin (micro-probe 19d).
    _write_file(
        File::Spec->catfile( $fake_bin, 'rpm.bat' ),
        <<"BAT",
\@echo off
if "%~1"=="-q" if "%~2"=="--quiet" (
  for %%X in (%DD_TEST_DNF_INSTALLED%) do if "%%X"=="%~3" exit /b 0
  exit /b 1
)
exit /b 1
BAT
        0644,
    );
}
# The fake bin must be reachable by the platform that runs the product:
# joining with ':' mangles the drive-letter entries of a Windows PATH, so
# the fake bin directory would never be reached (t/05 line 543).
local $ENV{PATH} = join Developer::Dashboard::PerlEnv::path_separator(), $fake_bin, ( $ENV{PATH} || () );

sub _portable_path {
    my ($path) = @_;
    return undef if !defined $path;
    my $resolved = eval { abs_path($path) };
    return defined $resolved && $resolved ne '' ? $resolved : $path;
}

my $paths = Developer::Dashboard::PathRegistry->new( home => $ENV{HOME} );
my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );
my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $paths );

my $dep_beta_repo = _create_skill_repo( 'dep-beta', with_cpanfile => 0 );
_write_file( File::Spec->catfile( $dep_beta_repo, '.env' ), "VERSION=1.00\n", 0644 );
{
    my $cwd = getcwd();
    chdir $dep_beta_repo or die "Unable to chdir to $dep_beta_repo: $!";
    _run_or_die(qw(git add .));
    _run_or_die( 'git', 'commit', '-m', 'Add dependency version' );
    chdir $cwd or die "Unable to chdir back to $cwd: $!";
}

my $alpha_repo = _create_skill_repo(
    'alpha-skill',
    command_body => <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print join('|', @ARGV), "\n";
PL
    hook_body => <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "hook-alpha\n";
PL
    ddfile_body => "dep-alpha\n",
    ddfile_local_body => "file://$dep_beta_repo\n",
    aptfile_body => ( $^O eq 'MSWin32' ? undef : "git\ncurl\n" ),
    apkfile_body => "procps-dev\n",
    dnfile_body => "git-core\njq\n",
    wingetfile_body => ( $^O eq 'MSWin32' ? undef : "Git.Git\nMicrosoft.PowerShell\n" ),
    brewfile_body => "jq\n",
    package_json_body => ( $^O eq 'MSWin32' ? undef : qq|{"name":"alpha-skill-node","version":"0.01.0","dependencies":{"express":"^4.19.2","uuid":"^11.0.0"},"devDependencies":{"playwright":"^1.52.0"}}\n| ),
    requirements_txt_body => "requests==2.32.3\nrich==13.9.4\n",
    with_cpanfile => ( $^O eq 'MSWin32' ? 0 : 1 ),
    cpanfile_local_body => ( $^O eq 'MSWin32' ? undef : "requires 'YAML::XS';\n" ),
    bookmark_body => <<'BOOKMARK',
TITLE: Skill Bookmark
:--------------------------------------------------------------------------------:
BOOKMARK: welcome
:--------------------------------------------------------------------------------:
HTML:
Skill bookmark body
BOOKMARK
);

my $install = $manager->install( 'file://' . $alpha_repo );
ok( !$install->{error}, 'skill installs from a git url' ) or diag $install->{error};
is( $install->{repo_name}, 'alpha-skill', 'install returns the repo-derived skill name' );

# A Windows file:// URL carries a drive path, not a Unix path: the name is
# the last segment and the clone source is the canonical file:/// form git
# accepts, so 'file://C:\Temp\..' must not resolve to the whole drive path.
is(
    Developer::Dashboard::SkillManager::_extract_repo_name('file://C:\Users\WDAGUtilityAccount\AppData\Local\Temp\TEOK9JWwLa\alpha-skill'),
    'alpha-skill',
    'repo name extracts the last segment from a Windows file:// URL with backslashes',
);
is(
    Developer::Dashboard::SkillManager::_extract_repo_name('file:///C:/Users/WDAGUtilityAccount/AppData/Local/Temp/TEOK9JWwLa/alpha-skill'),
    'alpha-skill',
    'repo name extracts the last segment from a Windows file:// URL with forward slashes',
);
is(
    $manager->_normalize_install_source('file://C:\Users\WDAGUtilityAccount\AppData\Local\Temp\TEOK9JWwLa\alpha-skill'),
    'file:///C:/Users/WDAGUtilityAccount/AppData/Local/Temp/TEOK9JWwLa/alpha-skill',
    'install source normalizes a Windows file:// URL with backslashes into the git-cloneable file:/// form',
);
is(
    $manager->_normalize_install_source('file:///tmp/alpha-skill'),
    'file:///tmp/alpha-skill',
    'install source leaves a Unix file:// URL unchanged',
);
is(
    $manager->_normalize_install_source('file://localhost/some/path/alpha-skill'),
    'file://localhost/some/path/alpha-skill',
    'install source leaves a Unix file://localhost URL unchanged',
);
is(
    Developer::Dashboard::SkillManager::_extract_repo_name('file://server/share/alpha-skill'),
    'alpha-skill',
    'repo name extracts the last segment from a network-host file:// URL',
);
ok( -d File::Spec->catdir( $install->{path}, 'cli' ), 'install prepares isolated cli root' );
ok( -d File::Spec->catdir( $install->{path}, 'config', 'docker' ), 'install prepares isolated docker config root' );
ok( -d File::Spec->catdir( $install->{path}, 'state' ), 'install prepares isolated state root' );
ok( -d File::Spec->catdir( $install->{path}, 'logs' ), 'install prepares isolated logs root' );
ok( -d File::Spec->catdir( $install->{path}, 'local' ), 'install prepares isolated local dependency root' );
SKIP: {
    skip 'the alpha-skill ships no cpanfile on Windows, so cpanm never runs and the HOME perl5 root is never created', 1 if $^O eq 'MSWin32';
    ok( -d File::Spec->catdir( $ENV{HOME}, 'perl5' ), 'install prepares the shared perl dependency root under HOME' );
}
ok( -f File::Spec->catfile( $install->{path}, 'config', 'config.json' ), 'install ensures isolated skill config exists' );
SKIP: {
    skip 'the alpha-skill ships no cpanfile or aptfile on Windows', 2 if $^O eq 'MSWin32';
    ok( -f File::Spec->catfile( $install->{path}, 'cpanfile' ), 'test skill includes cpanfile for dependency handling' );
    ok( -f File::Spec->catfile( $install->{path}, 'aptfile' ), 'test skill includes aptfile for dependency handling' );
}
ok( -f File::Spec->catfile( $install->{path}, 'apkfile' ), 'test skill includes apkfile for dependency handling' );
ok( -f File::Spec->catfile( $install->{path}, 'dnfile' ), 'test skill includes dnfile for dependency handling' );
SKIP: {
    skip 'the alpha-skill ships no wingetfile on Windows', 1 if $^O eq 'MSWin32';
    ok( -f File::Spec->catfile( $install->{path}, 'wingetfile' ), 'test skill includes wingetfile for dependency handling' );
}
ok( -f File::Spec->catfile( $install->{path}, 'brewfile' ), 'test skill includes brewfile for dependency handling' );
ok( -f File::Spec->catfile( $install->{path}, 'requirements.txt' ), 'test skill includes requirements.txt for Python dependency handling' );
SKIP: {
    skip 'the alpha-skill ships no cpanfile.local, aptfile or cpanfile on Windows, so no apt or cpanm log exists', 3 if $^O eq 'MSWin32';
    ok( -f File::Spec->catfile( $install->{path}, 'cpanfile.local' ), 'test skill includes cpanfile.local for local dependency handling' );
    ok( -f $apt_log, 'install runs apt-get for isolated skill apt dependencies when an aptfile is present' );
    ok( -f $cpanm_log, 'install runs cpanm for isolated skill dependencies when a cpanfile is present' );
}
is_deeply(
    [ $paths->installed_skill_docker_roots ],
    [ File::Spec->catdir( $install->{path}, 'config', 'docker' ) ],
    'installed_skill_docker_roots lists the docker config root for enabled installed skills',
);
open my $dependency_log_fh, '<', $dependency_log or die "Unable to read $dependency_log: $!";
my @dependency_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$dependency_log_fh>;
close $dependency_log_fh;
is_deeply(
    [ map { (/^(DDFILE|APT|BREW|NPM|PYTHON|CPANM):/)[0] } @dependency_steps ],

    # DD-824: requirements.txt now attempts venv creation (python -m venv)
    # before the pip install itself, so the PYTHON step now logs twice - the
    # venv-creation attempt, then the install (which falls back to the
    # previous global --user path here, since the python stub does not
    # actually create a real venv for the fallback check to find).
    ( $^O eq 'MSWin32'
        ? [ 'PYTHON', 'PYTHON', 'DDFILE' ]
        : [ 'APT', 'NPM', 'PYTHON', 'PYTHON', 'CPANM', 'CPANM', 'DDFILE' ] ),
    'skill install processes aptfile, package.json, requirements.txt, cpanfile, cpanfile.local, and runtime-wide ddfile in policy order while ddfile.local dependencies stay private',
);
SKIP: {
    skip 'the alpha-skill ships no cpanfile or cpanfile.local on Windows, so cpanm never runs and no cpanm log exists', 4 if $^O eq 'MSWin32';
    open my $cpanm_log_fh, '<', $cpanm_log or die "Unable to read $cpanm_log: $!";
    my @cpanm_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$cpanm_log_fh>;
    close $cpanm_log_fh;
    is( $cpanm_steps[0], 'PERL_MM_USE_DEFAULT=1 NONINTERACTIVE_TESTING=1 PERL_CANARY_STABILITY_NOPROMPT=1', 'cpanfile installs force non-interactive CPAN environment defaults' );
    like( $cpanm_steps[1], qr/^--notest -L \Q$ENV{HOME}\E[\/\\]perl5 --cpanfile \Q$install->{path}\E[\/\\]cpanfile --installdeps \.$/, 'cpanfile installs shared Perl dependencies into HOME perl5 with cpanm --notest from the skill root itself' );
    is( $cpanm_steps[2], 'PERL_MM_USE_DEFAULT=1 NONINTERACTIVE_TESTING=1 PERL_CANARY_STABILITY_NOPROMPT=1', 'cpanfile.local installs force non-interactive CPAN environment defaults' );
    is( $cpanm_steps[3], '--notest -L ' . File::Spec->catdir( $install->{path}, 'perl5' ) . ' --cpanfile ' . File::Spec->catfile( $install->{path}, 'cpanfile.local' ) . ' --installdeps .', 'cpanfile.local installs local Perl dependencies into the skill perl5 root with cpanm --notest from the skill root itself' );
}
SKIP: {
    skip 'the alpha-skill ships no package.json on Windows, so npx never runs and no npx log exists', 1 if $^O eq 'MSWin32';
    open my $npx_log_fh, '<', $npx_log or die "Unable to read $npx_log: $!";
    my @npm_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$npx_log_fh>;
    close $npx_log_fh;
    like(
        _without_private_var_prefix($npm_steps[0]),
        # The specs carry a ^ semver prefix. cmd.exe used to eat the caret
        # before the .bat twin ever saw it; the product now double-quotes any
        # spec carrying a cmd.exe metacharacter on Windows, so the caret
        # survives there and the log line shows the quoted spec. The caret is
        # therefore required on every platform and the quotes are optional.
        qr/^--yes npm install "?express\@\^4\.19\.2"? "?uuid\@\^11\.0\.0"? "?playwright\@\^1\.52\.0"?\|cwd=\Q$ENV{HOME}\E[\/\\]\.developer-dashboard[\/\\]cache[\/\\]node-package-installs[\/\\]npm-install-/,
        'package.json installs declared Node dependencies through npx from a private staging workspace instead of using bare HOME as the npm project root',
    );
}
open my $python_log_fh, '<', $python_log or die "Unable to read $python_log: $!";
my @python_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$python_log_fh>;
close $python_log_fh;

# DD-824: the first python invocation is now the venv-creation attempt
# (python -m venv <skill>/local/venv), before the pip install itself.
is(
    _without_private_var_prefix( $python_steps[0] ),
    _without_private_var_prefix( '-m venv ' . File::Spec->catdir( $install->{path}, 'local', 'venv' ) . '|cwd=' . $install->{path} ),
    'requirements.txt install first attempts to create the skill its own local/venv',
);
is(
    _without_private_var_prefix( $python_steps[1] ),
    _without_private_var_prefix( '-m pip install --user --requirement ' . File::Spec->catfile( $install->{path}, 'requirements.txt' ) . '|cwd=' . $install->{path} ),
    'requirements.txt falls back to python -m pip install --user from the skill root itself when the venv the stub "created" is not actually a real interpreter',
);

{
    # R352: _python_dependency_command resolves through plain command_in_path,
    # which returns the bare path first, before the PATHEXT variants, so on
    # Windows an extensionless python script on PATH is resolved instead of
    # the python.bat twin and CreateProcessA fails with error 193 (R320,
    # diagnostic build 276). The resolver the product spawns must be the
    # runnable one: command_in_path_direct.
    my $r352_bin   = tempdir( CLEANUP => 1 );
    my $r352_skill = tempdir( CLEANUP => 1 );
    _write_file( File::Spec->catfile( $r352_skill, 'requirements.txt' ), "requests==2.32.3\n", 0644 );
    _write_file( File::Spec->catfile( $r352_bin, 'python' ), "#!/bin/sh\nexit 0\n", 0755 );
    _write_file( File::Spec->catfile( $r352_bin, 'python.bat' ), "\@echo off\nexit /b 0\n", 0644 );
    my $r352_python_bat = File::Spec->catfile( $r352_bin, 'python.bat' );
    my @r352_argv;
    {
        local $Developer::Dashboard::Platform::OS_NAME = 'MSWin32';
        local $ENV{PATH} = $r352_bin . ( $^O eq 'MSWin32' ? ';' : ':' ) . ( $ENV{PATH} || '' );
        no warnings 'redefine';
        local *Developer::Dashboard::SkillManager::_run_streaming_command = sub {
            my ( undef, %args ) = @_;
            push @r352_argv, [ @{ $args{command} } ];
            return { stdout => '', stderr => '', exit => 0 };
        };
        my $r352_result = $manager->_install_skill_requirements_txt($r352_skill);
        ok( !$r352_result->{error}, '_install_skill_requirements_txt succeeds when the python resolver picks the runnable twin' ) or diag $r352_result->{error};
    }
    is( scalar @r352_argv, 2, 'requirements.txt install spawns exactly two python commands (venv, then pip install)' );
    is( $r352_argv[0][0], $r352_python_bat, 'requirements.txt venv creation spawns the runnable python.bat twin, not the extensionless python script (R352)' );
    is( $r352_argv[1][0], $r352_python_bat, 'requirements.txt pip install spawns the runnable python.bat twin, not the extensionless python script (R352)' );
}
SKIP: {
    skip 'the alpha-skill ships no package.json on Windows, so npx never runs and no Node dependencies are merged into HOME/node_modules', 3 if $^O eq 'MSWin32';
    ok( -d File::Spec->catdir( $ENV{HOME}, 'node_modules', 'express' ), 'package.json merges staged Node dependencies into HOME/node_modules' );
    ok( -d File::Spec->catdir( $ENV{HOME}, 'node_modules', 'uuid' ), 'package.json merges additional staged Node dependencies into HOME/node_modules' );
    ok( -d File::Spec->catdir( $ENV{HOME}, 'node_modules', 'playwright' ), 'package.json merges staged Playwright dependencies into HOME/node_modules' );
}
open my $dashboard_log_fh, '<', $dashboard_log or die "Unable to read $dashboard_log: $!";
my @dashboard_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$dashboard_log_fh>;
close $dashboard_log_fh;
is( $dashboard_steps[0], 'skills install dep-alpha', 'deferred ddfile installs dependent skills through d2 skills install' );
is( scalar @dashboard_steps, 1, 'private ddfile.local dependencies do not invoke the runtime-wide dashboard installer' );
ok( -d File::Spec->catdir( $install->{path}, 'skills', 'dep-beta' ), 'ddfile.local dependencies install beneath the owning skill' );
SKIP: {
    skip 'the alpha-skill ships no wingetfile on Windows, so no winget log exists', 2 if $^O eq 'MSWin32';
{
    local $ENV{DD_TEST_OS} = 'MSWin32';
    unlink $winget_log;
    my $root_winget = $manager->_install_skill_wingetfile( $install->{path} );
    ok( !$root_winget->{error}, '_install_skill_wingetfile succeeds on Windows hosts when a wingetfile is present' )
      or diag $root_winget->{error};
    open my $root_winget_fh, '<', $winget_log or die "Unable to read $winget_log: $!";
    my @root_winget_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$root_winget_fh>;
    close $root_winget_fh;
    is_deeply(
        \@root_winget_steps,
        [
            'install --id Git.Git --exact --accept-package-agreements --accept-source-agreements --disable-interactivity',
            'install --id Microsoft.PowerShell --exact --accept-package-agreements --accept-source-agreements --disable-interactivity',
        ],
        '_install_skill_wingetfile installs every declared Windows package through winget when running on Windows',
    );
}
}
{
    local $ENV{DD_TEST_OS} = 'linux';
    unlink $winget_log;
    my $skip_winget = $manager->_install_skill_wingetfile( $install->{path} );
    ok( !$skip_winget->{error}, '_install_skill_wingetfile succeeds on non-Windows hosts when a wingetfile is present' )
      or diag $skip_winget->{error};
    ok( $skip_winget->{skipped}, '_install_skill_wingetfile reports a skip outside Windows hosts' );
    ok( !-f $winget_log, '_install_skill_wingetfile does not invoke winget outside Windows hosts' );
}
{
    local $ENV{DD_TEST_OS} = 'linux';
    local $ENV{DD_TEST_FEDORA} = 1;
    local $ENV{DD_TEST_DNF_INSTALLED} = 'git-core,jq';
    unlink $dnf_log;
    my $skip_dnf = $manager->_install_skill_dnfile( $install->{path} );
    ok( !$skip_dnf->{error}, '_install_skill_dnfile succeeds when every Fedora package is already installed' )
      or diag $skip_dnf->{error};
    ok( $skip_dnf->{skipped}, '_install_skill_dnfile reports a skip when every Fedora package is already installed' );
    is( $skip_dnf->{skip_reason}, 'all dnfile packages already installed', '_install_skill_dnfile returns an explicit skip reason for fully installed Fedora package manifests' );
    ok( !-f $dnf_log, '_install_skill_dnfile does not invoke dnf when every Fedora package is already installed' );
}
SKIP: {
    skip 'the bare dnf spawn dies on Windows, no dnf.exe', 2 if $^O eq 'MSWin32';
    {
        local $ENV{DD_TEST_OS} = 'linux';
        local $ENV{DD_TEST_FEDORA} = 1;
        local $ENV{DD_TEST_DNF_INSTALLED} = 'git-core';
        unlink $dnf_log;
        my $root_dnf = $manager->_install_skill_dnfile( $install->{path} );
        ok( !$root_dnf->{error}, '_install_skill_dnfile succeeds on Fedora hosts when a dnfile is present and packages are missing' )
          or diag $root_dnf->{error};
        open my $root_dnf_fh, '<', $dnf_log or die "Unable to read $dnf_log: $!";
        my @root_dnf_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$root_dnf_fh>;
        close $root_dnf_fh;
        is( $root_dnf_steps[0], 'install -y jq', '_install_skill_dnfile calls dnf install -y with only the missing Fedora packages' );
    }
}
SKIP: {
    skip 'the alpha-skill ships no aptfile on Windows, so no apt log exists', 3 if $^O eq 'MSWin32';
{
    no warnings 'redefine';
    local *Developer::Dashboard::SkillManager::_skill_package_runner_prefix = sub { return (); };
    local $ENV{DD_TEST_APT_INSTALLED} = 'git';
    unlink $apt_log;
    unlink $sudo_log;
    my $root_apt = $manager->_install_skill_aptfile( $install->{path} );
    ok( !$root_apt->{error}, '_install_skill_aptfile succeeds without sudo when package installs already run as root' )
      or diag $root_apt->{error};
    open my $root_apt_fh, '<', $apt_log or die "Unable to read $apt_log: $!";
    my @root_apt_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$root_apt_fh>;
    close $root_apt_fh;
    is( $root_apt_steps[0], 'install -y curl', '_install_skill_aptfile only installs Debian packages that are still missing' );
    my $sudo_text = '';
    if ( -f $sudo_log ) {
        open my $sudo_fh, '<', $sudo_log or die "Unable to read $sudo_log: $!";
        $sudo_text = do { local $/; <$sudo_fh> };
        close $sudo_fh;
    }
    ok( $sudo_text eq '', '_install_skill_aptfile does not invoke sudo when package installs already run as root' );
}
}
{
    local $ENV{DD_TEST_APT_INSTALLED} = 'git,curl';
    unlink $apt_log;
    unlink $sudo_log;
    my $skip_apt = $manager->_install_skill_aptfile( $install->{path} );
    ok( !$skip_apt->{error}, '_install_skill_aptfile succeeds when every Debian package is already installed' )
      or diag $skip_apt->{error};
    ok( $skip_apt->{skipped}, '_install_skill_aptfile reports a skip when every Debian package is already installed' );
    SKIP: {
        skip 'the alpha-skill ships no aptfile on Windows, so there is no aptfile skip reason', 1
          if $^O eq 'MSWin32';
        is( $skip_apt->{skip_reason}, 'all aptfile packages already installed', '_install_skill_aptfile returns an explicit skip reason for fully installed Debian package manifests' );
    }
    ok( !-f $apt_log, '_install_skill_aptfile does not invoke apt-get when every Debian package is already installed' );
    ok( !-f $sudo_log, '_install_skill_aptfile does not invoke sudo when every Debian package is already installed' );
}
{
    local $ENV{DD_TEST_ALPINE} = 1;
    local $ENV{DD_TEST_APK_INSTALLED} = 'procps-dev';
    unlink $apk_log;
    my $root_apk = $manager->_install_skill_apkfile( $install->{path} );
    ok( !$root_apk->{error}, '_install_skill_apkfile succeeds on Alpine hosts when an apkfile is present' )
      or diag $root_apk->{error};
    ok( $root_apk->{skipped}, '_install_skill_apkfile reports a skip when every Alpine package is already installed' );
    is( $root_apk->{skip_reason}, 'all apkfile packages already installed', '_install_skill_apkfile returns an explicit skip reason for fully installed Alpine package manifests' );
    ok( !-f $apk_log, '_install_skill_apkfile does not invoke apk add when every Alpine package is already installed' );
}
SKIP: {
    skip 'the bare apk spawn dies on Windows, no apk.exe', 2 if $^O eq 'MSWin32';
    {
        local $ENV{DD_TEST_ALPINE} = 1;
        unlink $apk_log;
        my $root_apk = $manager->_install_skill_apkfile( $install->{path} );
        ok( !$root_apk->{error}, '_install_skill_apkfile succeeds on Alpine hosts when an apkfile is present and packages are missing' )
          or diag $root_apk->{error};
        open my $root_apk_fh, '<', $apk_log or die "Unable to read $apk_log: $!";
        my @root_apk_steps = grep { defined && $_ ne '' } map { chomp; $_ } <$root_apk_fh>;
        close $root_apk_fh;
        is( $root_apk_steps[0], 'add --no-cache procps-dev', '_install_skill_apkfile calls apk add --no-cache with only the missing Alpine packages' );
    }
}

my $listed = $manager->list();
is( scalar(@$listed), 1, 'list returns the installed skill only once' );
is_deeply(
    $listed->[0]{cli_commands},
    ['run-test'],
    'list reports the isolated skill cli commands',
);
ok( $listed->[0]{enabled}, 'list reports installed skills as enabled by default' );
is( $listed->[0]{pages_count}, 1, 'list reports the number of non-nav skill pages' );
is( $listed->[0]{docker_services_count}, 1, 'list reports the number of skill docker services' );
is( $listed->[0]{has_ddfile}, 1, 'list reports ddfile presence for one installed skill' );
SKIP: {
    skip 'the alpha-skill ships no aptfile on Windows, so list reports no aptfile', 1
      if $^O eq 'MSWin32';
    is( $listed->[0]{has_aptfile}, 1, 'list reports aptfile presence for one installed skill' );
}
is( $listed->[0]{has_apkfile}, 1, 'list reports apkfile presence for one installed skill' );
is( $listed->[0]{has_dnfile}, 1, 'list reports dnfile presence for one installed skill' );
is( $listed->[0]{has_brewfile}, 1, 'list reports brewfile presence for one installed skill' );
SKIP: {
    skip 'the alpha-skill ships no cpanfile.local on Windows, so list reports no cpanfile.local', 1
      if $^O eq 'MSWin32';
    is( $listed->[0]{has_cpanfile_local}, 1, 'list reports cpanfile.local presence for one installed skill' );
}
ok(
    index( $listed->[0]{path}, File::Spec->catdir( $paths->skills_root, 'alpha-skill' ) ) == 0,
    'installed skill lives under the active DD-OOP-LAYER skills root',
);

my $usage = $manager->usage('alpha-skill');
ok( !$usage->{error}, 'usage returns detailed metadata for an installed skill' ) or diag $usage->{error};
is( $usage->{name}, 'alpha-skill', 'usage reports the installed repo name' );
ok( $usage->{enabled}, 'usage reports enabled status for active skills' );
ok( scalar( grep { $_->{name} eq 'run-test' && $_->{has_hooks} } @{ $usage->{cli} } ), 'usage lists cli commands together with hook presence' );
ok( scalar( grep { $_ eq 'welcome' } @{ $usage->{pages}{entries} } ), 'usage lists non-nav dashboard pages' );
ok( scalar( grep { $_->{name} eq 'postgres' } @{ $usage->{docker}{services} } ), 'usage lists docker services' );

my $dispatch = $dispatcher->dispatch( 'alpha-skill', 'run-test', 'one', 'two' );
ok( !$dispatch->{error}, 'dispatcher runs a skill command successfully' ) or diag $dispatch->{error};
like( $dispatch->{stdout}, qr/hook-alpha/, 'dispatch runs skill-local hooks before the main command' );
like( $dispatch->{stdout}, qr/one\|two/, 'dispatch preserves skill command arguments' );
ok( exists $dispatch->{hooks}{'00-pre.pl'}, 'dispatch returns captured hook metadata' );

my $config = $dispatcher->get_skill_config('alpha-skill');
is( $config->{skill_name}, 'alpha-skill', 'dispatcher reads isolated skill config' );

my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $fleet_config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
$fleet_config->save_global(
    {
        collectors => [
            {
                name    => 'system.collector',
                command => q{printf 'system'},
                cwd     => 'home',
            },
        ],
    }
);
_write_file(
    File::Spec->catfile( $install->{path}, 'config', 'config.json' ),
    <<'JSON',
{
  "skill_name": "alpha-skill",
  "collectors": [
    {
      "name": "status",
      "command": "printf 'alpha-status'",
      "cwd": "home",
      "interval": 15,
      "indicator": {
        "label": "Alpha Status",
        "icon": "A"
      }
    }
  ]
}
JSON
    0644,
);
my $fleet_jobs = $fleet_config->collectors;
is_deeply(
    [ map { $_->{name} } @{$fleet_jobs} ],
    [ 'housekeeper', 'system.collector', 'alpha-skill.status' ],
    'config collector fleet includes installed skill collectors under repo-qualified names',
);
my ($skill_fleet_job) = grep { $_->{name} eq 'alpha-skill.status' } @{$fleet_jobs};
is( $skill_fleet_job->{skill_name}, 'alpha-skill', 'skill collectors carry their source skill name in fleet metadata' );
is( $skill_fleet_job->{indicator}{label}, 'Alpha Status', 'skill collector indicator config survives fleet loading' );
my $usage_with_collectors = $manager->usage('alpha-skill');
is( $usage_with_collectors->{collectors}[0]{qualified_name}, 'alpha-skill.status', 'usage reports repo-qualified collector names' );
ok( $usage_with_collectors->{collectors}[0]{has_indicator}, 'usage reports when a collector has an indicator' );

my ( $cli_install_stdout, $cli_install_stderr, $cli_install_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'list' );
};
is( $cli_install_exit >> 8, 0, 'd2 skills list exits cleanly' );
like( $cli_install_stdout, qr/^Repo\s+Enabled\s+CLI\s+Pages\s+Docker\s+Collectors\s+Indicators/m, 'd2 skills list defaults to table output with aligned headings' );
like( $cli_install_stdout, qr/^alpha-skill\s+enabled\s+1\s+1\s+1\s+1\s+1/m, 'd2 skills list default table renders readable aligned values' );

my ( $cli_json_stdout, $cli_json_stderr, $cli_json_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'list', '-o', 'json' );
};
is( $cli_json_exit >> 8, 0, 'd2 skills list -o json exits cleanly' );
my $cli_list = decode_json($cli_json_stdout);
is( scalar( @{ $cli_list->{skills} } ), 1, 'd2 skills list -o json reports installed skills' );
ok( $cli_list->{skills}[0]{enabled}, 'd2 skills list -o json reports enabled state in JSON output' );

my ( $cli_usage_stdout, $cli_usage_stderr, $cli_usage_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'usage', 'alpha-skill' );
};
is( $cli_usage_exit >> 8, 0, 'd2 skills usage exits cleanly' );
like( $cli_usage_stdout, qr/^Skill:\s+alpha-skill/m, 'd2 skills usage defaults to a readable summary' );
like( $cli_usage_stdout, qr/^CLI Commands$/m, 'd2 skills usage default output includes the CLI command section' );
like( $cli_usage_stdout, qr/run-test\s+yes\s+1/m, 'd2 skills usage default output includes per-command hook metadata' );
my ( $cli_usage_json_stdout, undef, $cli_usage_json_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'usage', 'alpha-skill', '-o', 'json' );
};
is( $cli_usage_json_exit >> 8, 0, 'd2 skills usage -o json exits cleanly' );
my $cli_usage = decode_json($cli_usage_json_stdout);
is( $cli_usage->{name}, 'alpha-skill', 'd2 skills usage -o json returns detailed skill metadata' );
ok( scalar( grep { $_->{name} eq 'run-test' && $_->{has_hooks} } @{ $cli_usage->{cli} } ), 'd2 skills usage -o json includes per-command hook metadata' );

my ( $cli_table_stdout, $cli_table_stderr, $cli_table_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'list', '-o', 'table' );
};
is( $cli_table_exit >> 8, 0, 'd2 skills list -o table exits cleanly' );
like( $cli_table_stdout, qr/Repo/i, 'table output includes a repo column heading' );
like( $cli_table_stdout, qr/alpha-skill/, 'table output includes the installed skill name' );

_append_repo_commit(
    $alpha_repo,
    File::Spec->catfile( 'cli', 'run-test' ),
    <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "updated:", join('|', @ARGV), "\n";
PL
);
my $update = $manager->update('alpha-skill');
ok( !$update->{error}, 'skill update refreshes the checkout cleanly' ) or diag $update->{error};
my $updated_dispatch = $dispatcher->dispatch( 'alpha-skill', 'run-test', 'three' );
like( $updated_dispatch->{stdout}, qr/updated:three/, 'updated skill command executes the refreshed checkout' );
_write_file(
    File::Spec->catfile( $install->{path}, 'skills', 'level1', 'skills', 'level2', 'cli', 'here' ),
    <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "deep:", join('|', @ARGV), "\n";
PL
    0755,
);
my $deep_nested_dispatch = $dispatcher->dispatch( 'alpha-skill', 'level1.level2.here', 'four' );
ok( !$deep_nested_dispatch->{error}, 'dispatcher resolves multi-level nested skill trees addressed through dotted command tails' )
  or diag $deep_nested_dispatch->{error};
like( $deep_nested_dispatch->{stdout}, qr/deep:four/, 'multi-level nested skill command executes from its deepest nested cli root' );

{
    my $env_runtime_home = tempdir( CLEANUP => 1 );
    my $previous_cwd = getcwd();
    local $ENV{HOME} = $env_runtime_home;
    my $env_project_root = File::Spec->catdir( $env_runtime_home, 'env-skill-project' );
    my $env_child_root   = File::Spec->catdir( $env_project_root, 'child' );
    make_path(
        File::Spec->catdir( $env_runtime_home, '.developer-dashboard' ),
        File::Spec->catdir( $env_project_root, '.git' ),
        File::Spec->catdir( $env_child_root, '.developer-dashboard' ),
    );
    chdir $env_child_root or die "Unable to chdir to $env_child_root: $!";
    open my $root_env_fh, '>:raw', File::Spec->catfile( $env_runtime_home, '.env' ) or die "Unable to write root .env: $!";
    print {$root_env_fh} "ROOT_SCOPE_ENV=root\nSHARED_SCOPE_ENV=runtime-home\nHOME_SCOPE_ENV=~/skill-home\n";
    close $root_env_fh or die "Unable to close root .env: $!";
    open my $home_runtime_env_fh, '>:raw', File::Spec->catfile( $env_runtime_home, '.developer-dashboard', '.env' )
      or die "Unable to write home runtime .env: $!";
    print {$home_runtime_env_fh} "HOME_SKILL_PRECEDENCE=home-runtime\n";
    close $home_runtime_env_fh or die "Unable to close home runtime .env: $!";
    open my $child_env_fh, '>:raw', File::Spec->catfile( $env_child_root, '.env' ) or die "Unable to write child .env: $!";
    print {$child_env_fh} "CHILD_SCOPE_ENV=child\nSHARED_SCOPE_ENV=runtime-child\n";
    close $child_env_fh or die "Unable to close child .env: $!";
    open my $child_runtime_pl_fh, '>:raw', File::Spec->catfile( $env_child_root, '.developer-dashboard', '.env.pl' )
      or die "Unable to write child runtime .env.pl: $!";
    print {$child_runtime_pl_fh} "\$ENV{RUNTIME_PL_SCOPE_ENV} = 'runtime-child-pl';\n1;\n";
    close $child_runtime_pl_fh or die "Unable to close child runtime .env.pl: $!";

    my $env_paths = Developer::Dashboard::PathRegistry->new( home => $env_runtime_home );
    my $env_manager = Developer::Dashboard::SkillManager->new( paths => $env_paths );
    my $env_dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $env_paths );
    my $env_skill_root = File::Spec->catdir( $env_paths->skills_root, 'env-layer-skill' );
    make_path(
        File::Spec->catdir( $env_skill_root, 'cli' ),
        File::Spec->catdir( $env_skill_root, 'config' ),
        File::Spec->catdir( $env_skill_root, 'skills', 'childscope' ),
    );
    _write_file(
        File::Spec->catfile( $env_skill_root, 'cli', 'show' ),
        <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::XS qw(encode_json);
use Developer::Dashboard::EnvAudit;
print encode_json(
    {
        root       => $ENV{ROOT_SCOPE_ENV},
        child      => $ENV{CHILD_SCOPE_ENV},
        runtime_pl => $ENV{RUNTIME_PL_SCOPE_ENV},
        home_scope => $ENV{HOME_SCOPE_ENV},
        home_skill_precedence => $ENV{HOME_SKILL_PRECEDENCE},
        skill_only => $ENV{SKILL_ONLY_ENV},
        skill_chain => $ENV{SKILL_CHAIN_ENV},
        skill_pl_chain => $ENV{SKILL_PL_CHAIN_ENV},
        shared     => $ENV{SHARED_SCOPE_ENV},
        audit      => Developer::Dashboard::EnvAudit->key('SHARED_SCOPE_ENV'),
    }
), "\n";
PL
        0755,
    );
    _write_file(
        File::Spec->catfile( $env_skill_root, '.env' ),
        "SKILL_ONLY_ENV=home-skill\nSHARED_SCOPE_ENV=skill-home\nHOME_SKILL_PRECEDENCE=skill\nSKILL_CHAIN_ENV=\$SHARED_SCOPE_ENV/from-skill-env\n",
        0644,
    );
    my $env_child_skill_root = File::Spec->catdir( $env_child_root, '.developer-dashboard', 'skills', 'env-layer-skill' );
    make_path( File::Spec->catdir( $env_child_skill_root, 'config' ) );
    _write_file(
        File::Spec->catfile( $env_child_skill_root, '.env.pl' ),
        "\$ENV{SKILL_CHILD_ENV} = 'child-skill';\n\$ENV{SHARED_SCOPE_ENV} = 'skill-child';\n\$ENV{SKILL_PL_CHAIN_ENV} = \"\$ENV{SKILL_CHAIN_ENV}/from-skill-pl\";\n1;\n",
        0644,
    );

    my $env_dispatch = $env_dispatcher->dispatch('env-layer-skill', 'show');
    ok( !$env_dispatch->{error}, 'dispatcher loads layered runtime env files plus skill-local env files when one skill command runs' )
      or diag $env_dispatch->{error};
    my $env_dispatch_payload = decode_json( $env_dispatch->{stdout} );
    is( $env_dispatch_payload->{root}, 'root', 'skill dispatch inherits the home runtime env layer' );
    is( $env_dispatch_payload->{child}, 'child', 'skill dispatch inherits the child runtime env layer' );
    is( $env_dispatch_payload->{runtime_pl}, 'runtime-child-pl', 'skill dispatch inherits runtime .env.pl values before command execution' );
    is( $env_dispatch_payload->{home_scope}, File::Spec->catdir( $env_runtime_home, 'skill-home' ), 'skill dispatch inherits tilde-expanded runtime env values' );
    is( $env_dispatch_payload->{home_skill_precedence}, 'skill', 'skill env overrides a same-named home runtime env value' );
    is( $env_dispatch_payload->{skill_only}, 'home-skill', 'skill dispatch loads the base skill .env file' );
    is( $env_dispatch_payload->{skill_chain}, 'skill-home/from-skill-env', 'skill dispatch expands skill .env values from earlier keys in the same skill env file' );
    is( $env_dispatch_payload->{skill_pl_chain}, 'skill-home/from-skill-env/from-skill-pl', 'skill dispatch loads skill .env before skill .env.pl within the same skill layer' );
    is( $env_dispatch_payload->{shared}, 'runtime-child', 'the child runtime env overrides skill-local values for the running skill' );
    is(
        _portable_path( $env_dispatch_payload->{audit}{envfile} ),
        _portable_path( File::Spec->catfile( $env_child_root, '.env' ) ),
        'skill dispatch exposes env audit metadata for the effective child runtime env source',
    );

    my ( $dotted_stdout, $dotted_stderr, $dotted_exit ) = capture {
        system( $^X, '-I', 'lib', $repo_bin, 'env-layer-skill.show' );
    };
    is( $dotted_exit >> 8, 0, 'd2 <skill>.<command> loads runtime and skill env layers through the public dotted switchboard path' );
    my $dotted_payload = decode_json($dotted_stdout);
    is( $dotted_payload->{shared}, 'runtime-child', 'd2 <skill>.<command> keeps the child runtime env override through the public path' );
    is( $dotted_payload->{home_skill_precedence}, 'skill', 'd2 <skill>.<command> lets skill env override a same-named home runtime value through the public path' );
    chdir $previous_cwd or die "Unable to chdir back to $previous_cwd: $!";
}

{
    my $nested_home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $nested_home;
    my $nested_root = File::Spec->catdir( $nested_home, 'nested-skill-app' );
    make_path(
        File::Spec->catdir( $nested_home, '.developer-dashboard', 'skills', 'foo', 'skills', 'bar', 'skills', 'zzz', 'cli' ),
        File::Spec->catdir( $nested_root, '.git' ),
    );
    my $previous_cwd = getcwd();
    chdir $nested_root or die "Unable to chdir to $nested_root: $!";

    _write_file(
        File::Spec->catfile( $nested_home, '.developer-dashboard', 'skills', 'foo', '.env' ),
        "VERSION=foo\nSHARED_CHAIN=foo\n",
        0644,
    );
    _write_file(
        File::Spec->catfile( $nested_home, '.developer-dashboard', 'skills', 'foo', 'skills', 'bar', '.env' ),
        "VERSION=bar\nSHARED_CHAIN=bar\n",
        0644,
    );
    _write_file(
        File::Spec->catfile( $nested_home, '.developer-dashboard', 'skills', 'foo', 'skills', 'bar', 'skills', 'zzz', '.env' ),
        "VERSION=zzz\nSHARED_CHAIN=zzz\n",
        0644,
    );
    _write_file(
        File::Spec->catfile( $nested_home, '.developer-dashboard', 'skills', 'foo', 'skills', 'bar', 'skills', 'zzz', 'cli', 'show' ),
        <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::XS qw(encode_json);
print encode_json(
    {
        version         => $ENV{VERSION},
        foo_version     => $ENV{foo_VERSION},
        foo_bar_version => $ENV{foo_bar_VERSION},
        shared          => $ENV{SHARED_CHAIN},
    }
), "\n";
PL
        0755,
    );

    my $nested_paths = Developer::Dashboard::PathRegistry->new( home => $nested_home );
    my $nested_dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $nested_paths );
    my $nested_dispatch = $nested_dispatcher->dispatch( 'foo', 'bar.zzz.show' );
    ok( !$nested_dispatch->{error}, 'dispatcher resolves nested skill env chains from root to leaf for dotted nested commands' )
      or diag $nested_dispatch->{error};
    my $nested_payload = decode_json( $nested_dispatch->{stdout} );
    is( $nested_payload->{version}, 'zzz', 'nested skill dispatch lets the leaf .env value win' );
    is( $nested_payload->{foo_version}, 'foo', 'nested skill dispatch preserves the root skill env value under the root alias' );
    is( $nested_payload->{foo_bar_version}, 'bar', 'nested skill dispatch preserves the parent skill env value under the cumulative parent alias' );
    is( $nested_payload->{shared}, 'zzz', 'nested skill dispatch applies nested skill env files in root-to-leaf order' );

    my ( $nested_stdout, $nested_stderr, $nested_exit ) = capture {
        system( $^X, '-I', 'lib', $repo_bin, 'foo.bar.zzz.show' );
    };
    is( $nested_exit >> 8, 0, 'd2 <root>.<parent>.<leaf>.<command> loads nested skill env layers through the public dotted switchboard path' );
    my $nested_dotted_payload = decode_json($nested_stdout);
    is( $nested_dotted_payload->{version}, 'zzz', 'public nested skill dispatch keeps the leaf env value as the effective key' );
    is( $nested_dotted_payload->{foo_version}, 'foo', 'public nested skill dispatch preserves the root env value under the root alias' );
    is( $nested_dotted_payload->{foo_bar_version}, 'bar', 'public nested skill dispatch preserves the parent env value under the cumulative parent alias' );
    chdir $previous_cwd or die "Unable to chdir back to $previous_cwd: $!";
}

{
    my $oversized_skill_root = File::Spec->catdir( $ENV{HOME}, '.developer-dashboard', 'skills', 'oversized-result-skill' );
    make_path( File::Spec->catdir( $oversized_skill_root, 'cli', 'show.d' ) );
    _write_file(
        File::Spec->catfile( $oversized_skill_root, 'cli', 'show.d', '00-big.pl' ),
        <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print STDERR 'X' x 5000;
PL
        0755,
    );
    _write_file(
        File::Spec->catfile( $oversized_skill_root, 'cli', 'show.d', '01-check.pl' ),
        <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
use Developer::Dashboard::Runtime::Result;
my $last = Developer::Dashboard::Runtime::Result::last_result() || {};
print STDERR $last->{file} || '';
PL
        0755,
    );
    _write_file(
        File::Spec->catfile( $oversized_skill_root, 'cli', 'show' ),
        <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::XS qw(encode_json);
use Developer::Dashboard::Runtime::Result;
my $results = Developer::Dashboard::Runtime::Result::current();
print encode_json(
    {
        result_file  => ( $ENV{RESULT_FILE} ? 1 : 0 ),
        result_env   => ( defined $ENV{RESULT} && $ENV{RESULT} ne '' ? 1 : 0 ),
        hook_length  => length( Developer::Dashboard::Runtime::Result::stderr('00-big.pl') || '' ),
        prior_seen   => Developer::Dashboard::Runtime::Result::stderr('01-check.pl'),
        last_file    => ( Developer::Dashboard::Runtime::Result::last_result() || {} )->{file},
    }
), "\n";
PL
        0755,
    );
    _write_file(
        File::Spec->catfile( $oversized_skill_root, 'config', 'config.json' ),
        qq|{"skill_name":"oversized-result-skill"}\n|,
        0644,
    );

    local $ENV{DEVELOPER_DASHBOARD_RESULT_INLINE_MAX} = 64;
    my $oversized_dispatch = $dispatcher->dispatch( 'oversized-result-skill', 'show' );
    ok( !$oversized_dispatch->{error}, 'skill dispatch survives oversized hook RESULT payloads by spilling to RESULT_FILE' )
      or diag $oversized_dispatch->{error};
    my $oversized_payload = decode_json( $oversized_dispatch->{stdout} );
    if ( ( $oversized_payload->{hook_length} || 0 ) != 5000 ) {
        for my $key ( sort keys %{ $oversized_dispatch->{hooks} || {} } ) {
            my $hook = $oversized_dispatch->{hooks}{$key};
            diag sprintf 'oversized hook %s: exit=%s stderr_bytes=%d stdout_bytes=%d',
              $key, ( $hook->{exit_code} // 'undef' ),
              length( $hook->{stderr} // '' ), length( $hook->{stdout} // '' );
            diag 'oversized hook stderr: ' . substr( $hook->{stderr} // '', 0, 350 )
              if length( $hook->{stderr} // '' ) < 1000;
        }
    }
    ok( $oversized_payload->{result_file}, 'skill command sees RESULT_FILE when hook RESULT exceeds the inline limit' );
    ok( !$oversized_payload->{result_env}, 'skill command does not rely on inline RESULT when the hook RESULT spills to a file' );
    is( $oversized_payload->{hook_length}, 5000, 'skill command can read the full oversized hook stdout through Runtime::Result' );
    like( $oversized_payload->{prior_seen}, qr/00-big\.pl\z/, 'later skill hooks see the immediate previous hook through LAST_RESULT before the final command runs' );
    like( $oversized_payload->{last_file}, qr/01-check\.pl\z/, 'skill command sees the immediate previous hook through LAST_RESULT' );
    remove_tree($oversized_skill_root);
}

my $beta_repo = _create_skill_repo(
    'beta-skill',
    command_body => <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "beta\n";
PL
    with_cpanfile => ( $^O ne 'MSWin32' ),
);
my $beta_install = $manager->install( 'file://' . $beta_repo );
ok( !$beta_install->{error}, 'second skill installs without interfering with the first one' ) or diag $beta_install->{error};
is( scalar( @{ $manager->list } ), 2, 'multiple isolated skills can coexist' );

{
    my $local_repo = _create_skill_repo(
        'local-reinstall-skill',
        command_body => <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "local-v1\n";
PL
        with_cpanfile => ( $^O ne 'MSWin32' ),
    );
    _write_file( File::Spec->catfile( $local_repo, '.env' ), "VERSION=1.00\n", 0644 );
    my $local_install = $manager->install($local_repo);
    ok( !$local_install->{error}, 'local checked-out skill installs through the direct directory path' ) or diag $local_install->{error};
    my $local_dispatch = $dispatcher->dispatch( 'local-reinstall-skill', 'run-test' );
    like( $local_dispatch->{stdout}, qr/local-v1/, 'local checked-out skill command executes after install' );

    _write_file(
        File::Spec->catfile( $local_repo, 'cli', 'run-test' ),
        <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "local-v2\n";
PL
        0755,
    );
    my $reinstall = $manager->install($local_repo);
    ok( !$reinstall->{error}, 'install acts as reinstall for an already-installed local checked-out skill' ) or diag $reinstall->{error};
    my $reinstall_dispatch = $dispatcher->dispatch( 'local-reinstall-skill', 'run-test' );
    like( $reinstall_dispatch->{stdout}, qr/local-v2/, 'reinstall refreshes the installed local skill checkout content' );
    my $local_uninstall = $manager->uninstall('local-reinstall-skill');
    ok( !$local_uninstall->{error}, 'temporary local checked-out skill can be removed after reinstall coverage' ) or diag $local_uninstall->{error};
}

my $disable = $manager->disable('alpha-skill');
ok( !$disable->{error}, 'disable marks an installed skill as disabled' ) or diag $disable->{error};
ok( !$manager->list->[0]{enabled}, 'disabled skills remain listed but report a disabled state' );
is_deeply(
    [ $paths->installed_skill_docker_roots ],
    [ File::Spec->catdir( $manager->get_skill_path('beta-skill'), 'config', 'docker' ) ],
    'installed_skill_docker_roots hides disabled skill docker roots by default',
);
is_deeply(
    [ $paths->installed_skill_docker_roots( include_disabled => 1 ) ],
    [
        File::Spec->catdir( $install->{path}, 'config', 'docker' ),
        File::Spec->catdir( $beta_install->{path}, 'config', 'docker' ),
    ],
    'installed_skill_docker_roots can include disabled skill docker roots when requested',
);
like(
    $dispatcher->dispatch( 'alpha-skill', 'run-test', 'disabled' )->{error},
    qr/^Skill 'alpha-skill' is disabled\./,
    'disabled skills no longer dispatch commands',
);
is_deeply(
    [ map { $_->{name} } @{ $fleet_config->collectors } ],
    [ 'housekeeper', 'system.collector' ],
    'disabled skills no longer contribute collectors to the managed fleet',
);
my ( $cli_disable_stdout, $cli_disable_stderr, $cli_disable_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'disable', 'alpha-skill' );
};
is( $cli_disable_exit >> 8, 0, 'd2 skills disable exits cleanly for an already disabled skill' );
like( $cli_disable_stdout, qr/^Skill\s+Status\s+Enabled/m, 'd2 skills disable defaults to a table summary' );
like( $cli_disable_stdout, qr/alpha-skill\s+disabled\s+no/, 'd2 skills disable reports disabled state in the table summary' );
my ( $cli_disable_json_stdout, undef, $cli_disable_json_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'disable', 'alpha-skill', '-o', 'json' );
};
is( $cli_disable_json_exit >> 8, 0, 'd2 skills disable -o json exits cleanly' );
my $cli_disable = decode_json($cli_disable_json_stdout);
ok( !$cli_disable->{enabled}, 'd2 skills disable -o json reports disabled JSON state' );
my $disabled_usage = $manager->usage('alpha-skill');
ok( !$disabled_usage->{enabled}, 'usage still works for disabled skills and reports them as disabled' );

my $enable = $manager->enable('alpha-skill');
ok( !$enable->{error}, 'enable restores a disabled skill' ) or diag $enable->{error};
ok( $manager->list->[0]{enabled}, 're-enabled skills report an enabled state again' );
my $reenabled_dispatch = $dispatcher->dispatch( 'alpha-skill', 'run-test', 're-enabled' );
like( $reenabled_dispatch->{stdout}, qr/updated:re-enabled/, 're-enabled skills can dispatch commands again' );
is_deeply(
    [ map { $_->{name} } @{ $fleet_config->collectors } ],
    [ 'housekeeper', 'system.collector', 'alpha-skill.status' ],
    're-enabled skills rejoin the managed collector fleet',
);
my ( $cli_enable_stdout, $cli_enable_stderr, $cli_enable_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'enable', 'alpha-skill' );
};
is( $cli_enable_exit >> 8, 0, 'd2 skills enable exits cleanly for an already enabled skill' );
like( $cli_enable_stdout, qr/^Skill\s+Status\s+Enabled/m, 'd2 skills enable defaults to a table summary' );
like( $cli_enable_stdout, qr/alpha-skill\s+enabled\s+yes/, 'd2 skills enable reports enabled state in the table summary' );
my ( $cli_enable_json_stdout, undef, $cli_enable_json_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'enable', 'alpha-skill', '-o', 'json' );
};
is( $cli_enable_json_exit >> 8, 0, 'd2 skills enable -o json exits cleanly' );
my $cli_enable = decode_json($cli_enable_json_stdout);
ok( $cli_enable->{enabled}, 'd2 skills enable -o json reports enabled JSON state' );

my $uninstall = $manager->uninstall('beta-skill');
ok( !$uninstall->{error}, 'uninstall removes the targeted skill cleanly' ) or diag $uninstall->{error};
ok( !$manager->get_skill_path('beta-skill'), 'uninstall removes only the targeted skill path' );
ok( $manager->get_skill_path('alpha-skill'), 'uninstall preserves other installed skills' );

my $layered_project_root = File::Spec->catdir( $test_repos, 'layered-project' );
my $layered_work_root = File::Spec->catdir( $layered_project_root, 'workspace' );
make_path( File::Spec->catdir( $layered_project_root, '.developer-dashboard' ) );
make_path( File::Spec->catdir( $layered_project_root, '.git' ) );
make_path($layered_work_root);

my $layered_home_repo = _create_skill_repo(
    'shared-skill',
    command_body => <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "home-layer\n";
PL
    config_body => <<'JSON',
{
  "skill_name": "shared-skill",
  "base_only": "home",
  "nested": {
    "base": "home",
    "shared": "home"
  }
}
JSON
    bookmark_body => <<'BOOKMARK',
TITLE: Shared Skill Welcome
:--------------------------------------------------------------------------------:
BOOKMARK: welcome
:--------------------------------------------------------------------------------:
HTML:
Home layer welcome
BOOKMARK
    nav_body => "<div>Home layer nav</div>\n",
    with_cpanfile => ( $^O ne 'MSWin32' ),
);
my $layered_home_only_repo = _create_skill_repo(
    'home-only-skill',
    command_body => <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "home-only\n";
PL
    with_cpanfile => ( $^O ne 'MSWin32' ),
);

my $layered_home_paths = Developer::Dashboard::PathRegistry->new( home => $ENV{HOME} );
my $layered_home_manager = Developer::Dashboard::SkillManager->new( paths => $layered_home_paths );
ok( !$layered_home_manager->install( 'file://' . $layered_home_repo )->{error}, 'home layer installs a shared skill' );
ok( !$layered_home_manager->install( 'file://' . $layered_home_only_repo )->{error}, 'home layer installs a home-only skill' );
_append_repo_commit(
    $layered_home_repo,
    File::Spec->catfile( 'cli', 'run-test' ),
    <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "project-layer\n";
PL
);

{
    my $cwd = getcwd();
    chdir $layered_work_root or die "Unable to chdir to $layered_work_root: $!";

    my $layered_paths = Developer::Dashboard::PathRegistry->new( home => $ENV{HOME} );
    my $layered_manager = Developer::Dashboard::SkillManager->new( paths => $layered_paths );
    my $layered_dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $layered_paths );

    my $layered_install = $layered_manager->install( 'file://' . $layered_home_repo );
    ok( !$layered_install->{error}, 'deepest DD-OOP-LAYER installs a project-local skill copy' ) or diag $layered_install->{error};
    ok(
        index( $layered_install->{path}, File::Spec->catdir( $layered_project_root, '.developer-dashboard', 'skills', 'shared-skill' ) ) == 0,
        'skill install writes into the deepest participating DD-OOP-LAYER',
    );
    is(
        $layered_manager->get_skill_path('shared-skill'),
        File::Spec->catdir( $layered_project_root, '.developer-dashboard', 'skills', 'shared-skill' ),
        'layered skill lookup resolves the deepest matching skill first',
    );
    is(
        $layered_manager->get_skill_path('home-only-skill'),
        File::Spec->catdir( $ENV{HOME}, '.developer-dashboard', 'skills', 'home-only-skill' ),
        'layered skill lookup still inherits home-only skills',
    );
    my $layered_skill_root = $layered_manager->get_skill_path('shared-skill');
    unlink File::Spec->catfile( $layered_skill_root, 'cli', 'run-test' )
      or die "Unable to remove layered skill command fixture: $!";
    unlink File::Spec->catfile( $layered_skill_root, 'dashboards', 'welcome' )
      or die "Unable to remove layered skill bookmark fixture: $!";
    remove_tree( File::Spec->catdir( $layered_skill_root, 'dashboards', 'nav' ) );
    _write_file(
        File::Spec->catfile( $layered_skill_root, 'config', 'config.json' ),
        <<'JSON',
{
  "skill_name": "shared-skill",
  "nested": {
    "leaf": "project",
    "shared": "project"
  }
}
JSON
        0644,
    );
    is_deeply(
        $layered_dispatcher->get_skill_config('shared-skill'),
        {
            skill_name => 'shared-skill',
            base_only  => 'home',
            nested     => {
                base   => 'home',
                leaf   => 'project',
                shared => 'project',
            },
        },
        'skill config merges inherited skill config keys and falls back to the base layer for missing keys',
    );
    my $layered_dispatch = $layered_dispatcher->dispatch( 'shared-skill', 'run-test' );
    like( $layered_dispatch->{stdout}, qr/home-layer/, 'dispatcher falls back to the inherited base-layer skill command when the child-layer command file is missing' );
    my $layered_home_dispatch = $layered_dispatcher->dispatch( 'home-only-skill', 'run-test' );
    like( $layered_home_dispatch->{stdout}, qr/home-only/, 'dispatcher can still reach inherited home-layer skills beneath a project layer' );
    my ( $layered_dotted_stdout, $layered_dotted_stderr, $layered_dotted_exit ) = capture {
        system( $^X, '-I', 'lib', $repo_bin, 'shared-skill.run-test' );
    };
    is( $layered_dotted_exit >> 8, 0, 'd2 <skill>.<command> resolves layered project-local skills' );
    like( $layered_dotted_stdout, qr/home-layer/, 'd2 <skill>.<command> falls back to the inherited base-layer skill command when the child-layer command file is missing' );
    my ( $layered_inherited_stdout, $layered_inherited_stderr, $layered_inherited_exit ) = capture {
        system( $^X, '-I', 'lib', $repo_bin, 'home-only-skill.run-test' );
    };
    is( $layered_inherited_exit >> 8, 0, 'd2 <skill>.<command> resolves inherited home-layer skills from deeper layers' );
    like( $layered_inherited_stdout, qr/home-only/, 'd2 <skill>.<command> keeps inherited home-layer skills available' );
    my $layered_bookmark_list = $layered_dispatcher->route_response( skill_name => 'shared-skill', route => 'bookmarks' );
    is( $layered_bookmark_list->[0], 200, 'skill bookmark listings fall back to inherited base-layer files when the child layer does not provide them' );
    is_deeply(
        decode_json( $layered_bookmark_list->[2] ),
        {
            skill     => 'shared-skill',
            bookmarks => ['welcome'],
        },
        'skill bookmark listings include inherited base-layer bookmark files when the child layer is missing them',
    );
    my $layered_bookmark = $layered_dispatcher->route_response( skill_name => 'shared-skill', route => 'bookmarks/welcome' );
    is( $layered_bookmark->[0], 200, 'skill bookmark routes fall back to inherited base-layer files when the child-layer bookmark file is missing' );
    like( $layered_bookmark->[2], qr/Home layer welcome/, 'skill bookmark routes render the inherited base-layer bookmark content' );
    my $layered_nav_pages = $layered_dispatcher->skill_nav_pages('shared-skill');
    is( scalar @{$layered_nav_pages}, 1, 'skill nav discovery falls back to the inherited base-layer nav folder when the child layer is missing it' );
    like( $layered_nav_pages->[0]{layout}{body}, qr/Home layer nav/, 'skill nav discovery returns the inherited base-layer nav content' );

    chdir $cwd or die "Unable to chdir back to $cwd: $!";
}

my ( $singular_skill_stdout, $singular_skill_stderr, $singular_skill_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skill', 'list', '-o', 'json' );
};
is( $singular_skill_exit >> 8, 0, 'd2 skill aliases the skills management command family' );
is( $singular_skill_stderr, '', 'd2 skill alias does not emit errors for management commands' );
my $singular_skill_list = decode_json($singular_skill_stdout);
ok( scalar( grep { $_->{name} eq 'alpha-skill' } @{ $singular_skill_list->{skills} } ), 'd2 skill list sees installed skills through the alias' );

my ( $dotted_skill_stdout, $dotted_skill_stderr, $dotted_skill_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'alpha-skill.run-test', 'cli-dot' );
};
is( $dotted_skill_exit >> 8, 0, 'd2 <skill>.<command> dispatch exits cleanly' );
like( $dotted_skill_stdout, qr/updated:cli-dot/, 'd2 <skill>.<command> routes into the installed skill command' );
my ( $dotted_skill_typo_stdout, $dotted_skill_typo_stderr, $dotted_skill_typo_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'alpha-skill.run-tset', 'cli-dot' );
};
is( $dotted_skill_typo_exit >> 8, 1, 'd2 <skill>.<command> exits non-zero for an unknown dotted skill command' );
like( $dotted_skill_typo_stdout . $dotted_skill_typo_stderr, qr/Command 'run-tset' not found in skill 'alpha-skill'/, 'dashboard reports the missing dotted skill command explicitly' );
like( $dotted_skill_typo_stdout . $dotted_skill_typo_stderr, qr/Did you mean:\s+d2 alpha-skill\.run-test/s, 'dashboard suggests the closest installed dotted skill command when the command tail is mistyped' );
my ( $skill_which_stdout, $skill_which_stderr, $skill_which_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'which', 'alpha-skill.run-test' );
};
is( $skill_which_exit >> 8, 0, 'd2 which <skill>.<command> exits cleanly' );
like( $skill_which_stdout, qr/^COMMAND \Q@{[ File::Spec->catfile( $install->{path}, 'cli', 'run-test' ) ]}\E$/m, 'd2 which <skill>.<command> reports the resolved skill command path' );
like( $skill_which_stdout, qr/^HOOK \Q@{[ File::Spec->catfile( $install->{path}, 'cli', 'run-test.d', '00-pre.pl' ) ]}\E$/m, 'd2 which <skill>.<command> reports the participating skill hook file' );
my $skill_editor_log = File::Spec->catfile( $ENV{HOME}, 'skill-which-editor.log' );
my $skill_editor = File::Spec->catfile( $ENV{HOME}, 'skill-which-editor' );
_write_file(
    $skill_editor,
    <<"SH",
#!/bin/sh
printf '%s\\n' "\$@" > '$skill_editor_log'
SH
    0755,
);
if ( $^O eq 'MSWin32' ) {
    # Windows cannot run the extensionless sh editor above: the product
    # execs the configured editor by absolute path, and Perl's block-form
    # system() does not probe extensions for an explicit path (micro-probe
    # 19: rc 65280, twin never runs). Point EDITOR at the .bat twin itself;
    # the block form runs a .bat by full path (t/05 build #82/#83), and
    # OpenFile::_exec_raw swallows the spawn warning, so stderr stays clean.
    my $skill_editor_bat = File::Spec->catfile( $ENV{HOME}, 'skill-which-editor.bat' );
    _write_file(
        $skill_editor_bat,
        <<"BAT",
\@echo off
echo %*>"$skill_editor_log"
BAT
        0644,
    );
    $skill_editor = $skill_editor_bat;
}
my ( $skill_which_edit_stdout, $skill_which_edit_stderr, $skill_which_edit_exit ) = capture {
    local $ENV{EDITOR} = $skill_editor;
    system( $^X, '-I', 'lib', $repo_bin, 'which', '--edit', 'alpha-skill.run-test' );
};
is( $skill_which_edit_exit >> 8, 0, 'd2 which --edit <skill>.<command> exits cleanly' );
is( $skill_which_edit_stdout, '', 'd2 which --edit <skill>.<command> does not print inspection output before opening the file' );
is( $skill_which_edit_stderr, '', 'd2 which --edit <skill>.<command> keeps stderr clean' );
open my $skill_editor_log_fh, '<', $skill_editor_log or die "Unable to read $skill_editor_log: $!";
my $skill_editor_args = do { local $/; <$skill_editor_log_fh> };
close $skill_editor_log_fh;
# cmd echo writes CRLF where the sh editor writes LF; the assertion pins
# the path, not the platform line ending.
$skill_editor_args =~ s/\r\n\z/\n/ if defined $skill_editor_args;
is(
    $skill_editor_args,
    File::Spec->catfile( $install->{path}, 'cli', 'run-test' ) . "\n",
    'd2 which --edit <skill>.<command> opens the resolved skill command path through d2 open-file',
);

my $python_skill_repo = _create_skill_repo( 'python-dotted-skill', with_cpanfile => ( $^O ne 'MSWin32' ) );
_append_repo_commit(
    $python_skill_repo,
    File::Spec->catfile( 'cli', 'bar.py' ),
    <<'PY',
import sys

print("python-dotted:" + "|".join(sys.argv[1:]))
PY
);
my $python_skill_install = $manager->install( 'file://' . $python_skill_repo );
ok( !$python_skill_install->{error}, 'python dotted skill installs cleanly' ) or diag $python_skill_install->{error};
SKIP: {
    # The dispatch below runs with $runtime_path, which excludes the fake
    # bin: it needs a real python on PATH. The check must use that same
    # PATH - command_in_path against the test process PATH would find the
    # fake python stub and never skip. win-ts has no python (micro-probe
    # 19: `where python` and `where python3` both fail), so this skips
    # there; it runs wherever a real python exists. Same precondition
    # pattern as the javascript block below.
    my $has_python = do {
        local $ENV{PATH} = $runtime_path;
        command_in_path('python') || command_in_path('python3');
    };
    skip 'python dotted skill dispatch requires python on PATH', 3 if !$has_python;
    my ( $python_dotted_stdout, $python_dotted_stderr, $python_dotted_exit ) = capture {
        local $ENV{PATH} = $runtime_path;
        system( $^X, '-I', 'lib', $repo_bin, 'python-dotted-skill.bar', 'py-arg' );
    };
    is( $python_dotted_exit >> 8, 0, 'd2 <skill>.<command> dispatch exits cleanly for cli/<command>.py' );
    is( $python_dotted_stderr, '', 'python dotted skill dispatch keeps stderr clean' );
    like( $python_dotted_stdout, qr/^python-dotted:py-arg\r?\n\z/, 'd2 <skill>.<command> runs cli/<command>.py through python' );
}
my ( $python_which_stdout, $python_which_stderr, $python_which_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'which', 'python-dotted-skill.bar' );
};
is( $python_which_exit >> 8, 0, 'd2 which resolves dotted python skill commands' );
is( $python_which_stderr, '', 'd2 which keeps stderr clean for dotted python skill commands' );
like(
    $python_which_stdout,
    qr/^COMMAND \Q@{[ File::Spec->catfile( $python_skill_install->{path}, 'cli', 'bar.py' ) ]}\E$/m,
    'd2 which reports the cli/<command>.py path for dotted python skill commands',
);

my $javascript_skill_repo = _create_skill_repo( 'javascript-dotted-skill', with_cpanfile => ( $^O ne 'MSWin32' ) );
_append_repo_commit(
    $javascript_skill_repo,
    File::Spec->catfile( 'cli', 'foo.js' ),
    <<'JS',
console.log("javascript-dotted:" + process.argv.slice(2).join("|"));
JS
);
my $javascript_skill_install = $manager->install( 'file://' . $javascript_skill_repo );
ok( !$javascript_skill_install->{error}, 'javascript dotted skill installs cleanly' ) or diag $javascript_skill_install->{error};
SKIP: {
    skip 'javascript dotted skill dispatch requires node on PATH', 6 if !command_in_path('node');
    my ( $javascript_dotted_stdout, $javascript_dotted_stderr, $javascript_dotted_exit ) = capture {
        system( $^X, '-I', 'lib', $repo_bin, 'javascript-dotted-skill.foo', 'js-arg' );
    };
    is( $javascript_dotted_exit >> 8, 0, 'd2 <skill>.<command> dispatch exits cleanly for cli/<command>.js' );
    is( $javascript_dotted_stderr, '', 'javascript dotted skill dispatch keeps stderr clean' );
    like( $javascript_dotted_stdout, qr/^javascript-dotted:js-arg\r?\n\z/, 'd2 <skill>.<command> runs cli/<command>.js through node' );
    my ( $javascript_which_stdout, $javascript_which_stderr, $javascript_which_exit ) = capture {
        system( $^X, '-I', 'lib', $repo_bin, 'which', 'javascript-dotted-skill.foo' );
    };
    is( $javascript_which_exit >> 8, 0, 'd2 which resolves dotted javascript skill commands' );
    is( $javascript_which_stderr, '', 'd2 which keeps stderr clean for dotted javascript skill commands' );
    like(
        $javascript_which_stdout,
        qr/^COMMAND \Q@{[ File::Spec->catfile( $javascript_skill_install->{path}, 'cli', 'foo.js' ) ]}\E$/m,
        'd2 which reports the cli/<command>.js path for dotted javascript skill commands',
    );
}

make_path( File::Spec->catdir( $install->{path}, 'skills', 'foo', 'cli' ) );
_write_file(
    File::Spec->catfile( $install->{path}, 'skills', 'foo', 'cli', 'foo' ),
    <<'PL',
#!/usr/bin/env perl
use strict;
use warnings;
print "nested:", join('|', @ARGV), "\n";
PL
    0755,
);
my ( $nested_skill_stdout, $nested_skill_stderr, $nested_skill_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'alpha-skill.foo.foo', 'nested-arg' );
};
is( $nested_skill_exit >> 8, 0, 'd2 <skill>.<nested-skill>.<command> dispatch exits cleanly' );
like( $nested_skill_stdout, qr/nested:nested-arg/, 'dashboard dotted dispatch resolves nested skills/<repo>/cli commands inside an installed skill' );
my ( $nested_which_stdout, $nested_which_stderr, $nested_which_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'which', 'alpha-skill.foo.foo' );
};
is( $nested_which_exit >> 8, 0, 'd2 which <skill>.<nested-skill>.<command> exits cleanly' );
like( $nested_which_stdout, qr/^COMMAND \Q@{[ File::Spec->catfile( $install->{path}, 'skills', 'foo', 'cli', 'foo' ) ]}\E$/m, 'd2 which resolves nested skill commands to the deepest nested cli file' );
my ( $nested_which_edit_stdout, $nested_which_edit_stderr, $nested_which_edit_exit ) = capture {
    local $ENV{EDITOR} = $skill_editor;
    system( $^X, '-I', 'lib', $repo_bin, 'which', '--edit', 'alpha-skill.foo.foo' );
};
is( $nested_which_edit_exit >> 8, 0, 'd2 which --edit <skill>.<nested-skill>.<command> exits cleanly' );
is( $nested_which_edit_stdout, '', 'd2 which --edit nested skill command does not print inspection output before opening the file' );
is( $nested_which_edit_stderr, '', 'd2 which --edit nested skill command keeps stderr clean' );
open my $nested_editor_log_fh, '<', $skill_editor_log or die "Unable to read $skill_editor_log after nested which --edit: $!";
my $nested_editor_args = do { local $/; <$nested_editor_log_fh> };
close $nested_editor_log_fh;
# cmd echo writes CRLF where the sh editor writes LF (see above).
$nested_editor_args =~ s/\r\n\z/\n/ if defined $nested_editor_args;
is(
    $nested_editor_args,
    File::Spec->catfile( $install->{path}, 'skills', 'foo', 'cli', 'foo' ) . "\n",
    'd2 which --edit nested skill command opens the deepest resolved nested skill path through d2 open-file',
);

my ( $uninstall_stdout, $uninstall_stderr, $uninstall_exit ) = capture {
    system( $^X, '-I', 'lib', $repo_bin, 'skills', 'uninstall', 'alpha-skill' );
};
is( $uninstall_exit >> 8, 0, 'd2 skills uninstall exits cleanly' );
like( $uninstall_stdout, qr/^Skill\s+Status/m, 'd2 skills uninstall defaults to a table summary' );
like( $uninstall_stdout, qr/alpha-skill\s+removed/, 'd2 skills uninstall table summary reports the removed skill' );
my @remaining_skills = map { $_->{name} } @{ $manager->list };
ok( !grep { $_ eq 'alpha-skill' } @remaining_skills, 'uninstall removes the targeted base skill' );
ok( grep { $_ eq 'home-only-skill' } @remaining_skills, 'uninstall preserves inherited home-only layered skills' );
ok( grep { $_ eq 'shared-skill' } @remaining_skills, 'uninstall preserves shared layered skills from other DD-OOP-LAYERS' );

# ---------------------------------------------------------------------------
# DD-426: a ddfile.local line whose repo name resolves to '..' must not be able
# to delete the project checkout that owns the manifest. install_from_ddfiles
# targets <project>/skills, so the traversal target is the project root itself.
# ---------------------------------------------------------------------------
{
    my $project = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $project, '.git' ) );
    make_path( File::Spec->catdir( $project, 'src' ) );
    _write_file_at( File::Spec->catfile( $project, 'README' ), "project readme\n", 0644 );
    _write_file_at( File::Spec->catfile( $project, 'src', 'main.pl' ), "print 1;\n", 0644 );
    _write_file_at( File::Spec->catfile( $project, 'ddfile.local' ), "some-owner/..\n", 0644 );

    my $manifest_result = $manager->install_from_ddfiles($project);
    like(
        $manifest_result->{error},
        qr/\ARefusing to install skill outside skills root/,
        'a ddfile.local traversal source is refused with an explicit containment error',
    );
    ok( -d File::Spec->catdir( $project, '.git' ), 'the project .git directory survives a ddfile.local traversal source' );
    ok( -f File::Spec->catfile( $project, 'README' ), 'the project README survives a ddfile.local traversal source' );
    ok( -f File::Spec->catfile( $project, 'src', 'main.pl' ), 'the project sources survive a ddfile.local traversal source' );
    ok( -f File::Spec->catfile( $project, 'ddfile.local' ), 'the ddfile.local manifest itself survives its own traversal source' );
}

# ---------------------------------------------------------------------------
# DD-1043: d2 <skill>.version natively reads VERSION= from the skill's own
# .env when the skill ships no cli/version script of its own - no skill
# should need to hand-write a version command just to answer this.
# ---------------------------------------------------------------------------
{
    my $version_home = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $version_home, '.developer-dashboard' ) );
    my $version_paths     = Developer::Dashboard::PathRegistry->new( home => $version_home );
    my $version_manager   = Developer::Dashboard::SkillManager->new( paths => $version_paths );
    my $version_dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $version_paths );

    my $versioned_skill_root = File::Spec->catdir( $version_paths->skills_root, 'versioned-skill' );
    make_path( File::Spec->catdir( $versioned_skill_root, 'cli' ) );
    _write_file( File::Spec->catfile( $versioned_skill_root, '.env' ), "VERSION=5.187\n", 0644 );

    my $version_dispatch = $version_dispatcher->dispatch( 'versioned-skill', 'version' );
    is( $version_dispatch->{exit_code}, 0, 'd2 <skill>.version exits 0 when the skill .env carries VERSION=' );
    like( $version_dispatch->{stdout}, qr/\A5\.187\n\z/, 'd2 <skill>.version prints the bare VERSION= value from the skill .env' );

    my $versionless_skill_root = File::Spec->catdir( $version_paths->skills_root, 'versionless-skill' );
    make_path( File::Spec->catdir( $versionless_skill_root, 'cli' ) );
    _write_file( File::Spec->catfile( $versionless_skill_root, '.env' ), "SOME_OTHER_KEY=1\n", 0644 );

    my $versionless_dispatch = $version_dispatcher->dispatch( 'versionless-skill', 'version' );
    like( $versionless_dispatch->{stdout}, qr/no version number found/i, 'a skill .env with no VERSION= key reports no version number found' );

    my $no_env_skill_root = File::Spec->catdir( $version_paths->skills_root, 'no-env-skill' );
    make_path( File::Spec->catdir( $no_env_skill_root, 'cli' ) );
    my $no_env_dispatch = $version_dispatcher->dispatch( 'no-env-skill', 'version' );
    like( $no_env_dispatch->{stdout}, qr/no version number found/i, 'a skill with no .env at all also reports no version number found, not an error' );

    my $own_script_skill_root = File::Spec->catdir( $version_paths->skills_root, 'own-version-script-skill' );
    make_path( File::Spec->catdir( $own_script_skill_root, 'cli' ) );
    _write_file( File::Spec->catfile( $own_script_skill_root, '.env' ), "VERSION=1.00\n", 0644 );
    _write_file(
        File::Spec->catfile( $own_script_skill_root, 'cli', 'version' ),
        "#!/usr/bin/env perl\nprint \"custom-version-output\\n\";\n",
        0755,
    );
    my $own_script_dispatch = $version_dispatcher->dispatch( 'own-version-script-skill', 'version' );
    like( $own_script_dispatch->{stdout}, qr/custom-version-output/, 'a skill-provided cli/version script still wins over the native .env fallback' );
}

done_testing();

# _write_file_at($path, $body, $mode): writes one file at an absolute path.
sub _write_file_at {
    my ( $path, $body, $mode ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $body;
    close $fh or die "Unable to close $path: $!";
    chmod $mode, $path if defined $mode;
    return $path;
}

sub _create_skill_repo {
    my ( $name, %args ) = @_;
    my $repo = File::Spec->catdir( $test_repos, $name );
    make_path($repo);
    my $cwd = getcwd();
    chdir $repo or die "Unable to chdir to $repo: $!";

    _run_or_die(qw(git init --quiet));
    _run_or_die(qw(git config user.email test@example.com));
    _run_or_die(qw(git config user.name Test));

    make_path('cli');
    make_path('config');
    make_path( File::Spec->catdir( 'config', 'docker', 'postgres' ) );
    make_path('state');
    make_path('logs');
    make_path('dashboards');
    make_path( File::Spec->catdir( 'cli', 'run-test.d' ) );

    _write_file( File::Spec->catfile( 'cli', 'run-test' ), $args{command_body} || "#!/usr/bin/env perl\nprint qq{ok\\n};\n", 0755 );
    if ( defined $args{hook_body} ) {
        _write_file( File::Spec->catfile( 'cli', 'run-test.d', '00-pre.pl' ), $args{hook_body}, 0755 );
    }
    _write_file( File::Spec->catfile( 'config', 'config.json' ), $args{config_body} || qq|{"skill_name":"$name"}\n|, 0644 );
    _write_file( File::Spec->catfile( 'config', 'docker', 'postgres', 'compose.yml' ), "services: {}\n", 0644 );
    _write_file( 'cpanfile', $args{cpanfile_body} || "requires 'JSON::XS';\n", 0644 )
      if !exists $args{with_cpanfile} || $args{with_cpanfile};
    if ( defined $args{ddfile_body} ) {
        _write_file( 'ddfile', $args{ddfile_body}, 0644 );
    }
    if ( defined $args{ddfile_local_body} ) {
        _write_file( 'ddfile.local', $args{ddfile_local_body}, 0644 );
    }
    if ( defined $args{aptfile_body} ) {
        _write_file( 'aptfile', $args{aptfile_body}, 0644 );
    }
    if ( defined $args{apkfile_body} ) {
        _write_file( 'apkfile', $args{apkfile_body}, 0644 );
    }
    if ( defined $args{dnfile_body} ) {
        _write_file( 'dnfile', $args{dnfile_body}, 0644 );
    }
    if ( defined $args{wingetfile_body} ) {
        _write_file( 'wingetfile', $args{wingetfile_body}, 0644 );
    }
    if ( defined $args{brewfile_body} ) {
        _write_file( 'brewfile', $args{brewfile_body}, 0644 );
    }
    if ( defined $args{package_json_body} ) {
        _write_file( 'package.json', $args{package_json_body}, 0644 );
    }
    if ( defined $args{requirements_txt_body} ) {
        _write_file( 'requirements.txt', $args{requirements_txt_body}, 0644 );
    }
    if ( defined $args{cpanfile_local_body} ) {
        _write_file( 'cpanfile.local', $args{cpanfile_local_body}, 0644 );
    }
    if ( defined $args{bookmark_body} ) {
        _write_file( File::Spec->catfile( 'dashboards', 'welcome' ), $args{bookmark_body}, 0644 );
    }
    if ( defined $args{nav_body} ) {
        make_path( File::Spec->catdir( 'dashboards', 'nav' ) );
        _write_file( File::Spec->catfile( 'dashboards', 'nav', 'skill.tt' ), $args{nav_body}, 0644 );
    }

    _run_or_die(qw(git add .));
    _run_or_die( 'git', 'commit', '-m', "Initial $name" );
    chdir $cwd or die "Unable to chdir back to $cwd: $!";
    return $repo;
}

sub _append_repo_commit {
    my ( $repo, $file, $content ) = @_;
    my $cwd = getcwd();
    chdir $repo or die "Unable to chdir to $repo: $!";
    _write_file( $file, $content, 0755 );
    _run_or_die(qw(git add .));
    _run_or_die( 'git', 'commit', '-m', 'Update skill command' );
    chdir $cwd or die "Unable to chdir back to $cwd: $!";
    return 1;
}

sub _write_file {
    my ( $path, $content, $mode ) = @_;
    my $dir = File::Spec->catpath( ( File::Spec->splitpath($path) )[ 0, 1 ], '' );
    make_path($dir) if $dir ne '' && !-d $dir;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh;
    chmod $mode, $path or die "Unable to chmod $path: $!";
    return 1;
}

sub _run_or_die {
    my (@command) = @_;
    my ( $stdout, $stderr, $exit ) = capture {
        system(@command);
    };
    die "Command failed: @command\n$stderr" if $exit != 0;
    return $stdout;
}

__END__

=pod

=head1 NAME

t/19-skill-system.t - test the isolated skill installation and dispatch runtime

=head1 License

This test is part of Developer Dashboard.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This test is the executable regression contract for the isolated skill installation, routing, and dispatch environment stack. It verifies that skill `.env` values override home runtime defaults while deeper project runtime values retain final precedence. Read it when you need the real fixture setup, assertions, and failure modes for this slice of the repository.

=head1 WHY IT EXISTS

It exists because the isolated skill installation and routing stack has enough moving parts that a code-only review can miss real regressions. Keeping those expectations in a dedicated test file makes the TDD loop, coverage loop, and release gate concrete.

=head1 WHEN TO USE

Use this file when changing the isolated skill installation and routing stack, when a focused CI failure points here, or when you want a faster regression loop than running the entire suite.

=head1 HOW TO USE

Run it directly with C<prove -lv t/19-skill-system.t> while iterating, then keep it green under C<prove -lr t> and the coverage runs before release. 

=head1 WHAT USES IT

Developers during TDD, the full C<prove -lr t> suite, the coverage gates, and the release verification loop all rely on this file to keep this behavior from drifting.

=head1 EXAMPLES

Example 1:

  prove -lv t/19-skill-system.t

Run the focused regression test by itself while you are changing the behavior it owns.

Example 2:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lv t/19-skill-system.t

Exercise the same focused test while collecting coverage for the library code it reaches.

Example 3:

  prove -lr t

Put the focused fix back through the whole repository suite before calling the work finished.

=for comment FULL-POD-DOC END

=cut
