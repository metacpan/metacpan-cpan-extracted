use v5.14;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

use lib '.';
use t::Util;

BEGIN {
    plan skip_all => 'getoptlong.sh is not available in PATH'
        if system('command -v getoptlong.sh >/dev/null 2>&1') != 0;
}

# The fold width is the width of a pane inside the border, which nup
# tells by --geometry (span), less the run-in width: it follows the
# border style.

my $mdee = File::Spec->rel2abs('script/mdee');
my $test_md = File::Spec->rel2abs('t/test.md');
$ENV{XDG_CONFIG_HOME} = tempdir(CLEANUP => 1);
$ENV{GETOPTEX_NO_USER_SETTINGS} = 'mdee';
$ENV{TERM_LUMINANCE} = 100;

sub fold_width {
    my $out = `COLUMNS=300 $mdee -ddn @_ $test_md 2>&1`;
    my($w) = $out =~ /fold_width=(\d+)/ or diag $out;
    $w;
}

subtest 'border style' => sub {
    plan skip_all => 'nup does not tell the width of a pane'
        unless (`nup -w80 -C2 --geometry 2>/dev/null </dev/null` // '') =~ /.* inset=.* span=\d+/;
    is fold_width('-w 80 -C2'), 32, 'heavy-box: 36 less the run-in 4';
    is fold_width('-w 80 -C2 --bs=frame:rbc'), 33, 'frame:rbc: 37 less 4';
    is fold_width('-w 80 -C2 --bs=c-box'), 29, 'c-box: 33 less 4';
    is fold_width('-w 80 -C2 --bs=none'), 34, 'no border: 38 inside the margin, less 4';
    is fold_width('-w 80 -C1'), 76, 'one pane without the border: 80 less 4';
    is fold_width('-w 80 -C1 --bs=frame:rbc'), 73, 'one pane with --bs: 77 less 4';
    is fold_width('-w 80 -C2 --runin=2'), 34, 'the run-in given';
};

# The settings of the user for nup do not change the geometry: NUP_OPTS
# is cleared before nup is asked
subtest 'NUP_OPTS' => sub {
    plan skip_all => 'nup does not tell the width of a pane'
        unless (`nup -w80 -C2 --geometry 2>/dev/null </dev/null` // '') =~ /.* inset=.* span=\d+/;
    local $ENV{NUP_OPTS} = '--bs=c-box';
    is fold_width('-w 80 -C2'), 32, 'heavy-box with NUP_OPTS';
};

# In herdr, nup lays the panes out in one column more with less on the
# alternate screen, and tells it by --geometry: the fold width follows
# it.  On a terminal of 171 columns made by script(1) (of BSD), in a
# herdr pane of 172 columns inside the border.
subtest 'herdr' => sub {
    plan skip_all => 'nup does not tell the width of a pane'
        unless (`nup -w80 -C2 --geometry 2>/dev/null </dev/null` // '') =~ /.* inset=.* span=\d+/;
    plan skip_all => 'script of BSD is not available'
        unless `script -q /dev/null echo ok 2>/dev/null` =~ /ok/;
    my $dir = tempdir(CLEANUP => 1);
    open my $fh, '>', "$dir/herdr" or die;
    print $fh <<'END';
#!/bin/sh
echo '{"result":{"layout":{"panes":[{"pane_id":"wF:p1","rect":{"width":'${HERDR_TEST_WIDTH:-174}'}}]}}}'
END
    close $fh;
    chmod 0755, "$dir/herdr";
    local $ENV{PATH} = "$dir:$ENV{PATH}";
    local $ENV{HERDR_PANE_ID} = 'wF:p1';
    local $ENV{LESS} = '';
    local $ENV{NUP_PAGER} = 'less --file-size';
    delete local @ENV{qw(NUP_PAGE_PAGER COLUMNS)};
    my $tty = sub {
        my $out = `script -q /dev/null sh -c 'stty cols ${\($ENV{TEST_COLS} // 171)} rows 30; $mdee -ddn @_ $test_md 2>&1' </dev/null`;
        my($w) = $out =~ /fold_width=(\d+)/ or diag $out;
        $w;
    };
    is $tty->(), 78, 'two panes in 172 columns: 82 less 4';
    is $tty->('--runlen=0'), 82, 'without the run-in';
    local $ENV{HERDR_PANE_ID} = 'wF:p9';
    is $tty->(), 77, 'not in the pane: 171 columns';
    $ENV{HERDR_PANE_ID} = 'wF:p1';
    local $ENV{TEST_COLS} = 100;
    local $ENV{HERDR_TEST_WIDTH} = 103;
    is $tty->(), 96, 'one pane goes to the pager of mdee: 100 columns less 4';
};

# A single pane without the border has no margin either
subtest 'one pane' => sub {
    plan skip_all => 'nup does not tell the inset'
        unless (`nup -w80 -C2 --geometry 2>/dev/null </dev/null` // '') =~ / inset=/;
    my $dir = tempdir(CLEANUP => 1);
    open my $fh, '>', "$dir/t.md" or die;
    print $fh "word\n";
    close $fh;
    my $out = `$mdee -w 80 -C1 --no-pager $dir/t.md 2>/dev/null </dev/null`;
    $out =~ s/\e\[[\d;]*[mK]//g;
    like $out, qr/^word/m, 'the text is at the left edge';
};

done_testing;
