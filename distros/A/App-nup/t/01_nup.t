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
# nor is the startup file (~/.config/nup/nuprc)
$ENV{GETOPTEX_NO_USER_SETTINGS} = 'nup';

my $script = File::Spec->rel2abs('script/nup');

# The command line by the dry-run.  The syntax highlight depends on the
# command of the highlighter being installed, so it is off here, and is
# tested by nup_highlight.
sub nup {
    nup_highlight('--no-highlight', @_);
}

sub nup_highlight {
    my @args = @_;
    my $cmd = "$script -n @args 2>&1";
    chomp(my $out = `$cmd`);
    $out;
}

# The name, the version and the usage, without the headings of the
# manual, and nothing of a section after them
subtest 'help' => sub {
    my $out = `$script --help 2>&1`;
    like $out, qr/\A\nnup - .*\n\nVersion \d/, 'the name and the version first';
    like $out, qr/--pane/, 'the options';
    unlike $out, qr/^(NAME|VERSION|SYNOPSIS|=)/m, 'no headings';
    unlike $out, qr/^\s*\z/m, 'no empty line at the end';

    require File::Temp;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    open my $in, '<', $script or die;
    my $text = do { local $/; <$in> };
    $text =~ s/^=cut$/=head1 EXTRA\n\nNot for help.\n\n=cut/m or die;
    open my $fh, '>', "$dir/nup" or die;
    print $fh $text;
    close $fh;
    chmod 0755, "$dir/nup";
    unlike `$dir/nup --help 2>&1`, qr/EXTRA|Not for help/, 'no other section';
};

subtest 'file view mode (default)' => sub {
    my $out = nup('script/nup cpanfile');
    like $out, qr/optex -Mup/, 'uses optex -Mup';
    like $out, qr{ --name-label %U%f%D }, 'the name of the file passed to up.pm';
    like $out, qr/-- ansicolumn/, 'runs ansicolumn';
    like $out, qr/script\/nup/, 'includes first file';
    like $out, qr/cpanfile/, 'includes second file';
};

subtest 'single file uses file view' => sub {
    my $out = nup('script/nup');
    like $out, qr/optex -Mup/, 'single file uses optex -Mup';
    unlike $out, qr{--name-label}, 'no name for a single file';
    like $out, qr/-- ansicolumn/, 'single file runs ansicolumn';
};

subtest 'file view with options' => sub {
    my $out = nup('-S 60 --bs=round-box script/nup cpanfile');
    like $out, qr/-S 60/, 'pane-width passed via short option';
    like $out, qr/--bs round-box/, 'border-style passed to up.pm';
};

subtest 'filename option' => sub {
    # up.pm puts it on the border: the name, or the path
    for my $files ('script/nup cpanfile', '-V script/nup cpanfile', '-L script/nup cpanfile', '--ac --pages -- -') {
        like nup($files), qr/ --name-label (?:%U)?%f(?:%D)? /, "the name: $files";
        like nup("--filename $files"), qr/ --name-label (?:%U)?%f(?:%D)? /, '... --filename';
        like nup("-H $files"), qr/ --name-label (?:%U)?%f(?:%D)? /, '... -H';
        like nup("--filename=path $files"), qr/ --name-label (?:%U)?%F(?:%D)? /, '... --filename=path: the path';
        unlike nup("--no-filename $files"), qr/--name-label/, '... --no-filename';
    }
    like nup('-V --no-filename script/nup cpanfile'), qr/ --no-filename /, 'side by side: no header of ansicolumn';
    unlike nup($_), qr/--name-label/, "none for: $_" for 'script/nup', 'date', '-V script/nup', '-';
    like nup('--no-filename --filename=name script/nup cpanfile'), qr/ --name-label %U%f%D /, 'the last counts';
    like `$script -n --filename=foo script/nup 2>&1`, qr/name or path expected/, 'a wrong value';
};

subtest 'parallel option: files side by side' => sub {
    for my $args ('-V script/nup cpanfile', 'script/nup cpanfile -V', '-V script/nup cpanfile -w 100') {
        my $out = nup($args);
        like $out, qr/ -V /, "$args: passed to ansicolumn";
        like $out, qr/--no-paginate/, '... no pages';
        like $out, qr/ --files=2 --lateral /, '... in one row';
    }
    # one input is a column in the same way
    for ('script/nup', 'script/nup -w 100', '- --boundary=word', 'date', 'man nup') {
        my $out = nup("-V $_");
        like $out, qr/ -V --files=1 --no-lateral .*--no-paginate/, "one column: $_";
        unlike $out, qr/--no-parallel|--name-label|%L/, '... without a name';
    }
    like nup('-V --no-lateral --ac --pages -- -'), qr/ --files=0 --no-lateral .*--number-label %n/,
        '--no-lateral with --pages: one file, as the caller tells';
    # pages only by --paginate
    for ('script/nup', 'script/nup cpanfile', 'date') {
        unlike nup("-V --paginate $_"), qr/--no-paginate/, "--paginate: $_";
        unlike nup("--paginate -V $_"), qr/--no-paginate/, '... before -V';
        like nup("-V --paginate -F $_"), qr/--no-paginate/, '... and -F after it';
    }
    like nup('-V --paginate script/nup cpanfile'), qr/ --name-label %U%f%D .*--number-label %L%n/,
        '--paginate: the marks beside the name and the number';
    # -L makes no difference
    is nup('-V -L script/nup cpanfile') =~ s/ -L / /r, nup('-V script/nup cpanfile'), '-V -L';
    # on paper and in a file, those which do not fit are below
    for ('-T a4', '-o out.pdf', '-o /dev/null', '-L -T a4') {
        my $out = nup("-V $_ script/nup cpanfile");
        like $out, qr/ -V --files=2 --no-lateral /, "$_: not in one row";
        unlike $out, qr/%[LRUD]/, '... no marks';
    }
    # one input divided into files by --pages of ansicolumn, as mdee gives
    like nup("-V --ac --pages $_"), qr/ -V --files=0 --lateral .*--no-paginate --pages -- ansicolumn/, "--ac --pages $_"
        for '--', '-- -';
};

subtest 'files one after another' => sub {
    my $out = nup('script/nup cpanfile');
    like $out, qr/ --no-parallel /, 'told to ansicolumn';
    unlike $out, qr/--no-paginate/, 'the pages are kept';
    my $number = qr{--number-label %n/%N };
    like $out, $number, 'the page number beside it, at the right';
    unlike nup('--no-page-number script/nup cpanfile'), $number, 'not with --no-page-number';
    like nup('-F script/nup cpanfile'), qr/--no-paginate/, '-F: no pages';
    unlike nup($_), qr/--no-parallel|--name-label|--no-paginate/, "nothing for: $_"
        for 'script/nup', 'script/nup -w 100', '- --boundary=word', 'date', 'man nup';
    # the last of -V and --no-parallel counts
    local $ENV{NUP_OPTS} = '-V';
    like nup('script/nup cpanfile'), qr/ -V /, '-V in NUP_OPTS';
    $out = nup('--no-parallel script/nup cpanfile');
    like $out, qr/ --no-parallel /, '... and --no-parallel over it';
    unlike $out, qr/ -V /, '... alone';
};

subtest 'no-paginate option' => sub {
    my $out = nup('-F script/nup');
    like $out, qr/--no-paginate/, '-F converted to --no-paginate';
};

subtest 'no-fold re-enables paginate' => sub {
    my $out = nup('-F --no-fold script/nup');
    unlike $out, qr/--no-paginate/, '--no-fold re-enables paginate';
};

subtest 'auto-paginate option' => sub {
    my $out = nup('-A script/nup');
    like $out, qr/-A/, '-A passed to up.pm';
};

subtest 'auto command mode' => sub {
    my $out = nup('date');
    like $out, qr/optex -Mup .* -- date$/, 'command auto-detected';
    unlike $out, qr/ansicolumn/, 'command does not use ansicolumn';
};

subtest 'exec option forces command mode' => sub {
    my $out = nup('-e script/nup');
    like $out, qr/optex -Mup .* -- script\/nup$/, '-e forces command mode for file';
    unlike $out, qr/ansicolumn/, '-e does not use ansicolumn';
};

subtest 'grid option' => sub {
    my $out = nup('-G 2x3 date');
    like $out, qr/-G 2x3/, 'grid option via short form';
    like $out, qr/-- date$/, 'command after --';
};

subtest 'pane option' => sub {
    my $out = nup('-C 2 date');
    like $out, qr/-C 2/, 'pane option via short form';
};

subtest 'digit options' => sub {
    like nup('-2 date'), qr/-C 2 .*-- date$/, '-2 is -C 2';
    like nup('-9 date'), qr/-C 9 .*-- date$/, '-9 is -C 9';
    like nup('-3 -C 2 date'), qr/-C 3 -C 2 .*-- date$/, 'in the order given with -C';
    like nup('-1 script/nup'), qr/-C 1 .*script\/nup/, 'in the file view';
    like nup('script/nup -2'), qr/-C 2 .*script\/nup/, 'after a file name';
    like nup('-e -2 date'), qr/-C 2 .*-- date$/, 'in the command mode';
    unlike nup('-- -2'), qr/-C 2/, 'not after --';
    unlike nup('--no-pane2 date'), qr/-C 2/, '--no-pane2 gives nothing';
};

subtest 'row option' => sub {
    my $out = nup('-R 3 date');
    like $out, qr/-R 3/, 'row option via short form';
};

subtest 'pane-width option' => sub {
    my $out = nup('-S 100 date');
    like $out, qr/-S 100/, 'pane-width option via short form';
};

subtest 'border-style option' => sub {
    my $out = nup('--bs=round-box date');
    like $out, qr/--bs round-box/, 'border-style option';
};

subtest 'line-style option' => sub {
    my $out = nup('--ls=truncate date');
    like $out, qr/--ls truncate/, 'line-style option';
};

subtest 'run-in options' => sub {
    like nup('--runlen=4 date'), qr/--runlen 4/, 'runlen option';
    like nup('--runin=3 --runout=1 date'), qr/--runin 3 --runout 1/, 'runin and runout options';
    like nup('--boundary=none date'), qr/--boundary none/, 'boundary option';
};

subtest 'pager option' => sub {
    my $out = nup('--pager=less date');
    like $out, qr/--pager=less/, 'pager with value';

    $out = nup('--pager= date');
    like $out, qr/--no-pager/, 'pager empty (disable)';

    $out = nup('--no-pager date');
    like $out, qr/--no-pager/, '--no-pager';
};

subtest 'no pager option' => sub {
    my $out = nup('date');
    unlike $out, qr/--pager/, 'no pager option by default';
};

subtest 'combined options' => sub {
    my $out = nup('-G 2x2 -S 80 --bs=heavy-box date');
    like $out, qr/-G 2x2/, 'grid';
    like $out, qr/-S 80/, 'pane-width';
    like $out, qr/--bs heavy-box/, 'border-style';
    like $out, qr/-- date$/, 'command at end';
};

subtest 'lateral option' => sub {
    like nup('--lateral date'), qr/-Mup .*--lateral .*-- date$/, 'lateral, command';
    like nup('--lateral cpanfile'), qr/--lateral .*-- ansicolumn cpanfile$/, 'lateral, file';
    like nup('-L -C4 date'), qr/-Mup .*-L .*-C 4 .*-- date$/, '-L with -C';
    unlike nup('--lateral cpanfile'), qr/--no-paginate/, 'page mode is kept';
    # files side by side go on to the right, without pages
    like nup('-L -V cpanfile Changes'), qr/-Mup .*-L -V .*--no-paginate -- ansicolumn cpanfile Changes$/,
        '-L with files side by side';
    # files one after another have a row each, of pages
    my $rows = nup('-L cpanfile Changes');
    like $rows, qr/-Mup .*-L .*--no-parallel .*-- ansicolumn cpanfile Changes$/, '-L with two files';
    unlike $rows, qr/--no-paginate/, '... with pages';
    unlike nup('-L cpanfile -w 100'), qr/--no-paginate/, 'an option after the file is not a file';
    # one input without pages has nothing to put on the right
    my $out = nup('-L -F cpanfile');
    like $out, qr/ -L .*--no-lateral .*--no-paginate -- ansicolumn cpanfile$/,
        '-L is turned off with -F and one file';
};

subtest 'NUP_OPTS' => sub {
    local $ENV{NUP_OPTS} = '-L -C3';
    like nup('date'), qr/-Mup .*-L .*-C 3 .*-- date$/, 'options of NUP_OPTS';
    like nup('-C2 date'), qr/-C 3 -C 2 .*-- date$/,
        'options on the command line come after them';
    like nup('cpanfile Changes'), qr/ -L .*--no-parallel .*-- ansicolumn cpanfile Changes$/,
        'they work as the others';
    $ENV{NUP_OPTS} = '';
    unlike nup('date'), qr/ -L /, 'empty NUP_OPTS';
};

subtest 'pdf options' => sub {
    like nup('-o out.pdf --pdf-opts="-m 15 -l 80" date'),
        qr/--pdf-opts '-m 15 -l 80' /, 'pdf-opts';
    isnt system("$script -n --pdf date >/dev/null 2>&1"), 0, '--pdf is gone';
};

subtest 'device and output options' => sub {
    like nup('-T a4p date'), qr/-T a4p /, 'device';
    like nup('--device=a4p date'), qr/--device a4p /, 'device, long';
    like nup('-o out.pdf date'), qr/-o out\.pdf /, 'output';
    like nup('-T a3 -o out.pdf date'), qr/-T a3 -o out\.pdf /, 'device and output';
};

subtest 'geometry option' => sub {
    like nup('--geometry'), qr/-Mup .*--geometry .*-- ansicolumn$/, 'no file is needed';
    like nup('-T a4 --geometry - -w 300'), qr/-T a4 .*--geometry -w 300 .*-- ansicolumn -$/,
        'options after the file are of nup';
    like nup('--geometry date'), qr/-- ansicolumn date$/, 'a command is not run';
    like `$script --geometry 2>&1 </dev/null`, qr/\Adevice=tty width=\d+ lines=\d+ panes=\d+.*\n\z/, 'size of the terminal';
};

subtest 'page number' => sub {
    # up.pm puts it on the border, at the same place for all
    for ('script/nup', 'script/nup cpanfile', '-V script/nup cpanfile', 'date', '-F script/nup') {
        my $out = nup($_);
        like $out, qr{ --number-label (?:%L)?%n/%N(?:%R)? }, $_;
        unlike nup("--no-page-number $_"), qr{%n/%N}, "... --no-page-number";
    }
};

subtest 'marks of --lateral' => sub {
    my $mark = qr/--mark 'LEFT=◂ ' --mark 'LEFT_END=◃ ' --mark 'RIGHT= ▸' --mark 'RIGHT_END= ▹' -/;
    my $out = nup('-L script/nup');
    like $out, qr{--number-label %L%n/%N%R --mark}, 'pages in a row: beside the page number';
    like $out, $mark, 'pages in a row: the marks';
    $out = nup('-L -V script/nup cpanfile');
    like $out, qr{--number-label %L%n/%N%R --mark}, 'files side by side: beside the number';
    like $out, $mark, 'files side by side: the marks';
    my $file = qr/ --name-label %U%f%D --mark 'UP=▴ ' --mark 'UP_END=▵ ' --mark 'DOWN= ▾' --mark 'DOWN_END= ▿' /;
    like nup('-L script/nup cpanfile'), $file, 'files one after another: beside the name';
    like nup('-L --ac --pages -- -'), $file, '... in one input';
    like nup('-L --filename=path script/nup cpanfile'), qr/ --name-label %U%F%D /, '... beside the path';
    like nup('script/nup cpanfile'), $file, '... without -L';
    like nup('-F script/nup cpanfile'), $file, '... without pages';
    unlike nup($_), qr/%U/, "no mark beside the name: $_"
        for 'script/nup', '-L script/nup', '-V script/nup cpanfile', '-L -V script/nup cpanfile',
            '-o /dev/null script/nup cpanfile';
    unlike nup('script/nup'), qr/%[LR]|--mark/, 'no mark without -L';
    unlike nup('script/nup cpanfile'), qr/%[LR]|LEFT|RIGHT/, 'no mark without -L, two files';
    unlike nup('-L -F script/nup'), qr/%[LR]|--mark/, 'no mark when -L is turned off';
    unlike nup('-L --no-lateral script/nup'), qr/%[LR]|--mark/, 'no mark with --no-lateral after -L';
    like nup('--no-lateral -L script/nup'), $mark, 'the marks with -L after --no-lateral';
    like nup('-L --no-page-number script/nup'), qr/--number-label %L%R --mark/,
        'the marks without the page number';
    unlike nup("$_ --no-page-number script/nup cpanfile"), qr/--number-label|LEFT/,
        "no mark without the number, files side by side: $_" for '-V', '-L -V';
};

subtest 'highlight' => sub {
    use File::Temp qw(tempdir);
    my $dir = tempdir(CLEANUP => 1);
    my $find = sub {
        my $name = shift;
        (grep { -x } map { "$_/$name" } split /:/, $ENV{PATH})[0];
    };

    # with the commands in PATH (dummies; -n runs nothing)
    mkdir "$dir/with" or die;
    for my $command (qw(pandoc skylighting source-highlight)) {
        open my $fh, '>', "$dir/with/$command" or die;
        print $fh "#!/bin/sh\n";
        close $fh;
        chmod 0755, "$dir/with/$command" or die;
    }
    {
        local $ENV{PATH} = "$dir/with:$ENV{PATH}";
        like nup_highlight('script/nup'),
            qr/-Mup .*--highlight=pandoc .*-- ansicolumn script\/nup$/,
            'file view asks up.pm for it, pandoc by default';
        like nup_highlight('--highlight script/nup'),
            qr/--highlight=pandoc /, '--highlight without a name';
        like nup_highlight('--highlight=pandoc script/nup'),
            qr/--highlight=pandoc /, '--highlight=pandoc in its own style';
        like nup_highlight('--highlight=sourcehighlight script/nup'),
            qr/--highlight=sourcehighlight /, '--highlight=sourcehighlight';
        like nup_highlight('script/nup cpanfile -w 100'),
            qr/-Mup .*-w 100 .*--highlight=pandoc .*-- ansicolumn script\/nup cpanfile$/,
            'the files are given to ansicolumn';
        unlike nup_highlight('--no-highlight script/nup'), qr/highlight/, '--no-highlight';
        like nup_highlight('--no-highlight script/nup'), qr/-- ansicolumn script\/nup$/,
            '--no-highlight leaves the command as it was';
        unlike nup_highlight('--highlight=sourcehighlight --no-highlight script/nup'),
            qr/highlight/, '--no-highlight after --highlight=NAME';
        like nup_highlight('--no-highlight --highlight=sourcehighlight script/nup'),
            qr/--highlight=sourcehighlight /, '--highlight=NAME after --no-highlight';
        {
            local $ENV{NUP_OPTS} = '--highlight=sourcehighlight';
            like nup_highlight('script/nup'), qr/--highlight=sourcehighlight /,
                'NUP_OPTS gives the default';
            unlike nup_highlight('--no-highlight script/nup'), qr/highlight/,
                '--no-highlight wins over NUP_OPTS';
        }
        # a style of the highlighter after a colon
        like nup_highlight('--highlight=pandoc:breezedark script/nup'),
            qr/--highlight=pandoc:breezedark /, '--highlight=NAME:STYLE';
        like nup_highlight('--hi=gnu:esc256 script/nup'),
            qr/--highlight=gnu:esc256 /, '--hi=NAME:STYLE';
        like nup_highlight('--hi=nosuch:style script/nup'),
            qr/nosuch:style: unknown highlighter/, 'unknown highlighter with a style';
        # --hi is the short name
        like nup_highlight('--hi script/nup'), qr/--highlight=pandoc /, '--hi';
        like nup_highlight('--hi=sourcehighlight script/nup'),
            qr/--highlight=sourcehighlight /, '--hi=sourcehighlight';
        like nup_highlight('--no-hi script/nup'),
            qr{-Mup --number-label %n/%N -- ansicolumn script/nup$}, '--no-hi';
        like nup_highlight('--hi=sourcehighlight --no-hi script/nup'),
            qr{-Mup --number-label %n/%N -- ansicolumn script/nup$},
            '--no-hi after --hi=NAME';
        # sky and gnu are the short names of the highlighters, given as they are
        like nup_highlight('--hi=sky script/nup'), qr/--highlight=sky /, '--hi=sky';
        like nup_highlight('--hi=gnu script/nup'),
            qr/--highlight=gnu /, '--hi=gnu';
        like nup_highlight('--highlight=gnu script/nup'),
            qr/--highlight=gnu /, '--highlight=gnu';
        like nup_highlight('--hi=skylighting script/nup'),
            qr/--highlight=skylighting /, '--hi=skylighting';
        like nup_highlight('--hi=pandoc script/nup'), qr/--highlight=pandoc /, '--hi=pandoc';
        {
            local $ENV{NUP_OPTS} = '--hi=gnu';
            like nup_highlight('script/nup'), qr/--highlight=gnu /,
                'NUP_OPTS=--hi=gnu';
        }
        like nup_highlight('--highlight=nosuch script/nup'),
            qr/nosuch: unknown highlighter/, 'unknown name';
        unlike nup_highlight('-e echo hello'), qr/highlight/, 'command mode';
        unlike nup_highlight('date'), qr/highlight/, 'command mode without -e';
        unlike nup_highlight('--geometry'), qr/highlight/, '--geometry';
    }

    # without it: only bash and getoptlong.sh, and the system directories
  SKIP: {
        skip 'pandoc is in a system directory', 2
            if grep { -x "$_/pandoc" } qw(/usr/bin /bin);
        my($bash, $getoptlong) = map { $find->($_) } qw(bash getoptlong.sh);
        skip 'bash or getoptlong.sh is not found', 2
            unless $bash and $getoptlong;
        mkdir "$dir/without" or die;
        symlink $bash, "$dir/without/bash" or die;
        symlink $getoptlong, "$dir/without/getoptlong.sh" or die;
        local $ENV{PATH} = "$dir/without:/usr/bin:/bin";
        my $out = nup_highlight('script/nup');
        like $out, qr/-- ansicolumn script\/nup$/, 'as it was without the highlighter';
        unlike $out, qr/highlight/, 'no --highlight';
    }
};

subtest 'width option' => sub {
    like nup('-w 100 cpanfile'), qr/-Mup .*-w 100 .*-- ansicolumn cpanfile$/, '-w';
    like nup('--width=100 cpanfile'), qr/--width 100 /, '--width';
    like nup('-w 100 man nup'), qr/-w 100 .*-- man nup$/, 'command mode';
    like nup('-T a4 -w 300 --geometry'), qr/-T a4 -w 300 --geometry /, 'with --geometry';
};

subtest 'column-opts option' => sub {
    like nup('--column-opts -w 100 -s : -- cpanfile'),
        qr/-Mup .* -w 100 -s : .*-- ansicolumn cpanfile$/, 'given to up.pm';
    like nup('--column-opts -w 100 -- -C2 cpanfile'),
        qr/-C 2 .*-w 100 .*-- ansicolumn cpanfile$/, 'options after its --';
    like nup('--column-opts -w 100 -- -- -C2'),
        qr/-w 100 .*-- ansicolumn -C2$/, 'another -- ends the options';
    like nup('--column-opts -w 100 -- date -C2'),
        qr/-w 100 .*-- date -C2$/, 'command mode';
    like nup('--column-opts=-w100 cpanfile'),
        qr/ -w100 .*-- ansicolumn cpanfile$/, 'a value with =';
    like nup('--column-opts -w 100 cpanfile'), qr/terminating --/, '-- is required';
    like nup('--ac -w 100 -- -C2 cpanfile'),
        qr/-C 2 .* -w 100 -- ansicolumn cpanfile$/, '--ac is --column-opts';
    like nup('-L --column-opts --mark LEFT=x -- cpanfile'),
        qr/--mark 'LEFT_END=.* --mark LEFT=x -- ansicolumn cpanfile$/, 'after the marks of nup';
    unlike nup('--column-opts -L -- cpanfile'), qr/--label NW/, '-L in it is not --lateral of nup';
    like nup('cpanfile -w 100'), qr/-w 100 .*-- ansicolumn cpanfile$/, 'options after the files are for nup';
};

subtest 'options after the file names' => sub {
    like nup('cpanfile -L'), qr/-Mup .*-L .*-- ansicolumn cpanfile$/, 'an option after the file';
    like nup('cpanfile -C 2 script/nup'), qr/-Mup .*-C 2 .*-- ansicolumn cpanfile script\/nup$/,
        'an option with a value between the files';
    like nup('cpanfile -L -C 2'), qr/-Mup .*-L -C 2 .*-- ansicolumn cpanfile$/, 'options after the only file';
    like nup('-C 2 cpanfile -S 60'), qr/-Mup .*-C 2 -S 60 .*-- ansicolumn cpanfile$/, 'before and after';
    like nup('cpanfile --tabstop 4'), qr/no such option -- --tabstop/, 'an option of ansicolumn is an error';
    like nup('cpanfile --tabstop 4'), qr/nup: .*--ac/, 'with a word on --ac';
    like nup('ls -l -C 2'), qr/-- ls -l -C 2$/, 'the arguments of a command are left';
    like nup('- -L'), qr/-Mup .*-L .*-- ansicolumn -$/, 'after the standard input';
};

# nup with stdout and stderr apart, without the highlight; up.pm of
# this distribution is the one optex runs
sub nup_debug {
    my @args = @_;
    require File::Temp;
    my $err = File::Temp->new;
    local $ENV{PERL5LIB} = join ':', File::Spec->rel2abs('lib'), $ENV{PERL5LIB} // ();
    my $pid = open(my $fh, '-|') // die "open: $!\n";
    if ($pid == 0) {
        open STDERR, '>', $err->filename or die;
        open STDIN, '<', '/dev/null' or die;
        exec $script, '--no-highlight', @args;
        exit 1;
    }
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    open my $efh, '<', $err->filename or die;
    my $errout = do { local $/; <$efh> } // '';
    ($out, $errout);
}

# -d tells what nup decides on stderr, and -n prints the command; with
# both, up.pm tells its decisions and its pipeline, and nothing runs
subtest 'debug and dryrun' => sub {
    my($out, $err) = nup_debug('-dn', 'script/nup');
    like $err, qr/^debug: mode=file view \(a file: script\/nup\)$/m, 'the mode';
    like $err, qr/^debug: files=script\/nup$/m, 'the files';
    like $err, qr/^debug: highlight=off$/m, 'the highlight';
    like $err, qr/^args: '--no-highlight'$/m, 'the arguments one by one';
    like $err, qr/^up_opts: '--number-label'$/m, 'up_opts one by one';
    unlike $err, qr/^debug: command:/m, 'no command at level 1';
    like $out, qr/\Aoptex .*-Mup .*-- ansicolumn script\/nup\n/, 'the command of nup';
    unlike $out, qr/\A.*--dryrun/, 'as it would be run';
    like $out, qr/\nansicolumn .*script\/nup/, 'the pipeline of up.pm after it';
    like $err, qr/^debug: .*cols=/m, 'the decisions of up.pm';

    ($out, $err) = nup_debug('-dn', 'date');
    like $err, qr/^debug: mode=command \(date is a command\)$/m, 'command mode';
    like $err, qr/^debug: command=date alias=-$/m, 'the command';
    like $out, qr/\ndate \\\n    \| ansicolumn/, 'its pipeline';

    ($out, $err) = nup_debug('-dn', '-e', 'script/nup');
    like $err, qr/^debug: mode=command \(-e\)$/m, 'command mode by -e';

    ($out, $err) = nup_debug('-n', 'script/nup');
    is $err, '', '-n alone: no debug';
    unlike $out, qr/\nansicolumn/, '-n alone: up.pm is not run';

    ($out, $err) = nup_debug('-n', '-L', 'script/nup');
    like $out, qr/--mark 'RIGHT= ▸'/, '-n: quoted';
    {
        local $ENV{LINE} = $out;
        my $argv = `bash -c 'eval "set -- \$LINE"; printf "[%s]" "\$@"'`;
        like $argv, qr/\[--mark\]\[RIGHT= ▸\]/, '-n: pastes back into a shell';
    }

    ($out, $err) = nup_debug('-dn', '--geometry');
    like $out, qr/\Aoptex .*--geometry .*-- ansicolumn\n\z/, '--geometry: the command only';
    like $err, qr/^debug: term=/m, '--geometry: the decisions of up.pm';
    ($out, $err) = nup_debug('-d', '--geometry');
    like $out, qr/\Adevice=tty width=\d+ lines=\d+ panes=\d+.*\n\z/, '-d --geometry: the size';
    like $err, qr/^debug: term=/m, '-d --geometry: the decisions of up.pm';

    {
        local $ENV{NUP_OPTS} = '-d';
        ($out, $err) = nup_debug('-dn', 'script/nup');
        like $err, qr/^debug: command: optex/m, 'NUP_OPTS=-d with -d: level 2';
    }

    # textconv converts the files in its finalize: it is not run by -dn
    {
        require File::Temp;
        my $dir = File::Temp::tempdir(CLEANUP => 1);
        open my $fh, '>', "$dir/x.pdf" or die; close $fh;
        ($out, $err) = nup_debug('-dn', "$dir/x.pdf");
        like $out, qr/\Aoptex -Mtextconv -Mup /, 'textconv: in the command of nup';
        like $out, qr/\nansicolumn .*\Q$dir\E\/x\.pdf \\\n/, 'textconv: the file in the pipeline';
        like $err, qr/^debug: textconv=-Mtextconv .*not run by -n/m, 'textconv: told';
    }

    # the arguments of the command are left as they are
    ($out, $err) = nup_debug('-dn', 'echo', '-Mup', '-Mtextconv');
    like $out, qr/\necho -Mup -Mtextconv \\\n/, 'the arguments of the command';

    # without optex: bash and getoptlong.sh alone in PATH
    {
        require File::Temp;
        my $bin = File::Temp::tempdir(CLEANUP => 1);
        for my $cmd (qw(bash getoptlong.sh)) {
            # looked for in PATH: command -v is not a program everywhere
            my($path) = grep { -x } map { "$_/$cmd" } split /:/, $ENV{PATH};
            symlink $path // die("$cmd: not found\n"), "$bin/$cmd" or die "$cmd: $!";
        }
        local $ENV{PATH} = "$bin:/usr/bin:/bin";
        SKIP: {
            skip 'optex in /usr/bin or /bin', 2 if grep { -x "$_/optex" } qw(/usr/bin /bin);
            ($out, $err) = nup_debug('-dn', 'script/nup');
            like $out, qr/\Aoptex .*-- ansicolumn script\/nup\n\z/, 'without optex: the command of nup';
            like $err, qr/^debug: optex not found/m, 'without optex: told';
        }
    }
};

# less shows the Private Use Area characters (the Apple logo U+F8FF at
# the end of man of macOS) as <U+F8FF>, which breaks the border;
# LESSUTFCHARDEF makes them printable, unless it is set already
subtest 'LESSUTFCHARDEF' => sub {
    my $pua = 'E000-F8FF:p,F0000-FFFFD:p,100000-10FFFD:p';
    {
        local $ENV{LESSUTFCHARDEF};
        delete $ENV{LESSUTFCHARDEF};
        my(undef, $err) = nup_debug('-dn', 'script/nup');
        like($err, qr/^debug: .*LESSUTFCHARDEF=\Q$pua\E$/m, 'default');
    }
    {
        local $ENV{LESSUTFCHARDEF} = 'F8FF:p';
        my(undef, $err) = nup_debug('-dn', 'script/nup');
        like($err, qr/^debug: .*LESSUTFCHARDEF=F8FF:p$/m, 'kept as set');
    }
};

done_testing;
