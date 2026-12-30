use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

use App::optex::up;

# The pager on the alternate screen: less without -X and -F
subtest 'less_alt_screen' => sub {
    my @cases = (
        [ 'less --file-size', '',      1, 'less' ],
        [ 'less --file-size', '-crM',  1, 'LESS without -X and -F' ],
        [ 'less --file-size', 'R',     1, 'LESS without "-"' ],
        [ 'less +Gg',         '',      1, 'the default of nup' ],
        [ 'less -F +Gg',      '',      0, '-F' ],
        [ 'less --quit-if-one-screen', '', 0, '--quit-if-one-screen' ],
        [ 'less -X',          '',      0, '-X' ],
        [ 'less --no-init',   '',      0, '--no-init' ],
        [ 'less --file-size', '-crMX', 0, '-X in LESS' ],
        [ 'less --file-size', 'X',     0, '-X in LESS without "-"' ],
        [ 'less --file-size', '-F',    0, '-F in LESS' ],
    );
    for (@cases) {
        my($pager, $less, $alt, $name) = @$_;
        local $ENV{LESS} = $less;
        is !!App::optex::up::less_alt_screen($pager), !!$alt, $name;
    }
};

# The width of the pane from a herdr command in PATH, which gives the
# layout of the pane wF:p1, 114 columns wide
subtest 'herdr_alt_width' => sub {
    my $dir = tempdir(CLEANUP => 1);
    open my $fh, '>', "$dir/herdr" or die;
    print $fh <<'END';
#!/bin/sh
[ "$4" = wF:p1 ] || { echo '{"error":{"code":"pane_not_found"}}'; exit 1; }
echo '{"result":{"layout":{"panes":[{"pane_id":"wF:p0","rect":{"width":91}},{"pane_id":"wF:p1","rect":{"width":114}}]}}}'
END
    close $fh;
    chmod 0755, "$dir/herdr";
    local $ENV{PATH} = "$dir:$ENV{PATH}";

    local $ENV{HERDR_PANE_ID} = 'wF:p1';
    is App::optex::up::herdr_alt_width(111), 112, 'one more than the terminal';
    is_deeply [ App::optex::up::herdr_alt_width(112) ], [], 'the same as the terminal';
    is_deeply [ App::optex::up::herdr_alt_width(100) ], [], 'another border';

    $ENV{HERDR_PANE_ID} = 'wF:p9';
    is_deeply [ App::optex::up::herdr_alt_width(111) ], [], 'no such pane';

    delete $ENV{HERDR_PANE_ID};
    is_deeply [ App::optex::up::herdr_alt_width(111) ], [], 'not in herdr';
};

# --geometry tells the width of the output to the terminal, which is
# the one of the alternate screen with less in herdr: on a terminal of
# 111 columns made by script(1) (of BSD), with the herdr above
subtest '--geometry in herdr' => sub {
    plan skip_all => 'script of BSD is not available'
        unless `script -q /dev/null echo ok 2>/dev/null` =~ /ok/;
    my $dir = tempdir(CLEANUP => 1);
    open my $fh, '>', "$dir/herdr" or die;
    print $fh <<'END';
#!/bin/sh
echo '{"result":{"layout":{"panes":[{"pane_id":"wF:p1","rect":{"width":114}}]}}}'
END
    close $fh;
    chmod 0755, "$dir/herdr";
    local $ENV{PATH} = "$dir:$ENV{PATH}";
    local $ENV{HERDR_PANE_ID} = 'wF:p1';
    local $ENV{LESS} = '';
    delete local @ENV{qw(NUP_OPTS NUP_PAGE_PAGER LESSKEY_CONTENT)};
    my $geom = sub {
        my $cmd = "stty cols 111 rows 30; optex -Mup @_ --geometry -- true";
        my $out = `script -q /dev/null sh -c '$cmd' </dev/null`;
        $out =~ /(device=.*)/ ? $1 : $out;
    };
    local $ENV{NUP_PAGER} = 'less --file-size';
    like $geom->(), qr/^device=tty width=112 /, 'one more column with less on the alternate screen';
    like $geom->('--no-pager'), qr/^device=tty width=111 /, 'not without the pager';
    like $geom->('-w', 100), qr/^device=tty width=100 /, 'not with -w';
    $ENV{NUP_PAGER} = 'less -F';
    like $geom->(), qr/^device=tty width=111 /, 'not with less -F';
};

done_testing;
