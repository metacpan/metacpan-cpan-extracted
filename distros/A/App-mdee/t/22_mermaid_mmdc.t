use strict;
use warnings;
use utf8;
use Test::More;
use open qw(:std :encoding(utf-8));

use File::Temp qw(tempdir);
use File::Path qw(make_path);

use lib '.';
use t::Util;

# image_types with mermaid and a mermaid_command whose name does not
# start with mmdr: it is run as mmdc of mermaid-cli, given the look by
# its options (-b, -s, -t) and the options of puppeteer in a file of
# -p, all the diagrams to be drawn from a Markdown file in one run,
# and one by one from a .mmd file each when that fails.  The stub here writes a
# PNG of 64x102 (3 rows) and logs its arguments.

$ENV{HOME} = my $dir = tempdir(CLEANUP => 1);
$ENV{TMPDIR} = "$dir/tmp";
mkdir "$dir/tmp";
my $cache = "$dir/tmp/mdee-mermaid-$>";

my $PH = "\x{10EEEE}";

my $log  = "$dir/log";
my $stub = "$dir/mmdc-stub";
$ENV{STUB_LOG} = $log;
{
    open my $fh, '>', $stub or die;
    print $fh "#!$^X\n", <<'STUB';
use strict;
use warnings;
my %opt;
for (my $i = 0; $i < @ARGV; $i++) {
    $opt{$ARGV[$i]} = $ARGV[$i + 1] if $ARGV[$i] =~ /^-[iotp]$/;
}
open my $log, '>>', $ENV{STUB_LOG} or die;
print $log "@ARGV\n";
close $log;
if ($ENV{STUB_CWD}) {
    require Cwd;
    open my $cwd, ">", $ENV{STUB_CWD} or die;
    print $cwd Cwd::getcwd(), "\n", ($ENV{HOME} // ''), "\n";
}
$opt{-i} =~ /\.(mmd|md)$/ or exit 2;
my $md = $1 eq 'md';
my $text = do { open my $in, '<', $opt{-i} or die; local $/; <$in> };
if ($text =~ /BAD/) {
    print STDERR "Error: Parse error on line 2:\n",
	"Parser.parseError (https://x.invalid/mermaid.mjs:1561:21)\n",
	"    at #evaluate (file:///x/ExecutionContext.js:402:19)\n";
    exit 1;
}
# a Markdown file: OUT-1.png, OUT-2.png ... for its diagrams
my @out = $md
    ? map { $opt{-o} =~ s/\.md$/-$_.png/r } 1 .. (() = $text =~ /^```mermaid$/mg)
    : $opt{-o};
for (@out) {
    open my $png, '>:raw', $_ or die;
    print $png "\x89PNG\r\n\x1a\n", pack('N', 13), 'IHDR',
	pack('NNCCCCC', 64, 102, 8, 6, 0, 0, 0), "\0\0\0\0",
	pack('N', 0), 'IEND', "\xae\x42\x60\x82";
}
STUB
    close $fh;
    chmod 0755, $stub;
}
sub runs { my @l; if (open my $fh, '<', $log) { @l = <$fh> } @l }

sub md {
    my($name, $text) = @_;
    open my $fh, '>:encoding(utf-8)', "$dir/$name" or die;
    print $fh $text;
    close $fh;
    "$dir/$name";
}

my $tty = "$dir/tty";
my $base = 'mode=light';
my $term = "image_term=80x24:16x34,image_tty=$tty,image_align=left";
my $img  = "$term,mermaid_command=$stub";

sub mdee_out {
    my($cfg, $md) = @_;
    unlink $tty;
    run("'-Mmd::config($cfg)' $md")->stdout;
}
sub plain { (my $s = shift) =~ s/\e\[[0-9;]*[mK]//g; $s }

my $doc = md('doc.md', join '',
    "```mermaid\nflowchart LR\n  A[入力] --> B\n```\n\n",
    "```mermaid\nsequenceDiagram\n  A->>B: hi\n```\n\n",
    "end\n");

# each diagram in a run of its own, with the options of mmdc
{
    my $out = mdee_out("$base,image_types=mermaid,$img", $doc);
    is(scalar(() = plain($out) =~ /^$PH/mg), 6, 'three rows for each diagram');
    my @runs = runs();
    is(scalar @runs, 1, 'one run for the diagrams');
    like($runs[0], qr/-i \S+\.md -o \S+\.md$/, 'from a Markdown file of them');
    like($runs[0], qr/-e png -t default -b white -s 1.5 -p \S+\.json\b/, 'the look by the options, and -p');
    unlike($runs[0], qr/ -q /, 'not -q, for the lines of the diagrams drawn');
    unlike($runs[0], qr/ --size/, 'no option of mmdr');
    like($runs[0], qr/ -c \S+\.json /, 'the config of Mermaid in a file of -c');
    is(scalar(() = glob "$cache/*.png"), 2, 'two diagrams are kept');
}

# the dark theme in the dark mode
{
    unlink $log;
    mdee_out("mode=dark,image_types=mermaid,$img", $doc);
    my($run) = runs();
    like($run // '', qr/-t dark -b #0d1117 /, 'the dark theme on the dark background');
}

# the browser goes to the network through a proxy that is not there,
# unless the command has its own options of puppeteer
{
    unlink $log;
    my $md = md('proxy.md', "```mermaid\ngraph TD\n  P1 --> Q1\n```\n");
    mdee_out("$base,image_types=mermaid,$img", $md);
    my($run) = runs();
    ok(($run // '') =~ /-p (\S+)/, 'proxy: -p is given');
    unlink $log;
    $md = md('proxy2.md', "```mermaid\ngraph TD\n  P2 --> Q2\n```\n");
    mdee_out("$base,image_types=mermaid,$term,mermaid_command=$stub -p /my/config.json", $md);
    ($run) = runs();
    is(scalar(() = ($run // '') =~ /-p /g), 1, 'proxy: not given with -p of the command');
    unlink $log;
    $md = md('conf2.md', "```mermaid\ngraph TD\n  C2 --> D2\n```\n");
    mdee_out("$base,image_types=mermaid,$term,mermaid_command=$stub -c /my/mermaid.json", $md);
    ($run) = runs();
    is(scalar(() = ($run // '') =~ /(?:^| )-c /g), 1, 'config: not given with -c of the command');
}

# a diagram with an error stops the run of all: they are drawn one by
# one then, and the others are shown
{
    unlink $log;
    my $out = mdee_out("$base,image_types=mermaid,$img", md('mixed.md', join '',
	"```mermaid\ngraph TD\n  M1 --> M2\n```\n\n",
	"```mermaid\nBAD\n```\n\n",
	"```mermaid\ngraph TD\n  M3 --> M4\n```\n"));
    my @runs = runs();
    is(scalar @runs, 4, 'mixed: one run of all, and one for each');
    like($runs[0], qr/-i \S+\.md /, 'mixed: all first');
    is(scalar(grep { /-i \S+\.mmd / } @runs[1..$#runs]), 3, 'mixed: then each from a .mmd file');
    is(scalar(() = plain($out) =~ /^$PH/mg), 6, 'mixed: the others are shown');
    is(scalar(() = $out =~ /Parse error/g), 1, 'mixed: the error of the bad one');
}

# a single diagram is drawn from a .mmd file
{
    unlink $log;
    mdee_out("$base,image_types=mermaid,$img", md('single.md', "```mermaid\ngraph TD\n  S1 --> S2\n```\n"));
    my @runs = runs();
    is(scalar @runs, 1, 'single: one run');
    like($runs[0] // '', qr/-i \S+\.mmd /, 'single: from a .mmd file');
    like($runs[0] // '', qr/ -q /, 'single: -q');
}

# the message of mmdc, without the stack of JavaScript after it
{
    my $out = mdee_out("$base,image_types=mermaid,$img", md('bad.md', "```mermaid\nBAD\n```\n"));
    my @box = grep { /\x{2502}/ } split /\n/, plain($out);
    is(scalar @box, 1, 'bad: one line of the message');
    like($box[0] // '', qr/Error: Parse error on line 2:/, 'bad: the error');
    unlike($out, qr/parseError|ExecutionContext/, 'bad: no stack');
}

# the browser for mmdc: the first found, unless PUPPETEER_EXECUTABLE_PATH
{
    require App::Greple::md::Mermaid;
    open my $fh, '>', "$dir/chrome" or die; close $fh; chmod 0755, "$dir/chrome";
    local @App::Greple::md::Mermaid::BROWSERS = ("$dir/none/chrome", "$dir/chrome");
    local $ENV{PUPPETEER_EXECUTABLE_PATH};
    local $ENV{PUPPETEER_CACHE_DIR} = "$dir/none";
    is(App::Greple::md::Mermaid::browser(), "$dir/chrome", 'browser: the first found');
    local @App::Greple::md::Mermaid::BROWSERS = ('chrome');
    local $ENV{PATH} = "$dir/none:$dir";
    is(App::Greple::md::Mermaid::browser(), "$dir/chrome", 'browser: a name in PATH');
    $ENV{PUPPETEER_EXECUTABLE_PATH} = '/my/chrome';
    is(App::Greple::md::Mermaid::browser(), undef, 'browser: none with PUPPETEER_EXECUTABLE_PATH');
}

# the newest chrome-headless-shell of puppeteer comes before @BROWSERS
{
    require App::Greple::md::Mermaid;
    my $cache = "$dir/pptr";
    my $shell = sub {
	my($build, $mode) = @_;
	my $d = "$cache/chrome-headless-shell/$build/chrome-headless-shell-mac-arm64";
	make_path($d);
	open my $fh, '>', "$d/chrome-headless-shell" or die; close $fh;
	chmod $mode // 0755, "$d/chrome-headless-shell";
	"$d/chrome-headless-shell";
    };
    $shell->('mac_arm-9.0.0.1');
    my $new = $shell->('mac_arm-131.0.6778.204');
    $shell->('mac_arm-143.0.7499.40', 0644);	# not executable
    $shell->('linux-150.0.0.1');			# of another platform
    local $App::Greple::md::Mermaid::PLATFORM = 'mac_arm';
    local @App::Greple::md::Mermaid::BROWSERS = ("$dir/chrome");
    local $ENV{PUPPETEER_EXECUTABLE_PATH};
    local $ENV{PUPPETEER_CACHE_DIR} = $cache;
    is(App::Greple::md::Mermaid::browser(), $new, 'browser: the newest headless shell');
    {
	local $ENV{PUPPETEER_CACHE_DIR};
	local $ENV{HOME} = "$dir/home";
	make_path("$dir/home/.cache");
	symlink $cache, "$dir/home/.cache/puppeteer" or die;
	is(App::Greple::md::Mermaid::browser(), $new =~ s/^\Q$cache\E/$dir\/home\/.cache\/puppeteer/r,
	   'browser: the headless shell in ~/.cache/puppeteer');
	local $ENV{PUPPETEER_CACHE_DIR} = '';
	is(App::Greple::md::Mermaid::browser(), $new =~ s/^\Q$cache\E/$dir\/home\/.cache\/puppeteer/r,
	   'browser: an empty PUPPETEER_CACHE_DIR is not set');
    }
    {
	require Cwd;
	my $cwd = Cwd::getcwd();
	chdir $dir or die;
	local $ENV{PUPPETEER_CACHE_DIR} = 'pptr';
	my $got = App::Greple::md::Mermaid::browser();
	chdir $cwd or die;
	# the same file, by an absolute path (/var is /private/var on macOS)
	ok(defined $got && File::Spec->file_name_is_absolute($got)
	   && (stat $got)[1] == (stat $new)[1],
	   'browser: the headless shell by an absolute path');
    }
    {
	# a cache directory with the characters of a pattern in its name
	my $odd = "$dir/p[t]{r}*?~";
	make_path("$odd/chrome-headless-shell");
	symlink "$cache/chrome-headless-shell/mac_arm-131.0.6778.204",
	    "$odd/chrome-headless-shell/mac_arm-131.0.6778.204" or die;
	local $ENV{PUPPETEER_CACHE_DIR} = $odd;
	is(App::Greple::md::Mermaid::browser(), $new =~ s/^\Q$cache\E/$odd/r,
	   'browser: the headless shell in a directory of an odd name');
	local $App::Greple::md::Mermaid::PLATFORM;
	is(App::Greple::md::Mermaid::browser(), "$dir/chrome",
	   'browser: no headless shell on an unknown platform');
    }
    $ENV{PUPPETEER_EXECUTABLE_PATH} = '/my/chrome';
    is(App::Greple::md::Mermaid::browser(), undef, 'browser: no headless shell with PUPPETEER_EXECUTABLE_PATH');
}

# without a command, the first of mmdc and mmdr found in PATH
{
    require App::Greple::md::Mermaid;
    mkdir "$dir/bin";
    symlink $stub, "$dir/bin/mmdc" or die;
    local $ENV{PATH} = "$dir/none:$dir/bin";
    is(App::Greple::md::Mermaid::default_command(), 'mmdc', 'PATH: mmdc when there is no mmdr');
    symlink $stub, "$dir/bin/mmdr" or die;
    is(App::Greple::md::Mermaid::default_command(), 'mmdc', 'PATH: mmdc first');
    unlink "$dir/bin/mmdc";
    is(App::Greple::md::Mermaid::default_command(), 'mmdr', 'PATH: mmdr when there is no mmdc');
    local $ENV{PATH} = "$dir/none";
    is(App::Greple::md::Mermaid::default_command(), 'mmdc', 'PATH: mmdc when none is found');
}

# the command is run in a fresh directory of its own with an empty
# configuration file of puppeteer; the home directory is not changed
{
    require Cwd;
    my $realcache = Cwd::realpath($cache);
    my $cwd = "$dir/cwd";
    local $ENV{STUB_CWD} = $cwd;
    my $new = md('cwd.md', "```mermaid\nflowchart LR\n  C --> D\n```\n");
    mdee_out("$base,image_types=mermaid,$img", $new);
    open my $fh, '<', $cwd or die;
    chomp(my $ran  = <$fh>);
    chomp(my $rhom = <$fh>);
    like(Cwd::realpath($ran), qr{^\Q$realcache\E/}, 'mmdc runs under the cache, not in the document dir');
    is($rhom, $ENV{HOME}, 'its home directory is not changed');

    require App::Greple::md::Mermaid;
    my $here = Cwd::getcwd();
    mkdir "$dir/repo";
    chdir "$dir/repo" or die;
    my $pwd = "$dir/pwd";
    my @pwd = ($^X, '-MCwd', '-e', <<'PERL');
opendir my $d, ".";
my @e = sort grep !/^\.\.?$/, readdir $d;
my $c = do { local(@ARGV, $/) = ".puppeteerrc.json"; <> } // "";
print Cwd::getcwd(), "\n", $ENV{HOME}, "\n", "@e", "\n", $c;
PERL
    local $ENV{HOME} = "$dir/home";
    App::Greple::md::Mermaid::run({ out => $pwd }, @pwd);
    my($rcwd, $rhome, $entries, $config) = split /\n/, slurp($pwd);
    like(Cwd::realpath($rcwd), qr{^\Q$realcache\E/}, 'run: in a directory under the cache');
    isnt(Cwd::realpath($rcwd), Cwd::realpath("$dir/repo"), 'run: not the current directory');
    is($rhome, "$dir/home", 'run: the home directory is kept');
    is($entries, '.puppeteerrc.json', 'run: only the configuration file is there');
    is($config, '{}', 'run: and it is empty');
    symlink $^X, "$dir/repo/perl-here" or die;
    ok(App::Greple::md::Mermaid::run({ out => $pwd }, './perl-here', '-e', 'print 1'),
       'run: a command by a relative path is found');
    chdir $here or die;
}
sub slurp { open my $fh, '<', shift or die; local $/; <$fh> }

done_testing;
