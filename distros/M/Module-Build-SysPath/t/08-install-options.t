use strict;
use warnings;

use Capture::Tiny 'capture_merged';
use Cwd 'getcwd';
use Digest::MD5 'md5_hex';
use File::Copy::Recursive 'dircopy';
use FindBin '$Bin';
use JSON::PP 'decode_json';
use Path::Tiny 'path';
use Test::More;

my $source = path($Bin, 'tdirs', 'Acme-Test-SysPath');
my $temporary = Path::Tiny->tempdir('syspath-install-XXXXXXXX');
my @include = map { '-I'.path($_)->absolute } @INC;
push @include, '-I'.path($Bin, 'lib')->absolute;

sub fixture {
    my ($name) = @_;
    my $root = $temporary->child($name);
    my $dist = $root->child('distribution');
    my $system = $root->child('system');
    $root->mkpath;
    dircopy($source, $dist) or die "copy fixture to '$dist': $!";
    $dist->child('TestPaths.pm')->spew(<<'PERL');
use Sys::Path::SPc;
use File::Spec;
no warnings 'redefine';
for my $type (Sys::Path::SPc->_path_types) {
    no strict 'refs';
    *{"Sys::Path::SPc::$type"} = sub {
        File::Spec->catdir($ENV{SYSPATH_TEST_ROOT}, $type);
    };
}
1;
PERL
    return ($dist, $system);
}

sub run_build {
    my ($dist, $system, @args) = @_;
    local $ENV{PERL_MB_OPT};
    delete $ENV{PERL_MB_OPT};
    local $ENV{MODULEBUILDRC} = 'NONE';
    local $ENV{PERL_MM_USE_DEFAULT} = 1;
    local $ENV{SYSPATH_TEST_ROOT} = "$system";
    my $cwd = getcwd();
    my $status;
    my $output = capture_merged {
        chdir($dist) or die "chdir '$dist': $!";
        system($^X, @include, "-I$dist", '-MTestPaths', @args);
        $status = $?;
        chdir($cwd) or die "chdir '$cwd': $!";
    };
    return ($status, $output);
}

sub configure {
    my ($dist, $system, @args) = @_;
    return run_build($dist, $system, 'Build.PL', "--install_base=$system/perl", @args);
}

subtest 'configure rejects conflicting and empty managed destinations' => sub {
    my ($dist, $system) = fixture('configure');
    my $alternate = $dist->sibling('alternate');
    for my $case (['datadir', $alternate], ['sysconfdir', $alternate], ['datadir', '']) {
        my ($type, $requested) = @$case;
        my ($status, $output) = configure($dist, $system, '--install_path', "$type=$requested");
        isnt($status, 0, "configure rejects $type='$requested'");
        like($output, qr/install_path.*\Q$type\E.*'\Q$requested\E'.*'\Q$system\E\/\Q$type\E'/,
            'diagnostic identifies override and configured destination');
    }
    ok(!$dist->child('Build')->exists, 'rejected configuration creates no build script');
};

subtest 'install rejects conflicts before copying or touching configuration' => sub {
    my ($dist, $system) = fixture('install');
    my $registry = $system->child('sharedstatedir', 'syspath');
    $registry->mkpath;
    my ($configured, $configure_output) = configure($dist, $system);
    is($configured, 0, 'configure with defaults') or diag $configure_output;
    my $alternate = $dist->sibling('alternate');
    my $config = $alternate->child('acme-test-syspath.cfg');
    $alternate->mkpath;
    $config->spew_utf8("local edit\n");
    my $stage = $dist->sibling('stage');
    for my $case (
        ['datadir', $alternate, "--destdir=$stage"],
        ['datadir', $alternate],
        ['sysconfdir', $alternate],
        ['datadir', ''],
    ) {
        my ($type, $requested, @options) = @$case;
        my ($status, $output) = run_build(
            $dist, $system, 'Build', 'install', @options, '--install_path', "$type=$requested",
        );
        isnt($status, 0, "install rejects $type='$requested' @options");
        like($output, qr/install_path.*\Q$type\E.*'\Q$requested\E'.*'\Q$system\E\/\Q$type\E'/,
            'diagnostic identifies override and configured destination');
    }
    is($config->slurp_utf8, "local edit\n", 'alternate configuration survives');
    is_deeply([$alternate->children], [$config], 'no alternate payload or backup was created');
    ok(!$stage->exists, 'stage was untouched');
    is_deeply([$system->children], [$registry->parent], 'live install tree was untouched');
    is_deeply([$registry->children], [], 'registry was untouched');
};

subtest 'matching managed destinations and a standard lib override work' => sub {
    my ($dist, $system) = fixture('matching');
    my $relative = $system->child('datadir')->relative($dist);
    my ($configured, $configure_output) = configure(
        $dist, $system, '--install_path', "datadir=$relative",
    );
    is($configured, 0, 'configure accepts equivalent relative destination') or diag $configure_output;
    my $lib = $system->child('custom-lib');
    my $stage = $dist->sibling('stage');
    my ($status, $output) = run_build(
        $dist, $system, 'Build', 'install', "--destdir=$stage",
        '--install_path', "datadir=$relative", '--install_path', "lib=$lib",
    );
    is($status, 0, 'install accepts equivalent relative destination') or diag $output;
    my $staged_system = $stage->child($system->relative('/'));
    ok($staged_system->child('datadir', 'share')->is_file, 'payload copied to staged destination');
    my $spc = $staged_system->child('custom-lib', 'Acme', 'Test', 'SysPath', 'SPc.pm');
    like($spc->is_file ? $spc->slurp : '', qr/sub datadir \{ "\Q$system\E\/datadir" \}/,
        'custom lib contains SPc with the final runtime path');
    ok($staged_system->child('sysconfdir', 'acme-test-syspath.cfg')->is_file,
        'staging copies conffiles without a live registry');
    ok(!$system->exists, 'staging leaves the live tree untouched');
};

subtest 'no conffiles means no registry access' => sub {
    for my $registry_exists (0, 1) {
        my ($dist, $system) = fixture("no-conffiles-$registry_exists");
        $dist->child('Build.PL')->edit(sub {
            s/^    conffiles => \[.*?^    \],/    conffiles => [],/ms
                or die 'fixture conffiles declaration not found';
        });
        $dist->child('MANIFEST')->edit(sub { s{^conf/acme-test-syspath\.cfg\n}{}m });
        my $registry = $system->child('sharedstatedir', 'syspath');
        $registry->mkpath if $registry_exists;
        my ($configured, $configure_output) = configure($dist, $system);
        is($configured, 0, 'configure without selected conffiles') or diag $configure_output;
        my ($status, $output) = run_build($dist, $system, 'Build', 'install');
        is($status, 0, 'install succeeds without needing the registry') or diag $output;
        ok($system->child('datadir', 'share')->is_file, 'ordinary payload was copied');
        my $spc = $system->child('perl', 'lib', 'perl5', 'Acme', 'Test', 'SysPath', 'SPc.pm');
        like($spc->is_file ? $spc->slurp : '', qr/sub datadir \{ "\Q$system\E\/datadir" \}/,
            'installed SPc contains the runtime path');
        if ($registry_exists) {
            is_deeply([$registry->children], [], 'registry directory remains empty');
        }
        else {
            ok(!$registry->exists, 'registry directory was not created');
        }
    }
};

subtest 'real conffile install checks the registry directory before copying' => sub {
    my ($dist, $system) = fixture('conffile-registry');
    my $registry = $system->child('sharedstatedir', 'syspath');
    my ($configured, $configure_output) = configure($dist, $system);
    is($configured, 0, 'configure with conffiles') or diag $configure_output;
    my ($status, $output) = run_build($dist, $system, 'Build', 'install');
    isnt($status, 0, 'install fails with a missing registry directory');
    like($output, qr/checksum directory '\Q$registry\E'.*writable/,
        'failure identifies the directory prerequisite');
    ok(!$system->exists, 'missing registry directory leaves the target tree untouched');

    $registry->mkpath;
    ($status, $output) = run_build($dist, $system, 'Build', 'install');
    is($status, 0, 'retry succeeds once the registry directory exists') or diag $output;
    my $config = $system->child('sysconfdir', 'acme-test-syspath.cfg');
    my $json = $registry->child('install-checksums.json');
    my $checksums = $json->is_file ? decode_json($json->slurp) : {};
    is($checksums->{"$config"}, md5_hex($dist->child('conf', $config->basename)->slurp),
        'successful real install records the conffile checksum');
};

for my $case (['non-writable', 0500], ['non-searchable', 0600]) {
    my ($denied, $mode) = @$case;
    subtest "real conffile install fails early for a $denied registry directory" => sub {
        my ($dist, $system) = fixture("$denied-registry");
        my $registry = $system->child('sharedstatedir', 'syspath');
        $registry->mkpath;
        chmod($mode, $registry) or die "chmod '$registry': $!";
        my $writable = -w $registry;
        my $searchable = -x $registry;
        if ($mode == 0500 ? $writable || !$searchable : !$writable || $searchable) {
            chmod(0700, $registry) or die "restore permissions on '$registry': $!";
            plan skip_all => "mode does not isolate a $denied directory for this installer";
        }

        my ($configured, $configure_output) = configure($dist, $system);
        is($configured, 0, 'configure with conffiles') or diag $configure_output;
        my ($status, $output) = run_build($dist, $system, 'Build', 'install');
        chmod(0700, $registry) or die "restore permissions on '$registry': $!";
        isnt($status, 0, "install fails with a $denied registry directory");
        like($output, qr/checksum directory '\Q$registry\E'.*writable and searchable/,
            'failure identifies the directory prerequisite');
        ok(!$system->child('perl')->exists && !$system->child('sysconfdir')->exists,
            'no modules or configuration were copied');
        is_deeply([$registry->children], [], 'registry was untouched');
    };
}

done_testing;
