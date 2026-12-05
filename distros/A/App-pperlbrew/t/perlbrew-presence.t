use strict;
use warnings;
use Test2::V0;
use App::pperlbrew;
use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Temp qw(tempdir);

my $tmp = tempdir(CLEANUP => 1);
local %ENV = %ENV;
delete @ENV{grep { /^P?PERLBREW_/ } keys %ENV};
$ENV{HOME} = $tmp;
$ENV{PATH} = "$tmp/bin";
$ENV{PERLBREW_ROOT} = "$tmp/custom root";
my $default = "$tmp/perl5/perlbrew";
make_path($default, $ENV{PATH}, $ENV{PERLBREW_ROOT});

sub cli {
    my $launcher = -f 'bin/pperlbrew' ? 'bin/pperlbrew' : 'pperlbrew';
    my @args = @_;
    return capture { system {$^X} $^X, '-Ilib', $launcher, @args };
}

my ($out, $err, $status) = cli('version');
is($err, '', 'empty roots and uninitialized environment are quiet');
is($status, 0, 'version succeeds');
my $version = $out;
like($version, qr{App::pperlbrew/}, 'version output');

for my $key (qw(PERLBREW_SHELLRC_VERSION PERLBREW_PERL PERLBREW_PATH)) {
    local $ENV{$key} = 'active';
    ok(App::pperlbrew::perlbrew_is_present(), "detect $key without an executable");
}

for my $bin ($ENV{PATH}, "$default/bin", "$ENV{PERLBREW_ROOT}/bin") {
    make_path($bin);
    my $exe = "$bin/perlbrew";
    open my $fh, '>', $exe or die "$exe: $!";
    print {$fh} "#!/bin/sh\necho invoked > \"\$HOME/was-run\"\n";
    close $fh or die "$exe: $!";
    ok(!App::pperlbrew::perlbrew_is_present(), "ignore a non-executable in $bin");
    chmod 0755, $exe or die "$exe: $!";
    ($out, $err, $status) = cli('--quiet', 'version');
    like($err, qr/^pperlbrew: warning: perlbrew detected.*sole Perl manager/m, "warn for $bin despite --quiet");
    is($out, $version, 'stdout remains usable by scripts');
    is($status, 0, 'presence is advisory');
    ok(!-e "$tmp/was-run", 'detection never executes perlbrew');
    unlink $exe or die "$exe: $!";
}

# System packages can keep the executable outside an initialized custom root.
make_path("$ENV{PERLBREW_ROOT}/etc");
open my $rc, '>', "$ENV{PERLBREW_ROOT}/etc/perlbrew-completion.bash" or die $!;
close $rc or die $!;
($out, $err, $status) = cli('nonexistent-command');
like($err, qr/\Apperlbrew: warning: perlbrew detected[^\n]*\nUnknown command:/,
    'warn before reporting an invalid command');
ok($status != 0, 'preserve command failure');

done_testing;
