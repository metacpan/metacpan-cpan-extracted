use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use lib 't/lib';
use TestUtil;
use Pod::Text::Fancy;
use Encode ();

binmode Test::More->builder->$_, ':utf8' for qw(output failure_output todo_output);

# Do not depend on COLORTERM.
$Term::ANSIColor::Concise::RGB24 = 1;

# Each line must close every SGR attribute it opens.
sub balanced {
    my $line = shift;
    my $open = 0;
    while ($line =~ /\e\[([\d;:]*)m/g) {
        my $p = $1;
        $open = ($p eq '' || $p eq '0') ? 0 : 1;
    }
    return !$open;
}

subtest 'theme' => sub {
    is +Pod::Text::Fancy->new->color_spec('head1'), 'D', 'quiet theme by default';
    is +Pod::Text::Fancy->new->color_spec('italic'), 'I', 'italic is italic';
    is +Pod::Text::Fancy->new->color_spec('code'), 'K/L24', 'code is on gray';
    is +Pod::Text::Fancy->new(theme => 'light')->color_spec('head1'), '<RoyalBlue>=y45D', 'light head1';
    is +Pod::Text::Fancy->new(theme => 'dark')->color_spec('head1'), '<RoyalBlue>=y65D', 'dark head1';
    for my $theme (qw(light dark)) {
        my $p = Pod::Text::Fancy->new(theme => $theme);
        unlike $p->color_spec("head$_"), qr{/|E}, "$theme head$_ has no background" for 1 .. 4;
    }
    is +Pod::Text::Fancy->new(theme => 'light')->color_spec('code'), 'L00/<RoyalBlue>=y45*s50=l93', 'light code';
    is +Pod::Text::Fancy->new(theme => 'dark')->color_spec('verbatim'), '/<RoyalBlue>=y65*s25=l16;E', 'dark verbatim';
};

subtest 'quiet theme' => sub {
    my $p = Pod::Text::Fancy->new(theme => 'quiet');
    my %want = (head1 => 'D', head2 => 'D', head3 => 'I', head4 => 'I',
                bold => 'D', italic => 'I', code => 'K/L24', file => '',
                verbatim => 'K/L24;E', link => 'U');
    is $p->color_spec($_), $want{$_}, "quiet $_" for sort keys %want;
};

subtest 'link' => sub {
    my $doc = "=pod\n\nSee L<Foo::Bar> and L<site|https://x.org/>.\n\n=cut\n";
    my $run = sub {
        my $p = Pod::Text::Fancy->new(width => 80, @_);
        my $out = '';
        $p->output_string(\$out);
        $p->parse_string_document($doc);
        $out;
    };
    my $quiet = $run->();
    like $quiet, qr/(?:\e\[[\d;]*m)+Foo::Bar\e\[(?:0)?m/, 'link is decorated by default';
    like plain($quiet), qr/site <https:\/\/x.org\/>/, 'url text is kept';
    like $run->(theme => 'light'), qr/\e\[4;58:2::[\d:]+mFoo::Bar\e\[m/, 'colored underline with theme light';
    like $run->(base => 'Coral'), qr/\e\[4;58:2::[\d:]+mFoo::Bar\e\[m/, 'colored underline with base';
    unlike $run->(theme => 'light', colormap => { link => '' }), qr/\e\[[\d;:]*mFoo/, 'not decorated by empty spec';
    like $run->(colormap => { link => 'R' }), qr/\e\[31mFoo::Bar/, 'colormap link';
    is plain($quiet), $run->(theme => 'none'), 'same text as theme none';
};

subtest 'colormap' => sub {
    is +Pod::Text::Fancy->new(theme => 'light', colormap => { head1 => 'RD' })->color_spec('head1'), 'RD', 'override';
    ok !eval { Pod::Text::Fancy->new(theme => 'light', colormap => { nosuch => 'R' }); 1 }, 'unknown label croaks';
    like $@, qr/nosuch/, 'error names the label';
    ok !eval { Pod::Text::Fancy->new(theme => 'nosuch'); 1 }, 'unknown theme croaks';
    ok !eval { Pod::Text::Fancy->new(theme => 'bold'); 1 }, 'no theme bold';
};

subtest 'base color' => sub {
    my $spec = sub { my $label = shift; Pod::Text::Fancy->new(@_)->color_spec($label) };
    is $spec->('head1', theme => 'light', base => 'Coral'), '<Coral>=y45D', 'name with light';
    is $spec->('head2', theme => 'dark', base => 'Coral'), '<Coral>=y65D', 'name with dark';
    is $spec->('head1', theme => 'light', base => '<Coral>=y40'), '<Coral>=y40D', 'spec is used as is';
    is $spec->('code', theme => 'light', base => 'Coral'), 'L00/<Coral>=y45*s50=l93', 'background of code';
    is $spec->('bold', theme => 'light', base => 'Coral'), 'D', 'others are not changed';
    is $spec->('head1'), 'D', 'quiet has no color without base';
    is $spec->('head1', base => 'Coral'), '<Coral>=y50D', 'quiet uses base if given';
    is $spec->('head3', base => 'Coral'), '<Coral>=y50I', 'head3 is still italic';
    is $spec->('verbatim', base => 'Coral'), 'K/<Coral>=y50*s50=l93;E', 'quiet verbatim';
    is $spec->('link'), 'U', 'quiet link without base';
    is $spec->('link', base => 'Coral'), 'U_<Coral>=y50', 'quiet link with base';
    is $spec->('link', theme => 'light'), 'U_<RoyalBlue>=y45', 'light link';
    is $spec->('link', theme => 'dark'), 'U_<RoyalBlue>=y65', 'dark link';
    is $spec->('wall', base => 'Coral'), '', 'base does not paint the wall';
    is $spec->('wall', base => 'Coral', wall => 1), 'K/<Coral>=y50*s50=l97', 'quiet wall with base';
    is $spec->('wall', wall => 1), 'K/<gray97>', 'quiet wall without base';
    is $spec->('head1', base => 'Coral', colormap => { head1 => '${base}U' }), '<Coral>=y50U', 'base in colormap with quiet';
    unlike render('Pod::Text::Fancy', { width => 40, theme => 'none', base => 'Coral', wall => 1 }, 't/data/ja.pod'), qr/\e/, 'theme none ignores base';
    is $spec->('head1', colormap => { head1 => '${base}D' }), 'D', 'quiet has no base by default';
    ok !eval { Pod::Text::Fancy->new(theme => 'light', base => 'NoSuchColor'); 1 }, 'unknown color croaks';
    like $@, qr/base color.*NoSuchColor/, 'error names the color';
    my $out = render('Pod::Text::Fancy', { width => 40, theme => 'light', base => 'Coral' }, 't/data/ja.pod');
    is plain($out), plain(render('Pod::Text::Fancy', { width => 40, theme => 'light' }, 't/data/ja.pod')), 'same text';
    isnt $out, render('Pod::Text::Fancy', { width => 40, theme => 'light' }, 't/data/ja.pod'), 'different color';
};

my $ja = render('Pod::Text::Fancy', { width => 40, theme => 'light' }, 't/data/ja.pod');

subtest 'decorated' => sub {
    like $ja, qr/\e\[/, 'decorated with a theme';
    my $plain = render('Pod::Text::Fancy', { width => 40, theme => 'none' }, 't/data/ja.pod');
    unlike $plain, qr/\e\[/, 'not decorated with theme none';
    my $quiet = render('Pod::Text::Fancy', { width => 40 }, 't/data/ja.pod');
    like $quiet, qr/^\e\[1m名前/m, 'heading is bold by default';
    like $quiet, qr/\e\[3m斜体の/, 'italic is italic by default';
    like $quiet, qr/\e\[30;48;5;\d+mコード/, 'code is on gray by default';
};

subtest 'balanced' => sub {
    ok balanced($_), "balanced: " . plain($_) for split /\n/, $ja;
};

subtest 'nested across wrap' => sub {
    my $pod = "=encoding utf8\n\n=pod\n\n"
        . "B<太字の中に C<code> がある、幅四十桁を超えるとても長い文です。ここまで太字>\n\n=cut\n";
    my ($color, $plain) = map {
        my $p = Pod::Text::Fancy->new(width => 40, quotes => q(none), theme => $_ ? 'light' : 'none');
        my $out = '';
        $p->output_string(\$out);
        $p->parse_string_document($pod);
        Encode::is_utf8($out) ? $out : Encode::decode('UTF-8', $out);
    } 1, 0;
    my @lines = split /\n/, $color;
    ok @lines > 1, 'wrapped';
    ok balanced($_), "balanced: " . plain($_) for @lines;
    is plain($color), $plain, 'same text as undecorated output';
};

# U:3 is a curly underline, "\e[4:3m".
subtest 'escape sequence with colon' => sub {
    my $doc = "=pod\n\n=over 8\n\n=item L<abc>\n\nbody\n\n=back\n\n=cut\n";
    my $p = Pod::Text::Fancy->new(width => 40, colormap => { link => 'U:3' });
    my $out = '';
    $p->output_string(\$out);
    $p->parse_string_document($doc);
    like $out, qr/\e\[4:3m/, 'colon is in the output';
    $out =~ s/\e\[[\d;:]*[mK]//g;
    like $out, qr/^    abc     body$/m, 'not counted in the width of item tag';
};

subtest 'no decorated space at the end of line' => sub {
    my $doc = "=pod\n\naaa L<bbb ccc ddd eee fff ggg> B<hhh iii jjj kkk> C<lll mmm nnn ooo> ppp.\n\n=cut\n";
    for my $w (12 .. 40) {
        my $p = Pod::Text::Fancy->new(width => $w);
        my $out = '';
        $p->output_string(\$out);
        $p->parse_string_document($doc);
        my @bad = grep { plain($_) =~ /[ \t]\z/ } split /\n/, $out;
        is_deeply \@bad, [], "width $w" or last;
    }
};

subtest 'quotes' => sub {
    my $doc = "=pod\n\nC<foo>\n\n=cut\n";
    my $run = sub {
        my $p = Pod::Text::Fancy->new(@_);
        my $out = '';
        $p->output_string(\$out);
        $p->parse_string_document($doc);
        plain($out);
    };
    unlike $run->(theme => 'light'), qr/"foo"/, 'no quotes when decorated';
    unlike $run->(), qr/"foo"/, 'no quotes by default';
    like $run->(theme => 'none'), qr/"foo"/, 'quotes with theme none';
    like $run->(theme => 'light', quotes => "''"), qr/'foo'/, 'explicit quotes are kept';
};

subtest 'verbatim' => sub {
    my ($v) = $ja =~ /^( +\e\[[^m]*m(?:\e\[K)? *# 整形済みの段落.*?)\n\n/ms;
    my @lines = split /\n/, $v;
    is scalar(@lines), 3, 'verbatim is not folded';
    ok balanced($_), "balanced: " . plain($_) for @lines;
    like $lines[0], qr/^ {7}\e\[/, 'margin and indent are not painted, except a column';
};

subtest 'blank lines in verbatim' => sub {
    my $p = Pod::Text::Fancy->new(theme => 'light');
    my $out = '';
    $p->output_string(\$out);
    $p->parse_string_document("=pod\n\n  one\n\n  two\n\n\n  three\n\ntext\n\n=cut\n");
    my @lines = split /\n/, $out;
    like $lines[$_], qr/^ {5}\e\[48;[\d;]+m\e\[K/, "line $_ is painted" for 0 .. 5;
    is $lines[6], '', 'blank line after the paragraph is not painted';
    is plain($lines[7]), '    text', 'next paragraph';
};

subtest 'verbatim is painted from a column before its smallest indent' => sub {
    my $run = sub {
        my ($text, @opt) = @_;
        my $p = Pod::Text::Fancy->new(theme => 'light', @opt);
        my $out = '';
        $p->output_string(\$out);
        $p->parse_string_document("=pod\n\n$text\n\ntext\n\n=cut\n");
        $out =~ s/\n\n {4}text\n.*//s;
        $out;
    };
    # columns before the background, and the text on it
    my $split = sub {
        [ map { /^( *)\e\[48;[\d;]+m\e\[K(.*?)\e\[K\e\[m\z/ ? [ length $1, $2 ] : $_ } split /\n/, $run->(@_) ];
    };
    is_deeply $split->("    if (1) {\n        foo;\n    }"),
        [ [ 7, ' if (1) {' ], [ 7, '     foo;' ], [ 7, ' }' ] ], 'common indent';
    is_deeply $split->("      foo;\n  bar;"), [ [ 5, '     foo;' ], [ 5, ' bar;' ] ], 'first line is deeper';
    is_deeply $split->(" foo\n  bar"), [ [ 4, ' foo' ], [ 4, '  bar' ] ], 'indent of a column';
    is_deeply $split->(" foo\nbar"), [ [ 4, ' foo' ], [ 4, 'bar' ] ], 'a line without indent';
    is_deeply $split->("\tfoo\n\t  bar"), [ [ 11, ' foo' ], [ 11, '   bar' ] ], 'tab';
    is_deeply $split->("    foo\n\n  \n          \n    bar"),
        [ [ 7, ' foo' ], [ 7, '' ], [ 7, '' ], [ 7, '       ' ], [ 7, ' bar' ] ], 'blank lines do not count';
    my @w = warnings_of(sub {
        my $nbsp = Encode::encode('UTF-8', "\x{a0}");
        # Pod::Text prints it as a space.
        is_deeply $split->("=encoding utf8\n\n  ${nbsp}foo"), [ [ 5, '  foo' ] ], 'no-break space is text';
    });
    is_deeply \@w, [], 'no warnings';
    my $src = "    foo\n      bar\n    baz";
    is plain($run->($src)), plain($run->($src, theme => 'none')), 'text does not move';
};

subtest 'same background for code and verbatim' => sub {
    for my $rgb24 (1, 0) {
        local $Term::ANSIColor::Concise::RGB24 = $rgb24;
        for my $opt ([], [ base => 'Coral' ], [ theme => 'light' ], [ theme => 'dark' ]) {
            my $p = Pod::Text::Fancy->new(@$opt);
            my ($c, $v) = map { $p->color_spec($_) =~ m{/([^;]+)} } qw(code verbatim);
            is $c, $v, "RGB24=$rgb24 @$opt";
        }
    }
};

# The palest colors of 6x6x6: all of RGB are 4 or 5, except white and gray.
subtest '256 colors' => sub {
    local $Term::ANSIColor::Concise::RGB24 = 0;
    my $bg = sub {
        my $label = shift;
        my $s = Term::ANSIColor::Concise::ansi_color(Pod::Text::Fancy->new(@_)->color_spec($label), 'x');
        $s =~ /48;5;(\d+)/ ? $1 : "none: $s";
    };
    my %pale = map { $_ => 1 } 189, 194, 195, 224, 225, 230;
    for my $theme (qw(quiet light)) {
        for my $base (qw(RoyalBlue SeaGreen Coral Crimson Gold DarkCyan RebeccaPurple Plum Thistle Beige)) {
            my $n = $bg->('verbatim', theme => $theme, base => $base);
            ok $pale{$n}, "$theme $base: $n";
        }
        is $bg->('verbatim', theme => $theme, base => 'gray50'), 255, "$theme: gray is the palest gray";
        is $bg->('wall', theme => $theme, base => $_, wall => 1), 231, "$theme $_: wall is white" for qw(Coral gray50);
    }
    is $bg->('verbatim'), 255, 'quiet without base';
    is $bg->('wall', wall => 1), 231, 'quiet wall without base';
    is $bg->('verbatim', theme => 'dark', base => $_), 234, "dark $_: dark gray, not black" for qw(Coral SeaGreen gray50);
    is $bg->('wall', theme => 'dark', wall => 1), 16, 'dark wall is black';
};

subtest 'base color without modifiers' => sub {
    ok !eval { Pod::Text::Fancy->new(base => '005'); 1 }, 'croaks at first';
    like $@, qr/base color.*005/, 'error names the color';
};

subtest 'wall background' => sub {
    my $file = 't/data/ja.pod';
    for my $theme (qw(quiet light dark)) {
        my $off = render('Pod::Text::Fancy', { width => 40, theme => $theme }, $file);
        my $on = render('Pod::Text::Fancy', { width => 40, theme => $theme, wall => 1 }, $file);
        unlike $off, qr/^\e\[(?:30;)?48;/m, "$theme: not painted by default";
        is plain($on), plain($off), "$theme: same text";
        my @bad = grep { !/^\e\[(?:30;)?48;[\d;]+m.*\e\[K\e\[m\z/ } split /\n/, $on;
        is_deeply \@bad, [], "$theme: every line is painted to the right edge";
        my ($bg) = $on =~ /^(\e\[(?:30;)?48;[\d;]+m)/;
        unlike $on, qr/\e\[m(?!\Q$bg\E|$)/m, "$theme: background continues after decoration";
        my ($v) = grep /整形済みの段落/, split /\n/, $on;
        like $v, qr/^\Q$bg\E {7}(\e\[(?:30;)?48;[\d;]+m)\e\[K.*落\e\[K\e\[m\z/, "$theme: verbatim keeps its own background";
    }
    my $map = render('Pod::Text::Fancy', { width => 40, colormap => { wall => '/L24' } }, $file);
    like $map, qr/^\e\[48;5;255m/, 'wall in colormap works alone';
    unlike render('Pod::Text::Fancy', { width => 40, theme => 'none', wall => 1 }, $file), qr/\e/, 'not with theme none';
};

subtest 'decoration is closed on every line' => sub {
    plan skip_all => 'Text::ANSI::Fold 2.41 is required' unless eval { Text::ANSI::Fold->VERSION('2.41') };
    my $pod = "=encoding utf8\n\n=pod\n\nThis is explained in L</COLOR SPEC>. 説明はL<「色の指定」|perlpod>（C<色の指定>）にある。\n\n=cut\n";
    my @bad;
    for my $width (20 .. 80) {
        my $p = Pod::Text::Fancy->new(width => $width, base => 'RebeccaPurple');
        my $out = '';
        $p->output_string(\$out);
        $p->parse_string_document(Encode::encode('UTF-8', $pod));
        push @bad, map { "$width: $_" } grep { !balanced($_) } split /\n/, $out;
    }
    is_deeply \@bad, [], 'no line leaves decoration open';
};

subtest 'item colored tag' => sub {
    my $out;
    my @w = warnings_of(sub {
        $out = render('Pod::Text::Fancy', { width => 40, theme => 'light' }, 't/data/ja.pod');
    });
    is_deeply [ grep /Bizarre/, @w ], [], 'no Bizarre space warning';
    like plain($out), qr/^ {4}太字\n {8}短い説明。$/m, 'colored wide tag on its own line';
};

done_testing;
