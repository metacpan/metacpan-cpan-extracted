use strict;
use warnings;
use Test::More;
use File::Spec;
use Config;

# Set PERL5LIB and PATH so child processes can find dependencies
BEGIN {
    my $blib = File::Spec->rel2abs('blib/lib');
    if (-d $blib) {
        $ENV{PERL5LIB} = join(':', $blib, $ENV{PERL5LIB} // '');
    }
    # Add Perl's bin directories to PATH for getoptlong.sh
    my @bindirs = grep { defined && -d } (
        $Config{installsitebin},
        $Config{installvendorbin},
        $Config{installbin},
    );
    $ENV{PATH} = join(':', @bindirs, $ENV{PATH} // '');
}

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

# The settings of the user are not those of the tests: with NUP_OPTS=-L,
# every command would have -L and its labels
delete @ENV{qw(NUP_OPTS NUP_PAGER NUP_PAGE_PAGER NUP_LESSKEY)};

use File::Temp qw(tempdir);
use File::Path qw(make_path);

# The startup file of Getopt::EX is read by the getoptex command
plan skip_all => 'no getoptex command'
    unless system('command -v getoptex >/dev/null 2>&1') == 0;

delete @ENV{qw(NUP_OPTS NUP_PAGER NUP_PAGE_PAGER NUP_LESSKEY GETOPTEX_NO_USER_SETTINGS)};
my $home = tempdir(CLEANUP => 1);
my $xdg = "$home/.config";
$ENV{HOME} = $home;
$ENV{XDG_CONFIG_HOME} = $xdg;

my $script = File::Spec->rel2abs('script/nup');

sub put {
    my($path, $text) = @_;
    (my $dir = $path) =~ s{/[^/]+$}{};
    make_path($dir);
    open my $fh, '>', $path or die "$path: $!\n";
    print $fh $text;
    close $fh;
}

# the command line by the dry-run, as in t/01_nup.t
sub nup {
    my $cmd = "$script -n --no-highlight @_ 2>&1";
    chomp(my $out = `$cmd`);
    $out;
}

like nup('cpanfile'), qr/-- ansicolumn cpanfile$/, 'no startup file';
unlike nup('cpanfile'), qr/ -L /, 'no startup file: no -L';

put("$xdg/nup/nuprc", "option default -L\noption --wide -C 3 -S 100\n");
like nup('cpanfile'), qr/-Mup .* -L .*-- ansicolumn cpanfile$/, 'option default';
like nup('--wide cpanfile'), qr/-Mup .* -C 3 -S 100 .*-- ansicolumn cpanfile$/, 'option before the file';
like nup('cpanfile --wide'), qr/-Mup .* -C 3 -S 100 .*-- ansicolumn cpanfile$/, 'option after the file';
like nup('-- ls --wide'), qr/-- ls --wide$/, 'not expanded after --';
like nup("--pager 'less -R' cpanfile"), qr/'--pager=less -R' /, 'quoted argument';
like nup("'a b.txt'"), qr/-- ansicolumn 'a b\.txt'$/, 'file name with a space';
{
    local $ENV{NUP_OPTS} = '-C 2';
    like nup('-C 4 cpanfile'), qr/-Mup .* -L -C 2 -C 4 .*-- ansicolumn cpanfile$/,
	'the startup file, NUP_OPTS, the command line';
}
{
    local $ENV{NUP_OPTS} = '--ac=--tabstop=4';
    like nup('--wide cpanfile'), qr/-C 3 -S 100 .*--tabstop=4 -- ansicolumn cpanfile$/,
	'--ac= in NUP_OPTS leaves the expansion';
}
{
    # getoptex is not run when the variable stops it, and nup reads the
    # variable as getoptex does
    my $bin = tempdir(CLEANUP => 1);
    chomp(my $getoptex = `command -v getoptex 2>/dev/null`);
    put("$bin/getoptex", qq{#!/bin/sh\necho run >> "$bin/log"\nexec "$getoptex" "\$@"\n});
    chmod 0755, "$bin/getoptex";
    local $ENV{PATH} = "$bin:$ENV{PATH}";
    for ([ 'nup', 1 ], [ '1', 1 ], [ '*', 1 ], [ 'mdee nup', 1 ], [ 'mdee,nup', 1 ],
	 [ "mdee, nup\tfoo", 1 ], [ '', 0 ], [ '0', 0 ], [ 'mdee', 0 ], [ 'nupx', 0 ], [ 'my-nup', 0 ]) {
	my($env, $stop) = @$_;
	local $ENV{GETOPTEX_NO_USER_SETTINGS} = $env;
	unlink "$bin/log";
	my $out = nup("cpanfile 'a b.txt'");
	is $out =~ / -L / ? 0 : 1, $stop, "GETOPTEX_NO_USER_SETTINGS='$env'";
	is -e "$bin/log" ? 0 : 1, $stop, "GETOPTEX_NO_USER_SETTINGS='$env': getoptex " . ($stop ? 'not run' : 'run');
	like $out, qr/-- ansicolumn cpanfile 'a b\.txt'$/, "GETOPTEX_NO_USER_SETTINGS='$env': arguments";
    }
}

like nup("'\xe9.txt'"), qr/-- ansicolumn '\xe9\.txt'$/, 'file name not in UTF-8';

unlink "$xdg/nup/nuprc";
put("$home/.nuprc", "option default -L\n");
like nup('cpanfile'), qr/-Mup .* -L /, '~/.nuprc';

done_testing;
