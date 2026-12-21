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

my $mdee = File::Spec->rel2abs('script/mdee');
my $test_md = File::Spec->rel2abs('t/test.md');

# Isolate tests from user's ~/.config/mdee/config.sh, and from the
# startup file of the user (~/.mdeerc as well)
use File::Temp qw(tempdir);
my $empty_config = tempdir(CLEANUP => 1);
$ENV{XDG_CONFIG_HOME} = $empty_config;
$ENV{GETOPTEX_NO_USER_SETTINGS} = 'mdee';
# Do not ask the terminal for its background color: the reply of a
# busy terminal can come after termcolor gave up and shows up as input.
$ENV{TERM_LUMINANCE} = 100;
# Images are shown to a pipe, as the output of the tests: not on the
# terminal the tests run in, unless a test asks for it
delete @ENV{qw(TERM_PROGRAM TERM_PROGRAM_VERSION)};
$ENV{TERM} = 'xterm-256color' if ($ENV{TERM} // '') eq 'xterm-kitty';

# Check if mdee exists
ok(-x $mdee, 'mdee is executable');

# Test: help option
subtest 'help option' => sub {
    my $out = `$mdee --help 2>&1`;
    like($out, qr/dee.*Markdown/i, '--help shows description');
    like($out, qr/--mode/, '--help shows --mode option');
    like($out, qr/--theme/, '--help shows --theme option');
    like($out, qr/--filter/, '--help shows --filter option');
    like($out, qr/\[no-\]fold/, '--help shows --fold option');
    like($out, qr/\[no-\]table/, '--help shows --table option');
    like($out, qr/\[no-\]nup/, '--help shows --nup option');
    like($out, qr/^Version \d/m, '--help shows the version');
    unlike($out, qr/^=|^\s*\z/m, 'no POD commands and no empty line at the end');

    # only NAME, VERSION and SYNOPSIS, wherever they are and whatever
    # comes after them in the POD at the top of the script
    my $dir = tempdir(CLEANUP => 1);
    open my $in, '<', $mdee or die;
    my $script = do { local $/; <$in> };
    $script =~ s/^=cut$/=head1 EXTRA\n\nNot for help.\n\n=cut/m or die;
    open my $fh, '>', "$dir/mdee" or die;
    print $fh $script;
    close $fh;
    chmod 0755, "$dir/mdee";
    my $extra = `$dir/mdee --help 2>&1`;
    unlike($extra, qr/EXTRA|Not for help/, '--help leaves out the other sections');
    like($extra, qr/--mode/, '--help still shows the options');
};

# Test: version option
subtest 'version option' => sub {
    my $out = `$mdee --version 2>&1`;
    like($out, qr/^\d+\.\d+/, '--version shows version number');
};

# Test: dryrun option
subtest 'dryrun option' => sub {
    my $out = `COLUMNS=200 $mdee --dryrun $test_md 2>&1`;
    like($out, qr/greple/, '--dryrun shows greple command');
    like($out, qr/nup/, '--dryrun shows nup command');
    like($out, qr/^greple '-Mmd::config\(mode=/m, '--dryrun shows the greple command line');
    like($out, qr/ \\\n    \| nup /, '--dryrun joins the stages with |');
    unlike($out, qr/run_greple/, '--dryrun shows commands, not function names');
};

# Test: mode option
subtest 'mode option' => sub {
    my $out_light = `$mdee --mode=light -s cat $test_md 2>&1`;
    my $out_dark = `$mdee --mode=dark -s cat $test_md 2>&1`;
    isnt($out_light, $out_dark, 'light and dark modes produce different output');
    # TERM_LUMINANCE decides the mode without asking the terminal
    my $dark = `TERM_LUMINANCE=10 $mdee -n $test_md 2>&1`;
    like($dark, qr/^greple '-Mmd::config\(mode=dark/m, 'TERM_LUMINANCE below 50 selects dark mode');
    my $light = `TERM_LUMINANCE=90 $mdee -n $test_md 2>&1`;
    like($light, qr/^greple '-Mmd::config\(mode=light/m, 'TERM_LUMINANCE of 50 or more selects light mode');
};

# Test: no-nup option
subtest 'no-nup option' => sub {
    my $out = `$mdee -d --dryrun --no-nup $test_md 2>&1`;
    unlike($out, qr/run_nup/, '--no-nup excludes nup from pipeline');
};

# Test: no-fold option
subtest 'no-fold option' => sub {
    my $out = `$mdee -ddn --no-fold $test_md 2>&1`;
    my ($greple_line) = $out =~ /^(debug: greple .*)$/m;
    unlike($greple_line // '', qr/fold=1\b/, '--no-fold excludes fold from greple');
};

# Test: no-table option
subtest 'no-table option' => sub {
    my $ddn = `$mdee -ddn --no-table $test_md 2>&1`;
    unlike($ddn, qr/table=1/, '--no-table excludes table=1 from config');
    like($ddn, qr/table=0/, '--no-table sends table=0 to config');

    # Verify actual behavior: table should NOT be formatted
    use Encode 'decode_utf8';
    my $out = decode_utf8(`$mdee --no-nup --no-fold --no-table $test_md 2>&1`);
    unlike($out, qr/\x{2502}/, '--no-table does not produce box-drawing chars');
};

# Test: filter option
subtest 'filter option' => sub {
    my $ddn = `$mdee -ddn -f $test_md 2>&1`;
    unlike($ddn, qr/fold=1\b/, '-f disables fold');
    unlike($ddn, qr/run_nup/, '-f disables nup');
    like($ddn, qr/table=1/, '-f keeps table enabled');
};

# Test: style option
subtest 'style option' => sub {
    my $nup = `COLUMNS=200 $mdee -d --dryrun --style=nup $test_md 2>&1`;
    like($nup, qr/run_nup/, '--style=nup includes nup');

    my $nup_ddn2 = `COLUMNS=200 $mdee -ddn --style=nup $test_md 2>&1`;
    like($nup_ddn2, qr/fold=1\b/, '--style=nup includes fold');

    my $nup_ddn = `COLUMNS=200 $mdee -ddn --style=nup $test_md 2>&1`;
    like($nup_ddn, qr/table=1/, '--style=nup includes table');

    my $pager = `$mdee -d --dryrun --style=pager $test_md 2>&1`;
    unlike($pager, qr/run_nup/, '--style=pager excludes nup');
    like($pager, qr/run_pager/, '--style=pager includes pager');

    my $pager_ddn2 = `$mdee -ddn --style=pager $test_md 2>&1`;
    like($pager_ddn2, qr/fold=1\b/, '--style=pager includes fold');

    my $pager_ddn = `$mdee -ddn --style=pager $test_md 2>&1`;
    like($pager_ddn, qr/table=1/, '--style=pager includes table');

    my $cat = `$mdee -d --dryrun --style=cat $test_md 2>&1`;
    unlike($cat, qr/run_nup/, '--style=cat excludes nup');

    my $cat_ddn = `$mdee -ddn --style=cat $test_md 2>&1`;
    like($cat_ddn, qr/fold=1\b/, '--style=cat includes fold');
    like($cat_ddn, qr/table=1/, '--style=cat includes table');

    my $filter_ddn = `$mdee -ddn --style=filter $test_md 2>&1`;
    unlike($filter_ddn, qr/fold=1\b/, '--style=filter excludes fold');
    unlike($filter_ddn, qr/run_nup/, '--style=filter excludes nup');
    like($filter_ddn, qr/table=1/, '--style=filter includes table');

    my $raw_ddn = `$mdee -ddn --style=raw $test_md 2>&1`;
    unlike($raw_ddn, qr/fold=1\b/, '--style=raw excludes fold');
    unlike($raw_ddn, qr/table=1/, '--style=raw excludes table');
    like($raw_ddn, qr/table=0/, '--style=raw sends table=0');
    unlike($raw_ddn, qr/run_nup/, '--style=raw excludes nup');

    my $bogus = `$mdee --dryrun --style=bogus $test_md 2>&1`;
    like($bogus, qr/unknown style/, '--style=bogus produces error');
};

# Test: plain option
subtest 'plain option' => sub {
    my $out = `$mdee -d --dryrun -p $test_md 2>&1`;
    unlike($out, qr/run_nup/, '-p excludes nup');
    like($out, qr/run_pager/, '-p includes pager');

    my $ddn = `$mdee -ddn -p $test_md 2>&1`;
    like($ddn, qr/fold=1\b/, '-p includes fold');
    like($ddn, qr/table=1/, '-p includes table');
};

# Test: style override
subtest 'style override' => sub {
    my $ddn = `$mdee -ddn -f --fold $test_md 2>&1`;
    like($ddn, qr/fold=1\b/, '-f --fold enables fold');
    unlike($ddn, qr/run_nup/, '-f --fold keeps nup disabled');

    my $out2 = `$mdee -d --dryrun -p --no-fold $test_md 2>&1`;
    like($out2, qr/run_pager/, '-p --no-fold keeps pager');
    my $ddn2 = `$mdee -ddn -p --no-fold $test_md 2>&1`;
    unlike($ddn2, qr/fold=1\b/, '-p --no-fold disables fold');
};

# Test: width option
subtest 'width option' => sub {
    # Use actual execution: narrow width should produce more lines than wide
    my $narrow = `$mdee -s cat --width=30 $test_md 2>&1`;
    my $wide   = `$mdee -s cat --width=200 $test_md 2>&1`;
    my @narrow_lines = split /\n/, $narrow;
    my @wide_lines   = split /\n/, $wide;
    ok(@narrow_lines > @wide_lines, '--width=30 produces more lines than --width=200');
};

# Test: tee module with fold (actual execution)
subtest 'tee fold execution' => sub {
    # Use a narrow width to force folding of long lines
    # Line 77 in test.md has a long description that should wrap
    my $out = `$mdee --no-nup --no-table --fold --width=40 $test_md 2>&1`;
    is($?, 0, 'mdee with fold exits successfully');
    # The long line should be wrapped, resulting in more lines than original
    my @lines = split /\n/, $out;
    ok(@lines > 10, 'fold produces wrapped output');
    # Check that ANSI sequences are present (greple highlighting worked)
    like($out, qr/\e\[/, 'output contains ANSI escape sequences');
};

# Test: list marker patterns in fold
subtest 'list marker patterns' => sub {
    use File::Temp qw(tempfile);
    my $long = "x" x 80;

    # Helper: count output lines from fold
    my $fold_lines = sub {
        my ($input) = @_;
        my ($fh, $tmp) = tempfile(SUFFIX => '.md', UNLINK => 1);
        print $fh $input;
        close $fh;
        my $out = `$mdee --no-nup --no-table --fold --width=40 --mode=light $tmp 2>&1`;
        return split /\n/, $out;
    };

    # 1. (traditional) should fold
    ok($fold_lines->("1. $long\n") > 1, '1. list item is folded');

    # 1) (CommonMark paren) should fold
    ok($fold_lines->("1) $long\n") > 1, '1) list item is folded');

    # #. (Pandoc auto-number) should fold
    ok($fold_lines->("    #. $long\n") > 1, '#. list item is folded');

    # #) should fold
    ok($fold_lines->("    #) $long\n") > 1, '#) list item is folded');

    # + (CommonMark bullet) should fold with the continuation indented
    # under the text; without the md fold the output is still folded,
    # but from the start of the line
    my @plus = map { s/\e\[[\d;]*[mK]//gr }
        $fold_lines->("+ " . join(' ', ('word') x 30) . "\n");
    ok(@plus > 1, '+ list item is folded');
    is(scalar(grep { !/^  \S/ } @plus[1..$#plus]), 0,
       '+ list item continuation lines are indented');
};

# Test: md module table formatting (actual execution)
subtest 'md module table execution' => sub {
    # Run with table formatting enabled
    my $out = `$mdee --no-nup --no-fold --table $test_md 2>&1`;
    is($?, 0, 'mdee with table exits successfully');
    # Table should be formatted with aligned columns
    # The separator line |---|---|---| should have consistent dashes
    use Encode 'decode_utf8';
    like(decode_utf8($out), qr/─+┼─+┼─+/, 'table separator is formatted with box-drawing');
    # Check that ANSI sequences are present
    like($out, qr/\e\[/, 'output contains ANSI escape sequences');

    # --no-rule: ASCII separators instead of box-drawing
    my $norule = decode_utf8(`$mdee --no-nup --no-fold --table --no-rule $test_md 2>&1`);
    is($?, 0, 'mdee with --no-rule exits successfully');
    like($norule, qr/[-]+\|[-]+/, '--no-rule produces ASCII separator');
    unlike($norule, qr/[├┼┤─│]/, '--no-rule does not produce box-drawing chars');
};

# Test: combined execution (fold + table)
subtest 'combined execution' => sub {
    my $out = `$mdee --no-nup --fold --table --width=60 $test_md 2>&1`;
    is($?, 0, 'mdee with fold+table exits successfully');
    like($out, qr/\e\[/, 'output contains ANSI escape sequences');
    # Both table formatting and text should be present
    like($out, qr/greple.*Pattern matching/s, 'table content is present');
};

# Test: show option (verify actual output behavior)
subtest 'show option' => sub {
    # Helper: check if text has ANSI color directly applied
    # Markers and content may be colored separately (emphasis_mark),
    # so match ANSI before either the marker or the content.
    sub has_ansi_around {
        my ($out, $text) = @_;
        return $out =~ /\e\[[0-9;]*m\Q$text\E/;
    }
    sub has_bold_coloring {
        my ($out) = @_;
        # Markers (**) are colored with emphasis_mark, content with bold
        return $out =~ /\e\[[0-9;]*m\*\*.*bold text.*\*\*/;
    }
    sub has_italic_coloring {
        my ($out) = @_;
        return $out =~ /\e\[[0-9;]*m_.*italic text.*_/;
    }

    # Default: bold should be colored (--no-theme to test with markers visible)
    my $default = `$mdee -f --no-theme $test_md 2>&1`;
    ok(has_bold_coloring($default), 'default has bold formatting');

    # --show bold=0: bold should NOT be colored
    my $no_bold = `$mdee -f --no-theme --show bold=0 $test_md 2>&1`;
    ok(!has_bold_coloring($no_bold), '--show bold=0 disables bold');

    # --show italic=0: italic should NOT be colored
    my $no_italic = `$mdee -f --no-theme --show italic=0 $test_md 2>&1`;
    ok(!has_italic_coloring($no_italic), '--show italic=0 disables italic');

    # --show all= disables all formatting
    my $all_off = `$mdee -f --no-theme '--show=all=' $test_md 2>&1`;
    ok(!has_bold_coloring($all_off), '--show all= disables bold');

    # --show all= --show bold: only bold colored
    my $only_bold = `$mdee -f --no-theme '--show=all=' --show=bold $test_md 2>&1`;
    ok(has_bold_coloring($only_bold), '--show all= --show bold enables bold');
    ok(!has_italic_coloring($only_bold), '--show all= --show bold disables italic');

    # unknown field should error
    my $unknown = `$mdee --dryrun --show unknown $test_md 2>&1`;
    like($unknown, qr/unknown field/, '--show unknown produces error');
};

# Test: config file defaults
subtest 'config file defaults' => sub {
    use File::Temp qw(tempdir);
    my $tmpdir = tempdir(CLEANUP => 1);
    my $config_dir = "$tmpdir/mdee";
    mkdir $config_dir;

    # Test default[style]
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[style]='pager'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light $test_md 2>&1`;
        like($out, qr/run_pager/, 'default[style]=pager adds pager');
        unlike($out, qr/run_nup/, 'default[style]=pager removes nup');
    }

    # Settings in config.sh take precedence over the default themes
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "md_config+=(table_cell_mark=+)\n";
        print $fh "pass_md+=(--cm 'emphasis_mark=sub{\"@@\"}')\n";
        close $fh;
        my $md = File::Spec->rel2abs('t/table_wrap.md');
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -s cat -w 40 $md 2>&1`;
        like(decode_utf8($out), qr/\x{2502}\+the quick/m, 'md_config in config.sh overrides the default markcell theme');
        my $bold = `XDG_CONFIG_HOME=$tmpdir $mdee -s cat $test_md 2>&1`;
        like($bold, qr/@@/, 'pass_md in config.sh overrides the default nomark theme');
    }

    # Test default[width]
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[width]=40\n";
        close $fh;
        my $out = `COLUMNS=200 XDG_CONFIG_HOME=$tmpdir $mdee -ddn --mode=light $test_md 2>&1`;
        like($out, qr/debug: nup .*-w 40/, 'default[width]=40 sets the output width');
        like($out, qr/fold_width=36\b/, 'default[width]=40 gives a fold width of 36, in one pane without the border');
    }

    # Test default[fold_width]
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[fold_width]=40\n";
        close $fh;
        my $out = `COLUMNS=200 XDG_CONFIG_HOME=$tmpdir $mdee -ddn --mode=light $test_md 2>&1`;
        like($out, qr/fold_width=40\b/, 'default[fold_width]=40 sets fold width');
        unlike($out, qr/debug: nup .*-w /, 'default[fold_width] does not set the output width');
    }

    # Test default[base_color]
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[base_color]='Crimson'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -dd --dryrun --mode=light $test_md 2>&1`;
        like($out, qr/base_color=.*Crimson/, 'default[base_color]=Crimson is passed via config');
    }

    # Test command-line overrides config defaults
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[style]='pager'\ndefault[width]=40\n";
        close $fh;
        my $out = `COLUMNS=200 XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light -s nup -w 200 $test_md 2>&1`;
        like($out, qr/run_nup/, '-s nup overrides default[style]=pager');
    }

    # Test custom theme defined in config.sh
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh <<'CONF';
theme_light[base]='<DarkCyan>=y25'
theme_dark[base]='<DarkCyan>=y80'
CONF
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light $test_md 2>&1`;
        like($out, qr/DarkCyan/, 'custom theme from config.sh is loaded');
    }

    # Test theme partial override in config.sh
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "theme_light[base]='<Crimson>=y25'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light $test_md 2>&1`;
        like($out, qr/Crimson/, 'theme partial override in config.sh works');
    }

    # Test default[theme] with single theme
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[theme]='warm'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light $test_md 2>&1`;
        is($?, 0, 'default[theme]=warm loads successfully');
        like($out, qr/Coral/, 'default[theme]=warm applies Coral base color');
    }

    # Test default[theme] with comma-separated themes
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[theme]='warm,hashed'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light $test_md 2>&1`;
        is($?, 0, 'default[theme]=warm,hashed loads successfully');
        like($out, qr/Coral/, 'default[theme]=warm,hashed applies warm');
        like($out, qr/hashed\.h3=1/, 'default[theme]=warm,hashed applies hashed');
    }

    # Test --theme skips default[theme] (flag set by callback)
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "default[theme]='warm'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light --no-theme --theme=warm $test_md 2>&1`;
        like($out, qr/Coral/, '--no-theme --theme=warm applies warm');
        unlike($out, qr/###/, '--no-theme --theme=warm skips hashed');
    }

    # Test --theme and --no-theme skip default[theme]: the result must
    # differ from what default[theme] gives
    {
        open my $fh, q(>), "$config_dir/config.sh" or die;
        print $fh "default[theme]='warm'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light --no-theme $test_md 2>&1`;
        unlike($out, qr/Coral/, q(--no-theme skips default[theme]));
        $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light --theme=hashed $test_md 2>&1`;
        unlike($out, qr/Coral/, q(--theme skips default[theme]));
        like($out, qr/hashed\.h3=1/, q(--theme still adds to the built-in default));
        open $fh, q(>), "$config_dir/config.sh" or die;
        print $fh "default[theme]='hashed'\n";
        close $fh;
        $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light --theme=warm $test_md 2>&1`;
        like($out, qr/Coral/, q(the theme given with --theme is applied));
    }

    # Test --base-color overrides config theme override
    {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh "theme_light[base]='<Crimson>=y25'\n";
        close $fh;
        my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -dd --dryrun --mode=light -B Ivory $test_md 2>&1`;
        like($out, qr/base_color=.*Ivory/, '--base-color overrides config theme override');
        unlike($out, qr/base_color=.*Crimson/, '--base-color takes priority over config');
    }
};

# Test: external theme file loading
subtest 'external theme file' => sub {
    use File::Temp qw(tempdir);
    my $tmpdir = tempdir(CLEANUP => 1);
    my $theme_dir = "$tmpdir/mdee/theme";
    system("mkdir -p $theme_dir") == 0 or die "mkdir failed";

    # Create a test theme file (modifies theme_light/theme_dark)
    open my $fh, '>', "$theme_dir/testtheme.sh" or die;
    print $fh <<'THEME';
theme_light[base]='<Crimson>=y25'
theme_dark[base]='<Crimson>=y80'
THEME
    close $fh;

    # Test loading external theme
    my $out = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light --theme=testtheme $test_md 2>&1`;
    is($?, 0, 'external theme loads successfully');
    like($out, qr/Crimson/, 'external theme base color is applied');

    # Test dark mode with external theme (inherits from light)
    my $dark = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=dark --theme=testtheme $test_md 2>&1`;
    is($?, 0, 'external dark theme loads successfully');
    like($dark, qr/Crimson/, 'external dark theme has base color');

    # Test --theme=FILE (file path direct loading)
    my $out_file = `XDG_CONFIG_HOME=$tmpdir $mdee -d --dryrun --mode=light --theme=$theme_dir/testtheme.sh $test_md 2>&1`;
    is($?, 0, '--theme=FILE loads successfully');
    like($out_file, qr/Crimson/, '--theme=FILE applies theme colors');

    # A file in the current directory with the name of a theme is not
    # run: only a name with a slash is a file
    my $cwd_dir = "$tmpdir/cwd";
    mkdir $cwd_dir or die;
    open my $cfh, '>', "$cwd_dir/hashed" or die;
    print $cfh "echo CWD-THEME-RAN >&2\n";
    close $cfh;
    my $cwd_out = `cd $cwd_dir && XDG_CONFIG_HOME=$tmpdir $mdee --dryrun --mode=light $test_md 2>&1`;
    is($?, 0, 'the default themes load with a file named hashed here');
    unlike($cwd_out, qr/CWD-THEME-RAN/, 'the file named hashed here is not run');
    my $cwd_path = `cd $cwd_dir && XDG_CONFIG_HOME=$tmpdir $mdee --dryrun --mode=light --theme=./hashed $test_md 2>&1`;
    like($cwd_path, qr/CWD-THEME-RAN/, 'it is run when given as ./hashed');

    # Test nonexistent theme produces error
    my $err = `XDG_CONFIG_HOME=$tmpdir $mdee --dryrun --mode=light --theme=nonexistent $test_md 2>&1`;
    isnt($?, 0, 'nonexistent theme fails');
    like($err, qr/theme not found/, 'nonexistent theme produces error');
};

# Test: share directory theme loading (warm theme)
subtest 'share theme warm' => sub {
    my $share = File::Spec->rel2abs('share/theme/warm.sh');
    plan skip_all => 'share/theme/warm.sh not found' unless -f $share;
    my $out = `$mdee -d --dryrun --mode=light --theme=warm $test_md 2>&1`;
    is($?, 0, 'warm theme loads successfully');
    like($out, qr/Coral/, 'warm theme uses Coral base color');
};

subtest 'share theme clean' => sub {
    plan skip_all => 'share/theme/clean.sh not found' unless -f 'share/theme/clean.sh';
    my $out = `$mdee -ddn --mode=light --theme=clean $test_md 2>&1`;
    is($?, 0, 'clean theme loads successfully');
    like($out, qr/diagram_source=0/, 'clean theme gives diagram_source=0');
    like($out, qr/omit=comment:front_matter/, q(clean theme leaves out comments and front matter));
    like($out, qr/image_source=0/, q(clean theme leaves out the line of an image shown));
    unlike(scalar `$mdee -ddn --mode=light $test_md 2>&1`, qr/diagram_source/, 'not given without the theme');
};

subtest 'share theme doubleline' => sub {
    plan skip_all => 'share/theme/doubleline.sh not found' unless -f 'share/theme/doubleline.sh';
    my @vars = qw(TERM_PROGRAM KITTY_WINDOW_ID ALACRITTY_WINDOW_ID KONSOLE_VERSION WT_SESSION VTE_VERSION);
    delete local @ENV{@vars};
    local $ENV{TERM} = 'xterm-256color';
    my $h4 = sub {
	my($opt, %env) = @_;
	local @ENV{keys %env} = values %env;
	scalar `$mdee -s cat $opt $test_md`;
    };
    my @good = (
	[ TERM_PROGRAM => 'iTerm.app' ], [ TERM_PROGRAM => 'ghostty' ],
	[ TERM_PROGRAM => 'vscode' ],    [ TERM_PROGRAM => 'WezTerm' ],
	[ KITTY_WINDOW_ID => 1 ],  [ ALACRITTY_WINDOW_ID => 1 ],
	[ KONSOLE_VERSION => 230000 ], [ WT_SESSION => 'x' ], [ VTE_VERSION => 5200 ],
    );
    my @bad = (
	[ TERM_PROGRAM => 'Apple_Terminal' ], [ TERM_PROGRAM => 'tmux' ],
	[ TERM_PROGRAM => 'unknown' ], [ VTE_VERSION => 5199 ],
    );
    like($h4->('', @$_), qr/4:2;1m#* ?Heading 4/, "double underline with @$_") for @good;
    unlike($h4->('', @$_), qr/4:2/, "no double underline with @$_") for @bad;
    unlike($h4->(''), qr/4:2/, 'no double underline without the variables');
    unlike($h4->('--no-theme', TERM_PROGRAM => 'iTerm.app'), qr/4:2/, 'no double underline without the theme');
    unlike($h4->('', TERM => $_, KITTY_WINDOW_ID => 1), qr/4:2/, "no double underline in TERM=$_") for qw(screen-256color tmux-256color);
};

subtest 'share themes markcell and markwrap' => sub {
    plan skip_all => 'share/theme/markcell.sh not found' unless -f 'share/theme/markcell.sh';
    my $md = File::Spec->rel2abs('t/table_wrap.md');
    my $item = decode_utf8(scalar `$mdee -s cat -w 40 --no-theme --theme=markcell $md`);
    is($?, 0, 'markcell theme loads successfully');
    like($item, qr/^ k1\s+\x{2502}\x{2023}the quick/m, 'markcell marks the first line of the cells in the wrapped column');
    like($item, qr/^ key\s+\x{2502} description/m, 'markcell leaves the header row alone');
    unlike($item, qr/\x{203A}/, 'markcell alone has no continuation mark');
    my $wrap = decode_utf8(scalar `$mdee -s cat -w 40 --no-theme --theme=markwrap $md`);
    is($?, 0, 'markwrap theme loads successfully');
    like($wrap, qr/\x{2502}\x{203A}\S/, 'markwrap marks continuation lines');
    unlike($wrap, qr/\x{2023}/, 'markwrap alone has no first-line mark');
    my $both = decode_utf8(scalar `$mdee -s cat -w 40 --theme=markwrap $md`);
    like($both, qr/\x{2502}\x{2023}the quick/m, 'default plus markwrap keeps the first-line mark');
    like($both, qr/\x{2502}\x{203A}\S/, 'default plus markwrap adds the continuation mark');
    my $none = decode_utf8(scalar `$mdee -s cat -w 40 --no-theme $md`);
    unlike($none, qr/\x{2023}|\x{203A}/, '--no-theme uses no mark');
};

subtest 'table wrap' => sub {
    my $md = File::Spec->rel2abs('t/table_wrap.md');
    my $strip = sub { local $_ = shift; s/\e\[[0-9;]*[mK]//g; s/\e\]8;;[^\e]*\e\\//g; $_ };
    my $tlines = sub { grep { /[\x{2502}\x{253C}]/ } map { $strip->($_) } split /\n/, decode_utf8(shift) };
    my @t = $tlines->(scalar `$mdee -s cat -w 40 $md`);
    ok(@t > 6, 'wide table is wrapped');
    ok(!(grep { ansi_width($_) > 40 } @t), 'table fits in --width');
    my @off = $tlines->(scalar `$mdee -s cat -w 40 --config table_width=0 $md`);
    ok((grep { ansi_width($_) > 40 } @off), '--config table_width=0 disables wrapping');
    my $cell = `$mdee -s cat -w 40 --config table_cell=0:10 $md`;
    isnt($cell, scalar `$mdee -s cat -w 40 $md`, '--config table_cell changes the layout');
    my $dry = `$mdee -ddn -s cat -w 40 $md 2>&1`;
    like($dry, qr/table_width=40/, 'table_width is passed to the md module');
};

# Test: parallel option (files side by side)
subtest q(parallel option) => sub {
    my $help = `$mdee --help 2>&1`;
    like($help, qr/--parallel/, q(--help shows --parallel option));

    my $short = `COLUMNS=200 $mdee -ddn -V $test_md $test_md 2>&1`;
    like($short, qr/debug: nup .*-V .*--pane=2/, q(-V is the short form of --parallel));
    my $catv = `COLUMNS=200 $mdee -ddn --cat-v $test_md 2>&1`;
    like($catv, qr/run_cat_v/, q(--cat-v still works without a short option));

    my $two = `COLUMNS=200 $mdee -ddn --parallel $test_md $test_md 2>&1`;
    like($two, qr/debug: nup .*-V .*--pane=2 .*--column-opts --pages .*--$/m, q(--parallel runs nup -V with one pane per file));
    like($two, qr/fold_width=92\b/, q(--parallel folds to the pane width));

    my $three = `COLUMNS=300 $mdee -ddn --parallel $test_md $test_md $test_md 2>&1`;
    like($three, qr/--pane=3/, q(three files give three panes));
    # as many panes as fit, the rest going on below, as nup does
    my $fit = `COLUMNS=200 $mdee -ddn --parallel $test_md $test_md $test_md 2>&1`;
    like($fit, qr/-V --pane=2 /, q(three files on 200 columns give two panes));
    like($three, qr/fold_width=92\b/, q(fold width follows the pane count));

    my $pane = `COLUMNS=200 $mdee -ddn --parallel -C1 $test_md $test_md 2>&1`;
    like($pane, qr/-V .*--pane=1 .*--column-opts --pages/, q(-C overrides the pane count));

    my $one = `COLUMNS=200 $mdee -ddn --parallel $test_md 2>&1`;
    unlike($one, qr/debug: nup .*-V/, q(--parallel with a single file is ignored));

    my $plain = `COLUMNS=200 $mdee -ddn $test_md $test_md 2>&1`;
    unlike($plain, qr/debug: nup .*-V/, q(without --parallel nup runs as before));
};

# Test: filename option (file name label from greple)
# Test: table style option
subtest q(table style option) => sub {
    my $help = `$mdee --help 2>&1`;
    like($help, qr/--table-style=/, q(--help shows --table-style option));
    like(`COLUMNS=200 $mdee -ddn --ts=3line $test_md 2>&1`, qr/debug: greple .*table_style=3line/, q(--ts is short for --table-style));

    my $default = `COLUMNS=200 $mdee -ddn $test_md 2>&1`;
    unlike($default, qr/table_style=/, q(no table_style parameter by default));

    for my $style (qw(3line simple)) {
	my $out = `COLUMNS=200 $mdee -ddn --table-style=$style $test_md 2>&1`;
	like($out, qr/debug: greple .*table_style=$style/, qq(--table-style=$style is passed to the md module));
    }
    for my $style (qw(lattice pipe)) {
	my $out = `COLUMNS=200 $mdee -ddn --table-style=$style $test_md 2>&1`;
	unlike($out, qr/table_style=/, qq(--table-style=$style is the default));
    }

    for my $style (qw(grid unknown)) {
	my $bad = `$mdee -n --table-style=$style $test_md 2>&1`;
	like($bad, qr/--table-style: lattice, 3line or simple expected/, qq(--table-style=$style is rejected));
    }
};

# Test: table keep option
subtest q(keep option) => sub {
    my $help = `$mdee --help 2>&1`;
    like($help, qr/--keep TYPE=WHAT/, q(--help shows --keep option));

    my $default = `COLUMNS=200 $mdee -ddn $test_md 2>&1`;
    unlike($default, qr/keep\.table=/, q(no keep.table parameter by default));
    my $head = `COLUMNS=200 $mdee -ddn --keep table=head $test_md 2>&1`;
    unlike($head, qr/keep\.table=/, q(--keep table=head is the default));

    for my $keep (qw(none row all)) {
	my $out = `COLUMNS=200 $mdee -ddn --keep table=$keep $test_md 2>&1`;
	like($out, qr/debug: greple .*keep\.table=$keep/, qq(--keep table=$keep is passed to the md module));
    }

    # only when tables are kept intact
    my $nonup = `COLUMNS=200 $mdee -ddn --no-nup --keep table=all $test_md 2>&1`;
    unlike($nonup, qr/keep\.table=/, q(--keep is not passed without nup));
    my $commas = `COLUMNS=200 $mdee -ddn --keep table=row,table=all $test_md 2>&1`;
    like($commas, qr/keep\.table=all/, q(--keep takes settings joined by commas, the last one wins));

    my $greple = sub { (`COLUMNS=200 $mdee -ddn @_ $test_md 2>&1` =~ /^(debug: greple .*)/m)[0] };
    like($greple->(), qr/keep\.heading-with=1\b/, q(a heading is kept with a line by default));
    like($greple->('--keep heading-with=5'), qr/keep\.heading-with=5\b/, q(--keep heading-with=5));
    like($greple->('--no-table --no-fold'), qr/keep\.heading-with=1\b/, q(keep.heading-with without tables and folding));
    unlike($greple->('--keep heading-with=0'), qr/keep\.heading-with/, q(--keep heading-with=0: not passed));
    unlike($greple->('--no-nup'), qr/keep\.heading-with/, q(keep.heading-with is not passed without nup));
    unlike($greple->('--cat-v'), qr/keep\.heading-with/, q(keep.heading-with is not passed with --cat-v));
    like(scalar `$mdee -n --keep heading-with=x $test_md 2>&1`, qr/--keep: heading-with=N, a number of lines, expected/,
	 q(--keep heading-with=x is rejected));

    for my $keep (qw(header unknown)) {
	my $bad = `$mdee -n --keep table=$keep $test_md 2>&1`;
	like($bad, qr/--keep: table=none, row, head or all expected/, qq(--keep table=$keep is rejected));
    }
    my $type = `$mdee -n --keep code=all $test_md 2>&1`;
    like($type, qr/--keep: unknown type .code./, q(an unknown type is rejected));

    # default[keep] of config.sh, which the option overrides
    my $tmp = tempdir(CLEANUP => 1);
    mkdir "$tmp/mdee";
    open my $fh, q(>), "$tmp/mdee/config.sh" or die;
    print $fh "default[keep]=table=all\n";
    close $fh;
    my $config = `XDG_CONFIG_HOME=$tmp COLUMNS=200 $mdee -ddn $test_md 2>&1`;
    like($config, qr/debug: greple .*keep\.table=all/, q(default[keep] sets the default));
    my $option = `XDG_CONFIG_HOME=$tmp COLUMNS=200 $mdee -ddn --keep table=head $test_md 2>&1`;
    unlike($option, qr/keep\.table=/, q(--keep overrides default[keep]));
};

subtest q(widen theme) => sub {
    my $out = `COLUMNS=200 $mdee -n -t widen $test_md 2>&1`;
    like($out, qr/--begin '&widen\(chars=2460-24FF:1F5D1\)' --/, q(gives the function and the characters to the md module));

    my $tmp = tempdir(CLEANUP => 1);
    mkdir "$tmp/mdee";
    open my $fh, q(>), "$tmp/mdee/config.sh" or die;
    print $fh "widen_chars+=(3248-324F)\n";
    close $fh;
    $out = `XDG_CONFIG_HOME=$tmp COLUMNS=200 $mdee -n -t widen $test_md 2>&1`;
    like($out, qr/chars=3248-324F:2460-24FF:1F5D1\)/, q(widen_chars of config.sh is added));
};

subtest q(pass_md in config.sh) => sub {
    my $tmp = tempdir(CLEANUP => 1);
    mkdir "$tmp/mdee";
    open my $fh, q(>), "$tmp/mdee/config.sh" or die;
    print $fh "pass_md+=(--begin 'sub{ s/a/b/ }')\nmd_config+=(tick_open=x)\n";
    close $fh;
    my $out = `XDG_CONFIG_HOME=$tmp COLUMNS=200 $mdee -n $test_md 2>&1`;
    is(() = $out =~ /--begin 'sub\{ s\/a\/b/g, 1, q(pass_md of config.sh is given once));
    is(() = $out =~ /tick_open=x/g, 1, q(md_config of config.sh is given once));
};

subtest q(theme name with a path) => sub {
    my $tmp = tempdir(CLEANUP => 1);
    mkdir "$tmp/mdee";
    mkdir "$tmp/mdee/theme";
    open my $fh, q(>), "$tmp/evil.sh" or die;
    print $fh "touch $tmp/run\n";
    close $fh;
    open $fh, q(>), "$tmp/mdee/theme/good.sh" or die;
    print $fh "touch $tmp/good\n";
    close $fh;
    my $out = `XDG_CONFIG_HOME=$tmp $mdee -n -t ../../evil $test_md 2>&1`;
    isnt($?, 0, q(a name with a slash is an error));
    like($out, qr/theme not found/, q(as a theme not found));
    ok(!-e "$tmp/run", q(the file does not run));
    `XDG_CONFIG_HOME=$tmp $mdee -n -t good $test_md 2>&1`;
    is($?, 0, q(a theme in the directory is fine));
    ok(-e "$tmp/good", q(and runs));
};

subtest q(filename option) => sub {
    my $help = `$mdee --help 2>&1`;
    like($help, qr/--\[no-\]filename/, q(--help shows --filename option));

    my $default = `COLUMNS=200 $mdee -ddn -V $test_md $test_md 2>&1`;
    unlike($default, qr/debug: greple .* -h /, q(file names are shown by default));

    my $none = `COLUMNS=200 $mdee -ddn -V --no-filename $test_md $test_md 2>&1`;
    like($none, qr/debug: greple .* -h /, q(--no-filename passes -h to greple));
};

# Test: nup does not highlight the output of mdee
subtest q(no highlight by nup) => sub {
    my $out = `COLUMNS=200 $mdee -ddn $test_md 2>&1`;
    like($out, qr/^pass_nup: '--no-highlight'$/m, q(--no-highlight is passed to nup));
};

# Test: run-in and run-out
subtest q(runin and runout options) => sub {
    my $help = `$mdee --help 2>&1`;
    like($help, qr/--runlen/, q(--help shows --runlen option));

    my $default = `COLUMNS=200 $mdee -ddn $test_md 2>&1`;
    like($default, qr/debug: nup .*--runin=4 --runout=4/, q(nup gets run-in 4 by default));
    like($default, qr/fold_width=92\b/, q(default fold width leaves run-in 4));
    like($default, qr/fold_runin=4,fold_runout=4\b/, q(the md module gets run-in 4 by default));

    my $two = `COLUMNS=200 $mdee -ddn --runlen=2 $test_md 2>&1`;
    like($two, qr/debug: nup .*--runin=2 --runout=2/, q(--runlen sets run-in and run-out));
    like($two, qr/fold_width=94\b/, q(fold width follows the run-in));
    like($two, qr/fold_runin=2,fold_runout=2\b/, q(the md module gets the same run-in));

    my $mix = `COLUMNS=200 $mdee -ddn --runlen=4 --runout=1 $test_md 2>&1`;
    like($mix, qr/debug: nup .*--runin=4 --runout=1/, q(a later --runout overrides --runlen));

    like($default, qr/debug: nup .*--boundary=word/, q(nup gets --boundary=word by default));
    my $none = `COLUMNS=200 $mdee -ddn --boundary=none $test_md 2>&1`;
    like($none, qr/debug: nup .*--boundary=none/, q(--boundary=none is passed to nup));
    like($default, qr/fold_boundary=word\b/, q(the md module gets --boundary=word by default));
    like($none, qr/fold_boundary=none\b/, q(--boundary=none is passed to the md module too));
    my $bad = `$mdee -n --boundary=foo $test_md 2>&1`;
    like($bad, qr/--boundary: word, space or none expected/, q(--boundary rejects other values));

    my $later = `COLUMNS=200 $mdee -ddn --runout=1 --runlen=4 $test_md 2>&1`;
    like($later, qr/debug: nup .*--runin=4 --runout=4/, q(--runlen overrides earlier --runout));
};

subtest q(image option) => sub {
    my $out = `$mdee -n --image=png,svg $test_md 2>&1`;
    isnt($? >> 8, 0, q(--image with an unknown type fails));
    like($out, qr/svg/, q(the error names the type));
    for my $opt ('--image', '--image=png', '--image=png,jpeg,gif', '--no-image') {
	$out = `$mdee -n $opt $test_md 2>&1`;
	is($? >> 8, 0, qq($opt is accepted));
    }
    $out = `$mdee --help 2>&1`;
    like($out, qr/--\[no-\]image\[=/, q(--help shows the types of --image));

    # shown to a pipe, which may go to a pager; not to a file, where
    # the rows would stay without the image
    local $ENV{TERM_PROGRAM} = 'ghostty';
    $out = `$mdee -n --no-pager $test_md 2>&1`;
    like($out, qr/image_types=png:jpeg:gif:mermaid/, q(images are shown to a pipe));
    my $file = "$empty_config/out";
    system "$mdee -n --no-pager $test_md > $file 2>&1";
    $out = do { open my $fh, '<', $file or die; local $/; <$fh> };
    unlike($out, qr/image_types=/, q(images are not shown to a file));

    # In Ghostty, kitty and iTerm2 (3.7.10 or later), which keep the
    # images for each screen, the images are sent again by less after it
    # switches to the alternate screen, in LESS_TERMCAP_ti; not without
    # images.
    # A stub of less tells LESS and the string.  Text::ANSI::Image 0.03
    # writes the sequences (resend).
    my $less = "$empty_config/less";
    open my $fh, '>', $less or die;
    print $fh qq(#!/bin/sh\n[ "\$1" = --version ] && { echo "less 700"; exit; }\n),
	qq(cat >/dev/null; echo "LESS=[\$LESS]"; printf 'ti=[%s]\\n' "\$LESS_TERMCAP_ti" | tr '\\033' '~'\n);
    close $fh;
    chmod 0755, $less;
    my $md = "$empty_config/img.md";
    symlink File::Spec->rel2abs('images'), "$empty_config/images" or die;
    open $fh, '>', $md or die;
    print $fh "![logo](images/3-column.png)\n";
    close $fh;
    my $pager = sub {
	my $env = shift;
	`env COLUMNS=80 $env LESS=-R PAGER=$less $mdee -p --config image_term=80x24:16x34,image_tty=/dev/null,image_width=100% @_ $md 2>&1`;
    };
    for my $t ('TERM_PROGRAM=ghostty', 'TERM=xterm-kitty',
	       'TERM_PROGRAM=iTerm.app TERM_PROGRAM_VERSION=3.7.10') {
	my $out = $pager->($t);
	like($out, qr/^LESS=\[-R\]$/m, qq(no -X: $t));
      SKIP: {
	    require Text::ANSI::Image;
	    Text::ANSI::Image->VERSION >= 0.03 or skip 'Text::ANSI::Image 0.03', 1;
	    like($out, qr/^ti=\[~\[\?1049h~_Ga=T,U=1,i=\d+,f=100,t=f,/m, qq(sent again by less: $t));
	}
    }
    like($pager->('TERM_PROGRAM=ghostty', '--no-image'), qr/^ti=\[\]$/m, q(not sent again without images));

    # --image-inline: the images are in the text, which less passes on
    # with LESSANSIOSCCHARS ("_*", less 715), in place of being sent
    # again in LESS_TERMCAP_ti; with an older less, as before
    for my $how (qw(file data rows)) {
	is(system("$mdee -n --image-inline=$how $md >/dev/null 2>&1") >> 8, 0, qq(--image-inline=$how is accepted));
    }
    $out = `$mdee -n --image-inline=other $md 2>&1`;
    isnt($? >> 8, 0, q(--image-inline with another fails));
    like($out, qr/--image-inline: file, data, rows or none/, q(the error tells them));
    mkdir "$empty_config/715";
    my $less715 = "$empty_config/715/less";
    open $fh, '>', $less715 or die;
    print $fh qq(#!/bin/sh\n[ "\$1" = --version ] && { echo "less 715"; exit; }\n),
	qq(grep -c "\$(printf '\\033')_Ga=T,U=1,i=[0-9]*,f=100,t=f," | sed 's/^/apc=/'\n),
	qq(echo "allow=[\$LESSANSIOSCALLOW]"\n),
	qq(echo "osc=[\$LESSANSIOSCCHARS]"; printf 'ti=[%s]\\n' "\$LESS_TERMCAP_ti" | tr '\\033' '~'\n);
    close $fh;
    chmod 0755, $less715;
    my $inline = sub {
	my $env = shift;
	`env COLUMNS=80 TERM_PROGRAM=ghostty LESS=-R $env PAGER=$less715 $mdee -p --config image_term=80x24:16x34,image_tty=/dev/null @_ $md 2>&1`;
    };
    $out = $inline->('', '--image-inline=file');
    like($out, qr/^osc=\[\]_\*\]$/m, q(--image-inline: less passes the APC on));
    like($out, qr/^ti=\[\]$/m, q(--image-inline: not sent again by less));
    # less takes an APC for an OSC of no number, 0, which it passes
    # on only when LESSANSIOSCALLOW has it
    like($out, qr/^allow=\[8,0\]$/m, q(--image-inline: less passes an OSC of no number on));
    like($inline->(q(LESSANSIOSCALLOW=52), q(--image-inline=file)), qr/^allow=\[52,0\]$/m,
	 q(--image-inline: after LESSANSIOSCALLOW of the user));
  SKIP: {
	require Text::ANSI::Image::kitty;
	Text::ANSI::Image::kitty->can('render_rows') or skip 'Text::ANSI::Image with inline', 1;
	like($out, qr/^apc=1$/m, q(--image-inline=file: the path in the text));
    }
    like($inline->('LESSANSIOSCCHARS=]P', '--image-inline=file'), qr/^osc=\[\]P_\*\]$/m,
	 q(--image-inline: after LESSANSIOSCCHARS of the user));
    like($inline->('', '--image-inline=file', '--no-image'), qr/^osc=\[\]$/m, q(--image-inline: nothing without images));
    # an older less does not pass them on: the images are sent as
    # they are without it, and again in LESS_TERMCAP_ti
    $out = `env COLUMNS=80 TERM_PROGRAM=ghostty LESS=-R PAGER=$less $mdee -n -p --image-inline=file $md 2>&1`;
    unlike($out, qr/image_inline=/, q(--image-inline: not with less 700));
    $out = $pager->('TERM_PROGRAM=ghostty', '--image-inline=file');
    like($out, qr/^LESS=\[-R\]$/m, q(--image-inline: no -r for less 700));
    unlike($out, qr/^ti=\[\]$/m, q(--image-inline: sent again with less 700));
    like(`$mdee -n --image-inline=none $md 2>&1`, qr/^greple /m, q(--image-inline=none is accepted));

    # The terminal tells its name, and whether it takes the images and
    # reads the files (MDEE_PROBE in place of asking it): its name is
    # believed before the environment, and with less 715 the images
    # are in the text, by their files or their data
    my $probe = sub {
	my($probe, $env, @opt) = @_;
	`env -u TERM_PROGRAM -u TERM_PROGRAM_VERSION -u HERDR_ENV TERM=xterm-256color COLUMNS=80 LESS=-R $env MDEE_PROBE='$probe' $mdee -n -p --config image_term=80x24:16x34,image_tty=/dev/null @opt $md 2>&1`;
    };
    my $l715 = "PAGER=$less715";
    like($probe->('iTerm2:3.7.10:1:1', $l715), qr/image_inline=file/, q(probe: by the files, read by the terminal));
    like($probe->('iTerm2:3.7.10:1:0', $l715), qr/image_inline=data/, q(probe: by the data, on another machine));
    like($probe->('ghostty:1.2.3:1:1', $l715), qr/image_inline=file/, q(probe: Ghostty));
    like($probe->('kitty:0.39.1:1:0', $l715), qr/image_inline=data/, q(probe: kitty));
    like($probe->('iTerm2:3.7.10:1:1', $l715, '--image-inline=rows'), qr/image_inline=rows/, q(probe: --image-inline given));
    $out = $probe->('iTerm2:3.7.10:1:1', $l715, '--image-inline=none');
    like($out, qr/image_types=/, q(probe: none, images shown));
    unlike($out, qr/image_inline=/, q(probe: none, not in the text));
    $out = $probe->('iTerm2:3.7.10:1:1', "PAGER=$less");
    like($out, qr/image_types=/, q(probe: less 700, images shown));
    unlike($out, qr/image_inline=/, q(probe: less 700, not in the text));
    unlike($probe->('iTerm2:3.7.2:1:1', $l715), qr/image_types=/, q(probe: iTerm2 before 3.7.3));
    unlike($probe->('ghostty:1.2.3:0:0', "TERM_PROGRAM=ghostty $l715"), qr/image_types=/,
	   q(probe: no images when the terminal does not take them));
    unlike($probe->('WezTerm:20240203:1:1', $l715), qr/image_types=/, q(probe: another terminal));
    # no name: the environment decides, and the terminal still tells
    # whether it takes the images
    $out = $probe->('::1:0', "TERM_PROGRAM=ghostty $l715");
    like($out, qr/image_inline=data/, q(probe: no name, Ghostty by the environment));
    $out = $probe->('::0:0', "TERM_PROGRAM=ghostty $l715");
    like($out, qr/image_types=/, q(probe: no name nor images, Ghostty by the environment));
    unlike($out, qr/image_inline=/, q(probe: no name nor images, not in the text));
    unlike($probe->('::1:1', $l715), qr/image_types=/, q(probe: no name, no terminal by the environment));
    # herdr does not tell its name, and takes the images with
    # kitty_graphics of its configuration
    like($probe->('::1:1', "HERDR_ENV=1 $l715"), qr/image_inline=data/, q(probe: herdr which takes the images));
    like($probe->('kitty:0.39.1:1:1', "HERDR_ENV=1 $l715"), qr/image_inline=data/, q(probe: herdr by the data, which drops a large file));
    unlike($probe->('::0:0', "HERDR_ENV=1 $l715"), qr/image_types=/, q(probe: herdr without kitty_graphics));
    # not asked in a terminal of another program, as tmux, nor in one
    # which does not know the sequences: as when it does not answer
    for my $env ('TMUX=/tmp/tmux-1/default,1,0', 'STY=1.pts-0.host', 'INSIDE_EMACS=29.1,comint',
		  'TERM=linux', 'TERM=dumb') {
	unlike($probe->('iTerm2:3.7.10:1:1', "$env $l715"), qr/image_types=/, "probe: not asked with $env");
    }
};

# Test: output width option (-w) and --fold-width
subtest q(refill option) => sub {
    my $out = `COLUMNS=200 $mdee -n --refill $test_md 2>&1`;
    like($out, qr/^greple .*refill=1/m, q(--refill passes refill=1 to the md module));
    $out = `COLUMNS=200 $mdee -n -r $test_md 2>&1`;
    like($out, qr/^greple .*refill=1/m, q(-r turns refill on by default));
    $out = `COLUMNS=200 $mdee -n -rr $test_md 2>&1`;
    unlike($out, qr/refill=/, q(-r twice gives the default back));
    $out = `COLUMNS=200 $mdee -n $test_md 2>&1`;
    unlike($out, qr/refill=/, q(refill is off by default));
    $out = `$mdee --help 2>&1`;
    like($out, qr/\[no-\]refill/, q(--help shows --refill option));

    # no parser works: a pandoc that always fails on PATH, and a
    # CommonMark.pm and a Markdown/Perl.pm that die ahead in PERL5LIB;
    # --refill stops before running anything
    my $bin = tempdir(CLEANUP => 1);
    open my $fh, q(>), "$bin/pandoc" or die;
    print $fh "#!/bin/sh\nexit 1\n";
    close $fh;
    chmod 0755, "$bin/pandoc";
    open $fh, q(>), "$bin/CommonMark.pm" or die;
    print $fh "die q(not here);\n";
    close $fh;
    mkdir "$bin/Markdown";
    open $fh, q(>), "$bin/Markdown/Perl.pm" or die;
    print $fh "die q(not here);\n";
    close $fh;
    my $lib = join ':', $bin, grep { defined and length } $ENV{PERL5LIB};
    $out = `PATH=$bin:$ENV{PATH} PERL5LIB=$lib COLUMNS=200 $mdee -n --refill $test_md 2>&1`;
    isnt($? >> 8, 0, q(--refill fails without a parser));
    like($out, qr/requires .*pandoc/, q(the error names the parsers));
    unlike($out, qr/^greple/m, q(the pipeline is not shown));

    # default[refill] in config.sh
    my $tmpdir = tempdir(CLEANUP => 1);
    mkdir "$tmpdir/mdee";
    open $fh, q(>), "$tmpdir/mdee/config.sh" or die;
    print $fh "default[refill]=1\n";
    close $fh;
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n $test_md 2>&1`;
    like($out, qr/^greple .*refill=1/m, q(default[refill]=1 turns refill on));
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n --no-refill $test_md 2>&1`;
    unlike($out, qr/refill=/, q(--no-refill overrides default[refill]));
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n -r $test_md 2>&1`;
    unlike($out, qr/refill=/, q(-r turns default[refill]=1 off));

    # --refill, --no-refill and -r in any order: the last of --refill
    # and --no-refill takes effect, and -r, the reverse of the default,
    # only when neither is given
    for my $default (0, 1) {
	my %env = (XDG_CONFIG_HOME => $default ? $tmpdir : tempdir(CLEANUP => 1));
	for my $seq ('--refill -r', '-r --refill', '--no-refill -r', '-r --no-refill',
		     '--refill -r --refill', '--no-refill -r -r', '-r -r', '-r -r -r',
		     '-r --refill -r --no-refill -r', '--refill --no-refill -r') {
	    my($given) = reverse grep { /^--/ } split ' ', $seq;
	    my $on = $given ? $given eq '--refill' : (() = $seq =~ /(?<!-)-r\b/g) % 2 ? !$default : $default;
	    $out = `XDG_CONFIG_HOME=$env{XDG_CONFIG_HOME} COLUMNS=200 $mdee -n $seq $test_md 2>&1`;
	    my $name = "default $default, $seq: " . ($on ? 'on' : 'off');
	    $on ? like($out, qr/^greple .*refill=1/m, $name) : unlike($out, qr/refill=/, $name);
	}
    }
    open $fh, q(>), "$tmpdir/mdee/config.sh" or die;
    # a flag of getoptlong: empty is off, as --no-refill makes it
    print $fh "default[refill]=\n";
    close $fh;
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n $test_md 2>&1`;
    unlike($out, qr/refill=/, q(default[refill]= leaves refill off));
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n -r $test_md 2>&1`;
    like($out, qr/^greple .*refill=1/m, q(-r turns default[refill]= on));

    # fatchap adds lines, which puts the folding of refill off, so it
    # turns off the default but not the option
    open $fh, q(>), "$tmpdir/mdee/config.sh" or die;
    print $fh "default[refill]=1\n";
    close $fh;
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n -t fatchap $test_md 2>&1`;
    unlike($out, qr/refill=/, q(fatchap turns off default[refill]));
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n -t fatchap -r $test_md 2>&1`;
    like($out, qr/^greple .*refill=1/m, q(-r turns refill on with fatchap, which turns the default off));
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n -t fatchap --no-refill $test_md 2>&1`;
    unlike($out, qr/refill=/, q(--no-refill works with fatchap));
    $out = `XDG_CONFIG_HOME=$tmpdir COLUMNS=200 $mdee -n -t warm $test_md 2>&1`;
    like($out, qr/^greple .*refill=1/m, q(other themes leave default[refill]));
};

subtest q(pane option with rows) => sub {
    my $run = sub { my $opt = shift; scalar `COLUMNS=200 $mdee -ddn $opt $test_md 2>&1` };

    my $cr = $run->('-C2,2');
    like($cr, qr/debug: nup .*--pane=2,2/, q(-C2,2 gives nup the columns and the rows));
    like($cr, qr/fold_width=92\b/, q(-C2,2 folds for two columns));

    like($run->('-C3'), qr/debug: nup .*--pane=3(?: |$)/m, q(-C3 is the columns alone));
    like($run->('-C2,2 -w 180'), qr/debug: nup .*--pane=2,2 -w 180 /,
         q(the rows are kept with -w));
    like($run->('-C2,3 -R1'), qr/debug: nup .*-R 1 .*--pane=2,3/,
         q(-R is given to nup with -C C,R));

    for my $bad (q(2x2), q(a), q(,2), q(2,)) {
        like($run->("-C$bad"), qr/\Q$bad\E: invalid argument/, qq(-C$bad is an error));
    }
};

subtest q(-1 .. -9 as -C1 .. -C9) => sub {
    my $run = sub { my $opt = shift; scalar `COLUMNS=200 $mdee -ddn $opt $test_md 2>&1` };

    my $two = $run->(q(-2));
    like($two, qr/debug: nup .*--pane=2(?: |$)/m, q(-2 gives nup two columns));
    like($two, qr/fold_width=92\b/, q(-2 folds for two columns, as -C2));
    like($run->(q(-3)), qr/debug: nup .*--pane=3(?: |$)/m, q(-3 is -C3));
    like($run->(q(-2 -C3)), qr/debug: nup .*--pane=3(?: |$)/m, q(the last one counts: -2 -C3));
    like($run->(q(-C3 -2)), qr/debug: nup .*--pane=2(?: |$)/m, q(the last one counts: -C3 -2));
    unlike($run->(q(--no-pane2)), qr/--pane=/, q(--no-pane2 gives nothing));
};

subtest q(output width option) => sub {
    my $help = `$mdee --help 2>&1`;
    like($help, qr/--fold-width/, q(--help shows --fold-width option));

    my $two = `COLUMNS=300 $mdee -ddn -w 180 $test_md 2>&1`;
    like($two, qr/debug: nup .*--pane=2 -w 180 /, q(-w gives nup the pane count and the width));
    like($two, qr/fold_width=82\b/, q(fold width is derived from -w and the pane count));
    like($two, qr/table_width=86\b/, q(table width is the fold width and the run-in width));
    like($two, qr/image_room=4\b/, q(images are centered over the run-in width too));

    my $one = `COLUMNS=300 $mdee -ddn -w 100 $test_md 2>&1`;
    like($one, qr/debug: nup .*--pane=1 -w 100 --column-opts --pages .*--$/m, q(single column passes -w and --pages));
    like($one, qr/fold_width=96\b/, q(single column fold width is -w minus the run-in, without the border));

    my $par = `COLUMNS=300 $mdee -ddn -V -w 180 $test_md $test_md 2>&1`;
    like($par, qr/debug: nup .*-V --pane=2 -w 180 --column-opts --pages .*--$/m, q(--parallel passes -w));
    like($par, qr/fold_width=82\b/, q(--parallel fold width follows -w));
    like(`COLUMNS=300 $mdee -ddn -V -w 140 $test_md $test_md 2>&1`, qr/-V --pane=1 /,
         q(--parallel with -w 140 gives one pane));

    my $cat = `COLUMNS=300 $mdee -ddn -s cat -w 40 $test_md 2>&1`;
    like($cat, qr/fold_width=40\b/, q(without nup -w is the fold width));
    unlike($cat, qr/image_room=/, q(no room for images when -w is the fold width));

    my $fold = `COLUMNS=300 $mdee -ddn -w 180 --fold-width=60 $test_md 2>&1`;
    like($fold, qr/fold_width=60\b/, q(--fold-width overrides the derived fold width));
    like($fold, qr/table_width=60\b/, q(--fold-width also sets the table width));
    unlike($fold, qr/image_room=/, q(no room for images with --fold-width));
    like($fold, qr/debug: nup .* -w 180 /, q(--fold-width keeps the output width));

    my $plain = `COLUMNS=300 $mdee -ddn $test_md 2>&1`;
    unlike($plain, qr/debug: nup .*-w /, q(without -w nup gets no width));
    like($plain, qr/fold_width=92\b/, q(without -w the fold width comes from the terminal));
};

subtest q(tables kept intact) => sub {
    my $nup = `COLUMNS=300 $mdee -ddn -w 180 $test_md 2>&1`;
    like($nup, qr/intact=table\b/, q(with nup the md module joins the rows of tables));
    like($nup, qr/debug: nup .* -w 180 --column-opts --intact --$/m, q(with nup ansicolumn gets --intact));
    my $plain = `COLUMNS=300 $mdee -ddn $test_md 2>&1`;
    like($plain, qr/debug: nup .* --column-opts --intact --$/m, q(--intact is given by --column-opts when there is no other option));

    for my $opt (q(-s cat), q(--cat-v), q(--no-fold), q(--no-table)) {
        my $out = `COLUMNS=300 $mdee -ddn -w 180 $opt $test_md 2>&1`;
        unlike($out, qr/intact=table/, qq($opt: tables are not joined));
        unlike($out, qr/--intact/, qq($opt: no --intact));
    }
    my $catv = `COLUMNS=300 $mdee -ddn -w 180 --cat-v $test_md 2>&1`;
    like($catv, qr/table_width=82\b/, q(without --intact the table width is the fold width));
    my $fw = `COLUMNS=300 $mdee -ddn -w 180 --fold-width=60 $test_md 2>&1`;
    like($fw, qr/table_width=60\b/, q(a fold width given is the table width, with --intact too));
};

# Test: a single pane, which goes to the pager without pages, has no
# border, unless --bs is given, and the text is as wide as the screen
# but the run-in
subtest q(border of one pane) => sub {
    my $one = `COLUMNS=100 $mdee -n $test_md 2>&1`;
    like($one, qr/^ *\| nup .*--no-paginate .*--bs none /m, q(one pane: --bs none));
    like($one, qr/fold_width=96\b/, q(one pane: the fold width is the screen but the run-in));
    like($one, qr/table_width=100\b/, q(one pane: the table width is the screen));
    my $given = `COLUMNS=100 $mdee -n --bs round-box $test_md 2>&1`;
    like($given, qr/^ *\| nup .*--bs round-box /m, q(one pane: --bs given));
    unlike($given, qr/--bs none/, q(one pane: no none with --bs given));
    like($given, qr/fold_width=92\b/, q(one pane with --bs: the border is left out of the width));
    my $two = `COLUMNS=200 $mdee -n $test_md 2>&1`;
    unlike($two, qr/--bs none/, q(two panes: the border of nup));
    my $forced = `COLUMNS=100 $mdee -n --nup $test_md 2>&1`;
    unlike($forced, qr/--bs none/, q(one pane with --nup: the border of nup));
    like($forced, qr/fold_width=92\b/, q(one pane with --nup: the border is left out of the width));
};

# Test: --lateral (-L) gives nup --lateral
subtest q(lateral option) => sub {
    my $help = `$mdee --help 2>&1`;
    like($help, qr/--\[no-\]lateral/, q(--help shows --lateral option));

    my $short = `COLUMNS=300 $mdee -ddn -L $test_md 2>&1`;
    like($short, qr/debug: nup .*--lateral/, q(-L gives nup --lateral));
    my $long = `COLUMNS=300 $mdee -ddn --lateral $test_md 2>&1`;
    like($long, qr/debug: nup .*--lateral/, q(--lateral gives nup --lateral));
    my $plain = `COLUMNS=300 $mdee -ddn $test_md 2>&1`;
    unlike($plain, qr/--lateral/, q(without it nup gets no --lateral));

    # a single pane has nothing to put on the right, and goes to the
    # pager as without -L, unless --nup is given
    my $one = `COLUMNS=100 $mdee -ddn -L $test_md 2>&1`;
    unlike($one, qr/--lateral/, q(-L with one pane gives nup no --lateral));
    like($one, qr/--no-paginate/, q(-L with one pane goes to the pager));
    my $forced = `COLUMNS=100 $mdee -ddn -L --nup $test_md 2>&1`;
    like($forced, qr/debug: nup .*--lateral/, q(-L --nup with one pane gives nup --lateral));
    unlike($forced, qr/--no-paginate/, q(-L --nup with one pane does not go to the pager directly));

    # with --parallel, the screen shows as many files as fit, and the
    # rest go on to the right; not more panes than files
    my $pane = sub { `COLUMNS=$_[0] $mdee -ddn $_[1] 2>&1` =~ /debug: nup .* -V --pane=(\d+) / ? $1 : '' };
    my @five = ($test_md) x 5;
    is($pane->(200, "-LV @five"), 2, q(-LV with five files shows the panes that fit));
    is($pane->(300, "-LV $test_md $test_md"), 2, q(-LV shows no more panes than files));
    is($pane->(200, "-LV -C3 @five"), 3, q(-LV with -C3 shows three));
    is($pane->(200, "-V @five"), 2, q(-V without -L shows as many, the rest below));

    my $width = `COLUMNS=300 $mdee -ddn -L -w 180 $test_md 2>&1`;
    like($width, qr/--lateral cannot be used with --width/, q(-L with -w is an error));

    my $tmpdir = File::Temp->newdir;
    my $config_dir = "$tmpdir/mdee";
    mkdir $config_dir or die;
    my $config = sub {
        open my $fh, '>', "$config_dir/config.sh" or die;
        print $fh @_;
        close $fh;
    };
    my $run = sub { `COLUMNS=300 XDG_CONFIG_HOME=$tmpdir $mdee -ddn --mode=light $_[0] 2>&1` };

    $config->("default[lateral]=1\n");
    like($run->($test_md), qr/debug: nup .*--lateral/, q(default[lateral]=1 gives nup --lateral));
    unlike($run->("--no-lateral $test_md"), qr/--lateral/, q(--no-lateral overrides default[lateral]));
    unlike($run->("-w 180 $test_md"), qr/--lateral/, q(default[lateral] is left out with -w));
    unlike($run->("-C2,2 $test_md"), qr/--lateral/, q(default[lateral] is left out with rows));
    like($run->("-V $test_md $test_md"), qr/debug: nup .*--lateral/, q(default[lateral] is used with --parallel));
    unlike(`COLUMNS=100 XDG_CONFIG_HOME=$tmpdir $mdee -ddn --mode=light $test_md 2>&1`, qr/--lateral/,
           q(default[lateral] is left out with one pane));

    $config->("default[lateral]=1\ndefault[width]=180\n");
    my $both = $run->($test_md);
    like($both, qr/debug: nup .*--lateral/, q(default[lateral] wins over default[width]));
    unlike($both, qr/debug: nup .*-w 180/, q(default[width] is not used with --lateral));
};

# Test: output device (-T) and output file (-o)
subtest 'device and output' => sub {
    plan skip_all => 'ansi2pdf 0.1.3 is not available'
        unless (`ansi2pdf --geometry -p a4p 2>/dev/null` // '') =~ /^\d+ \d+$/;
    plan skip_all => 'nup 2.04 is not available'
        unless (`NUP_OPTS= nup -T a4p --geometry 2>/dev/null </dev/null` // '') =~ /^device=pdf /;
    my $geom = sub {
        my($cols) = `ansi2pdf -C1 --no-border -L @_ --geometry` =~ /^(\d+) /;
        $cols;
    };
    my $fold = sub { my($cols, $panes) = @_; my $w = int($cols / $panes) - 4 - 4; qr/fold_width=$w\b/ };
    my $run = sub { my $opt = shift; `COLUMNS=100 TERM_LUMINANCE=10 $mdee -d --dryrun $opt $test_md 2>&1` };

    # the paper takes the place of the terminal
    my $a4 = $run->('-T a4');
    my $w = $geom->('-p a4');
    cmp_ok($w, '>', 170, 'A4 in landscape has room for two panes');
    like($a4, qr/\| nup .*-T a4\b/, '-T is given to nup');
    like($a4, $fold->($w, 2), '-T a4: the fold width comes from the paper');
    like($a4, qr/mode=light/, '-T a4: light mode on paper');
    unlike($a4, qr/less/, '-T a4: no pager');
    like($run->('-T a4 --mode=dark'), qr/mode=dark/, '--mode is kept');

    # images on paper: ansi2pdf draws them, told of their files by the
    # rows; nothing goes to the terminal, which is not asked either
    my($lines) = `ansi2pdf -C1 --no-border -L -p a4 --geometry` =~ /^\d+ (\d+)/;
    like($a4, qr/image_types=png:jpeg:gif:mermaid,image_osc=1,image_tty=\/dev\/null,image_term=${w}x${lines}:10x24\b/,
         '-T a4: images for ansi2pdf');
    unlike($run->('-T a4 --no-image'), qr/image_(?!room)/, '-T a4 --no-image: no images');

    # one pane goes through nup as well
    my $a4p = $run->('-T a4p');
    my $wp = $geom->('-p a4p');
    cmp_ok($wp, '<', 170, 'A4 in portrait has room for one pane');
    like($a4p, qr/\| nup .*-T a4p\b/, '-T a4p is given to nup');
    like($a4p, $fold->($wp, 1), '-T a4p: the fold width comes from the paper');
    unlike($a4p, qr/--no-paginate|less/, '-T a4p: nup prints the single pane');

    # -o, and PDF by the name
    my $o = $run->('-o out.pdf');
    like($o, qr/\| nup .*-o out\.pdf\b/, '-o is given to nup');
    like($o, $fold->($geom->(), 2), '-o out.pdf: the default paper');
    like($o, qr/mode=light/, '-o out.pdf: light mode');

    # lines of a page and columns
    my $w80 = $geom->('-p a4 -l 80');
    like($run->('-T a4 -P 80'), $fold->($w80, int($w80 / 85)), '-P sets the lines of a sheet');
    like($run->('-T a4 -P 40 -G 2x2'), $fold->($w80, int($w80 / 85)), '-P with rows');
    like($run->('-T a4 -P 40 -R 2'), $fold->($w80, int($w80 / 85)), '-P with -R');
    like($run->('-T a4 -w 300 -C3'), $fold->(300, 3), '-w is kept');

    # the terminal
    my $tty = $run->('-T tty');
    like($tty, qr/mode=dark/, '-T tty: mode of the terminal');
    like($tty, qr/fold_width=96\b/, '-T tty: one pane, the width of the terminal without the border');
    my $txt = $run->('-o out.txt');
    like($txt, qr/\| nup .*-o out\.txt\b/, '-o out.txt is given to nup');
    like($txt, qr/mode=dark/, '-o out.txt: mode of the terminal');
    unlike($txt, qr/--no-paginate|less/, '-o out.txt: no pager');

    # errors
    like($run->('-T a4 -f'), qr/need|nup/i, '-T needs nup');
    isnt($? >> 8, 0, '-T with -f fails');
    $run->('-T nosuch');
    isnt($? >> 8, 0, 'unknown paper fails');
};

# Test: --pager takes an optional value, and --no-pager turns it off.
# getoptlong.sh unsets the variable for --no-pager (Getopt::Long::Bash
# after 1.1.1), and gives the empty string before that.
subtest 'pager option' => sub {
    my $nup = sub {
        my $out = `COLUMNS=200 $mdee --dryrun @_ $test_md 2>&1`;
        ($out =~ /(nup .*)/)[0] // $out;
    };
    like($nup->('--pager=cat'), qr/ --pager=cat /, '--pager=cat');
    like($nup->('--no-pager'), qr/ --no-pager /, '--no-pager');
    like($nup->('--pager'), qr/ --no-pager /, '--pager without a value');
    unlike($nup->(), qr/pager/, 'no option');
};

# A file name after -- is a file to greple too, not an option: a name
# such as --begin=sub{...} is not run
subtest 'file name starting with a dash' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $mark = "$dir/RAN";
    my $name = "--begin=sub{open(my\$f,q(>),q(RAN))};#.md";	# no slash
    open my $fh, '>', "$dir/$name" or die;
    print $fh "# dash\n";
    close $fh;
    my $out = `cd '$dir' && $mdee -f -- '$name' 2>&1`;
    is($?, 0, 'mdee shows it');
    ok(!-e $mark, 'its name is not taken as an option of greple');
    like($out, qr/dash/, 'its text is shown');
    like(`$mdee -n -f -- '$dir/$name'`, qr/ -- \Q'$dir\E/, 'greple is given -- before the file names');
};

# Without TERM in the environment, bash sets TERM=dumb of its own,
# which is not exported: tput is not run then, as it would say that
# TERM has no value
subtest 'no TERM in the environment' => sub {
    local $ENV{COLUMNS};
    delete local $ENV{TERM};
    my $out = `$mdee -n $test_md 2>&1 >/dev/null`;
    is($out, '', 'nothing on the standard error');
};

done_testing;
