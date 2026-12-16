use v5.14;
use warnings;
use utf8;

use Test::More;
use File::Spec;
use Encode qw(decode_utf8);
use Text::ANSI::Fold::Util qw(ansi_width);

# Skip tests on platforms without bash or with old bash
BEGIN {
    my $bash_check = `bash --version 2>&1`;
    if ($? != 0) {
        plan skip_all => 'bash is not available on this system';
    }
    if ($bash_check =~ /version (\d+)\.(\d+)/) {
        my ($major, $minor) = ($1, $2);
        if ($major < 4 || ($major == 4 && $minor < 3)) {
            plan skip_all => "bash 4.3+ required (found $major.$minor)";
        }
    }
}

# Skip if getoptlong.sh is not available
BEGIN {
    my $check = `command -v getoptlong.sh 2>/dev/null`;
    if ($? != 0) {
        plan skip_all => 'getoptlong.sh is not available in PATH';
    }
}

# mdee gives nup the options it needs, and the settings of the user
# for nup are not to change them: NUP_OPTS is cleared, and nup is put in
# GETOPTEX_NO_USER_SETTINGS so that ~/.config/nup/nuprc is not read.

use File::Temp qw(tempdir);
my $mdee = File::Spec->rel2abs('script/mdee');
my $test_md = File::Spec->rel2abs('t/test.md');
$ENV{XDG_CONFIG_HOME} = tempdir(CLEANUP => 1);
# not to read ~/.mdeerc of the user: GETOPTEX_NO_USER_SETTINGS is
# what is tested here
$ENV{HOME} = tempdir(CLEANUP => 1);

my $bin = tempdir(CLEANUP => 1);
open my $fh, '>', "$bin/nup" or die;
print $fh <<'END';
#!/bin/sh
cat > /dev/null
printf 'NUP_OPTS=[%s] NO_USER_SETTINGS=[%s]\n' "${NUP_OPTS-unset}" "${GETOPTEX_NO_USER_SETTINGS-unset}"
END
close $fh;
chmod 0755, "$bin/nup";

sub env_of_nup {
    my($style, $settings) = @_;
    local $ENV{PATH} = "$bin:$ENV{PATH}";
    local $ENV{NUP_OPTS} = '-L';
    local $ENV{GETOPTEX_NO_USER_SETTINGS} = $settings;
    delete $ENV{GETOPTEX_NO_USER_SETTINGS} unless defined $settings;
    my $out = `COLUMNS=200 $mdee $style $test_md 2>&1`;
    my @env = $out =~ /^(NUP_OPTS=.*)$/mg;
    \@env;
}

for my $style ('--style=nup -C 2', '--style=nup -C 1') {
    my $env = env_of_nup($style, 'foo');
    ok(@$env, "$style: nup is run");
    for (@$env) {
	like($_, qr/NUP_OPTS=\[(unset)?\]/, "$style: NUP_OPTS is cleared");
	like($_, qr/NO_USER_SETTINGS=\[foo nup\]/, "$style: nup in GETOPTEX_NO_USER_SETTINGS");
    }
}

{
    my $env = env_of_nup('--style=nup -C 2', undef);
    like($env->[0] // '', qr/NO_USER_SETTINGS=\[nup\]/, 'GETOPTEX_NO_USER_SETTINGS not set before');
    $env = env_of_nup('--style=nup -C 2', '*');
    like($env->[0] // '', qr/NO_USER_SETTINGS=\[\*\]/, '* is left as it is');
}

done_testing;
