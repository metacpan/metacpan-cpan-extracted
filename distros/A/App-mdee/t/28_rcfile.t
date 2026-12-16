use v5.14;
use warnings;

use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use File::Path qw(make_path);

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

# The startup file of Getopt::EX is read by the getoptex command
plan skip_all => 'no getoptex command'
    unless system('command -v getoptex >/dev/null 2>&1') == 0;

delete $ENV{GETOPTEX_NO_USER_SETTINGS};
my $home = tempdir(CLEANUP => 1);
my $xdg = "$home/.config";
$ENV{HOME} = $home;
$ENV{XDG_CONFIG_HOME} = $xdg;

my $mdee = File::Spec->rel2abs('script/mdee');
my $test_md = File::Spec->rel2abs('t/test.md');

sub put {
    my($path, $text) = @_;
    (my $dir = $path) =~ s{/[^/]+$}{};
    make_path($dir);
    open my $fh, '>', $path or die "$path: $!\n";
    print $fh $text;
    close $fh;
}

# the command line of nup by the dry-run
sub nup_of {
    my $out = `COLUMNS=200 $mdee -n --style=nup @_ 2>&1`;
    my($nup) = $out =~ /^.*?(nup .*)$/m;
    $nup // $out;
}

unlike nup_of($test_md), qr/ --pane=/, 'no startup file';

put("$xdg/mdee/mdeerc", "option default -C 2\noption --three -C 3\n");
like nup_of($test_md), qr/ --pane=2 /, 'option default';
like nup_of("--three $test_md"), qr/ --pane=3 /, 'option before the file';
like nup_of("$test_md --three"), qr/ --pane=3 /, 'option after the file';
like nup_of("-C 4 $test_md"), qr/ --pane=4 /, 'the command line wins over option default';

{
    local $ENV{GETOPTEX_NO_USER_SETTINGS} = 'mdee';
    unlike nup_of($test_md), qr/ --pane=/, 'GETOPTEX_NO_USER_SETTINGS';
}

unlink "$xdg/mdee/mdeerc";
put("$home/.mdeerc", "option default -C 2\n");
like nup_of($test_md), qr/ --pane=2 /, '~/.mdeerc';

done_testing;
