use strict;
use warnings;
use Test2::V0;
use App::pperlbrew;
use App::PPerlbrew::Runtime ();
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Digest::SHA qw(sha256_hex);
use Capture::Tiny qw(capture_stdout);

# These archive/download fixtures exercise actual external commands.
for my $tool (qw(curl tar)) {
    skip_all "$tool is needed for the offline release fixtures"
        unless grep { -x "$_/$tool" && -f "$_/$tool" } split /:/, $ENV{PATH};
}

my $tmp = tempdir(CLEANUP => 1);
local $ENV{PPERLBREW_ROOT} = "$tmp/root";
local $ENV{PPERLBREW_HOME} = "$tmp/settings";
local $ENV{SHELL} = '/bin/sh';
my $app = App::pperlbrew->new('--quiet');
$app->root->perls->mkpath;

sub put {
    my ($path, $contents) = @_;
    open my $fh, '>:raw', $path or die "$path: $!";
    print {$fh} $contents;
    close $fh or die "$path: $!";
}

sub get {
    open my $fh, '<:raw', shift or die $!;
    local $/;
    return <$fh>;
}

# Both log modes must report the build's status and keep the caller's
# environment intact. A child command can fail after producing useful output.
for my $verbose (0, 1) {
    local $app->{verbose} = $verbose;
    local $app->{log_file} = "$tmp/maintainer's build.log";
    local $ENV{PERL5LIB} = 'calling environment';
    my ($output, $success) = capture_stdout {
        $app->run_build_command('test -z "$PERL5LIB" && echo configure-failed >&2 && exit 7');
    };
    ok(!$success, "report build failure with verbose=$verbose");
    is(get($app->{log_file}), "configure-failed\n", 'merge diagnostic output into the log');
    is($ENV{PERL5LIB}, 'calling environment', 'restore module search path after build');
    like($output, qr/^configure-failed$/m, 'also display the diagnostic') if $verbose;
}

# The production downloader reads real bytes over file://, with a private catalog.
local $App::PPerlbrew::Util::SHARE_DIR = "$tmp/share";
make_path("$tmp/share", "$tmp/mirror");
my $program = "#!/bin/sh\nexec '$^X' \"\$@\"\n";
put("$tmp/mirror/pperl", $program);
my $digest = sha256_hex($program);
my $record = "pperl-1.0 * $digest file://$tmp/mirror/pperl\n";
put("$tmp/share/releases", "# fixture\n\n$record" . "pperl-9.0 unsupported $digest file://$tmp/missing\n");
is([sort keys %{App::PPerlbrew::Runtime::catalog()}], ['pperl-1.0'], 'select the current platform');
like(dies { App::PPerlbrew::Runtime::fetch_release($app, 'pperl-9.0') }, qr/Unknown release/, 'unknown target fails before download');
my $cached = App::PPerlbrew::Runtime::fetch_release($app, 'pperl-1.0');
is(get($cached), $program, 'cache contains verified bytes');
unlink "$tmp/mirror/pperl" or die $!;
is(App::PPerlbrew::Runtime::fetch_release($app, 'pperl-1.0'), $cached, 'reuse a verified offline cache entry');
{
    local $app->{force} = 1;
    put("$tmp/mirror/pperl", 'truncated');
    like(dies { App::PPerlbrew::Runtime::fetch_release($app, 'pperl-1.0') }, qr/Checksum mismatch/, 'reject damaged replacement');
    is(get($cached), $program, 'failed refresh keeps the good cache');
}
$app->run_command_install('pperl-1.0');
my $bin = "$tmp/root/perls/pperl-1.0/bin";
is(readlink("$bin/perl"), 'pperl', 'perl selects the native interpreter');
is(get("$tmp/root/perls/pperl-1.0/.version"), "$]", 'version comes from executing the staged interpreter');
like(dies { $app->run_command_install('pperl-1.0') }, qr/already installed/, 'duplicate does not overwrite');
{
    # Fail the second rename after the original installation was moved
    # aside. A failed build alone would never reach this rollback branch.
    my $perls = $app->root->perls;
    my $stage = File::Temp->newdir(DIR => "$perls");
    like(dies { App::PPerlbrew::Runtime::publish_tree($stage, $perls, 'pperl-1.0', 1) },
        qr/Cannot publish/, 'report a failed replacement');
    is(get("$bin/pperl"), $program, 'restore the previous tree under its original name');
}
{
    local $app->{from} = "$tmp/mirror/pperl";
    local $app->{force} = 1;
    put($app->{from}, "#!/bin/sh\nexit 9\n");
    like(dies { $app->run_command_install('pperl-1.0') }, qr/failed its execution check/, 'unusable interpreter rejected before force-reinstall');
    is(get("$bin/pperl"), $program, 'old interpreter survives a failed force-reinstall');
    put($app->{from}, "$program# second build\n");
    $app->run_command_install('pperl-1.0');
    is(get("$bin/pperl"), get($app->{from}), 'force-reinstall replaces the interpreter');
    local $app->{as} = '../outside';
    like(dies { $app->run_command_install('pperl-1.0') }, qr/Invalid installation name/, 'reject a name outside perls/');
}
like(dies { $app->run_command_install('pperl') }, qr/Specify a version/, 'unversioned install explains the syntax');
for my $option ('--thread', '--64int', '-Duse64bitint') {
    my $jperl = App::pperlbrew->new('install', 'jperl-5.44.1', $option);
    like(dies { $jperl->run }, qr/Perl 5 build option/, "diagnose $option for jperl");
}

# Exercise the release layout and Gradle invocation offline. The separate
# test-families target compiles and executes the real upstream JARs.
my $src = "$tmp/source";
make_path("$src/src/main/perl/bin");
put("$src/$_", $program) for qw(jperl jcpan jperldoc jprove);
put("$src/src/main/perl/bin/$_", $program) for qw(cpan perldoc prove);
put("$src/gradlew", <<'SH');
set -eu
[ "$1" = -p ]
cd "$2"
[ "$PERLONJAVA_SOURCE_COMMIT" = aabbcc ]
[ "$3" = --init-script ]
case "$4" in */perlonjava.gradle) ;; *) exit 1 ;; esac
mkdir target
printf '%s\n' "$@" > target/perlonjava-1.2.3.jar
SH
my $archive = "$tmp/mirror/source.tar.gz";
system('tar', '-czf', $archive, '-C', $tmp, 'source') == 0 or die 'tar failed';
{
    my $tarball = App::PPerlbrew::Path->new($archive);
    local $app->{as} = "developer's build";
    my $source_dir = $app->do_extract_tarball($tarball);
    is(get("$source_dir/jperl"), $program, 'Perl source extraction works in a quoted build path');
    local $app->{as} = '..';
    like(dies { $app->do_extract_tarball($tarball) }, qr/Invalid installation name/,
        'validate build name before clearing the build directory');
}
put("$tmp/share/releases", $record . 'jperl-1.2.3 * ' . sha256_hex(get($archive)) . " file://$archive aabbcc\n");
for my $name ('with-tests', 'skip-tests') {
    local $app->{as} = $name;
    local $app->{notest} = $name eq 'skip-tests';
    $app->run_command_install('jperl-1.2.3');
    my $tree = "$tmp/root/perls/$name";
    is(readlink("$tree/bin/perl"), 'jperl', "$name has its own jperl");
    my $args = get("$tree/lib/perlonjava-1.2.3.jar");
    is($args =~ /^test$/m ? 1 : 0, $app->{notest} ? 0 : 1, "$name passes expected Gradle tasks");
    like($args, qr/^shadowJar$/m, 'request a standalone JAR');
    ok(-x "$tree/bin/$_", "$_ installed") for qw(jperl jcpan jperldoc jprove bin/cpan bin/perldoc bin/prove);
}
is([sort map { $_->{name} } $app->installed_perls], [qw(pperl-1.0 skip-tests with-tests)], 'parallel trees remain visible');

{
    $app->run_command_alias('create', 'with-tests', 'daily');
    my $alias = $app->root->perls('daily');
    my $original = readlink("$alias");
    like(dies { $app->run_command_alias('create', 'skip-tests', 'daily') },
        qr/already exists/, 'replacing an alias requires force');
    is(readlink("$alias"), $original, 'refused replacement leaves the alias usable');
    local $app->{force} = 1;
    $app->run_command_alias('create', 'skip-tests', 'daily');
    is(readlink("$alias"), "" . $app->root->perls('skip-tests'), 'force replaces the alias target');
    like(dies { $app->run_command_alias('rename', 'daily', '../outside') },
        qr/Invalid installation name/, 'an alias must stay in the installation directory');
    $app->run_command_alias('delete', 'daily');
    ok(!-l $alias, 'delete removes the alias');
}

done_testing;
