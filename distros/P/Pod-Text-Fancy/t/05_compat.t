use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use lib 't/lib';
use TestUtil;
use Encode ();
use File::Spec;
use Pod::Text;
use Pod::Text::Fancy;

# Do not depend on the background of the terminal.
delete $ENV{TERM_BGCOLOR};

binmode Test::More->builder->$_, ':utf8' for qw(output failure_output todo_output);

sub render_string {
    my ($class, $opt, $pod) = @_;
    my $p = $class->new(%$opt);
    my $out = '';
    $p->output_string(\$out);
    $p->parse_string_document($pod);
    return Encode::is_utf8($out) ? $out : Encode::decode('UTF-8', $out);
}

sub balanced {
    my $line = shift;
    my $open = 0;
    $open = ($1 eq '' || $1 eq '0') ? 0 : 1 while $line =~ /\e\[([\d;]*)m/g;
    return !$open;
}

subtest 'source newline next to decoration' => sub {
    my $pod = "=encoding utf8\n\n=pod\n\n途中\nB<改行>した\nB<文章>\nです。\n\n=cut\n";
    my $color = render_string('Pod::Text::Fancy', { width => 40, mode => 'light', base => 'RoyalBlue' }, $pod);
    my $plain = render_string('Pod::Text::Fancy', { width => 40, theme => 'none' }, $pod);
    is plain($color), $plain, 'same text with and without color';
    like $plain, qr/途中改行した文章です。/, 'no space between wide characters';
};

subtest 'wide item tag that fits' => sub {
    my $pod = "=encoding utf8\n\n=over 8\n\n=item 名前\n\n短い。\n\n"
        . "=item B<名前>\n\n短い。\n\n=item C<foo>\n\n短い。\n\n=back\n\n=cut\n";
    for my $opt ([ theme => 'none' ], [ theme => 'quiet' ], [ base => 'RoyalBlue' ]) {
        my $color = "@$opt";
        my $out;
        my @w = warnings_of(sub {
            $out = render_string('Pod::Text::Fancy', { width => 40, @$opt }, $pod);
        });
        is_deeply [ grep /Bizarre/, @w ], [], "no Bizarre space warning ($color)";
        my @lines = grep /短い/, split /\n/, plain($out);
        is scalar(@lines), 3, "three items ($color)";
        for (@lines) {
            my ($head) = /^(.*?)短い/;
            is TestUtil::vwidth($head), 12, "body starts at column 12: $_";
        }
    }
};



subtest 'no characters lost with zero-width and combining characters' => sub {
    my $pod = "=encoding utf8\n\n=pod\n\n"
        . "Cafe\x{301} cre\x{300}me bru\x{302}le\x{301}e, a\x{200B}b zero width, "
        . "\x{0E2A}\x{0E27}\x{0E31}\x{0E2A}\x{0E14}\x{0E35} Thai words here and "
        . "\x{0928}\x{092E}\x{0938}\x{094D}\x{0924}\x{0947} Devanagari again "
        . "B<bold Cafe\x{301} text> more.\n\n=cut\n";
    (my $want = $pod) =~ s/^=.*\n//mg;
    $want =~ s/B<(.*?)>/$1/;
    $want =~ s/\s+//g;
    for my $opt ([ theme => 'none' ], [ theme => 'quiet' ], [ base => 'RoyalBlue' ]) {
        for my $w (20 .. 50) {
            (my $got = plain(render_string('Pod::Text::Fancy',
                { width => $w, @$opt }, $pod))) =~ s/\s+//g;
            is $got, $want, "width $w @$opt" or last;
        }
    }
};



subtest 'words in non-Latin scripts are not split' => sub {
    my $pod = "=encoding utf8\n\n=pod\n\n"
        . "Переводы кэшируются для каждого файла, поэтому повторный запуск "
        . "команды ничего не стоит для неизменённого текста. Когда документ "
        . "редактируется, в API снова отправляются только изменённые абзацы.\n\n"
        . "Η ελληνική γλώσσα είναι μία από τις αρχαιότερες γλώσσες στον κόσμο "
        . "και γράφεται με το ελληνικό αλφάβητο εδώ και χιλιετίες.\n\n=cut\n";
    # Every word in the output must be a word of the source.
    (my $source = $pod) =~ s/^=.*\n//mg;
    my %word = map { $_ => 1 } split ' ', $source;
    for my $w (20 .. 80) {
        my $out = render_string('Pod::Text::Fancy', { width => $w, theme => 'none' }, $pod);
        my @split = grep { !$word{$_} } split ' ', $out;
        is_deeply \@split, [], "width $w" or last;
    }
};

# Korean is written in wide characters, but words are separated by spaces:
# a line break in the source is a space, as in Latin scripts.
subtest 'line breaks in Korean text are spaces' => sub {
    my $pod = "=encoding utf8\n\n=pod\n\n"
        . "Perl은 가끔 다른 이름으로 불리기도 합니다만\n"
        . "다른 널리 알려진 것들 중에서 B<이것은>\n"
        . "B<끼워> 맞춘 것이며 첫 글자를\n"
        . "가져와서 이름을 붙인 것은 아닙니다.\n\n=cut\n";
    (my $source = $pod) =~ s/^=.*\n//mg;
    $source =~ s/B<(.*?)>/$1/g;
    for my $theme (qw(none quiet)) {
        for my $w (20 .. 80) {
            my $out = render_string('Pod::Text::Fancy', { width => $w, theme => $theme }, $pod);
            $out =~ s/\e\[[\d;:]*[mK]//g;
            is_deeply [ split ' ', $out ], [ split ' ', $source ], "theme $theme, width $w" or last;
        }
    }
    my $ja = "=encoding utf8\n\n=pod\n\n日本語の文章の\n途中の改行\n\n=cut\n";
    like render_string('Pod::Text::Fancy', { width => 60, theme => 'none' }, $ja),
        qr/日本語の文章の途中の改行/, 'line breaks in Japanese text are removed';
};

# No space is necessary after Japanese punctuation, whatever comes next.
subtest 'line breaks after wide punctuation are removed' => sub {
    my %text = (
        "これは文章です。\nPerl は言語です。"    => 'これは文章です。Perl は言語です。',
        "これは「引用」\nPerl は言語です。"      => 'これは「引用」Perl は言語です。',
        "B<太字です。>\nPerl は言語です。"       => '太字です。Perl は言語です。',
        "太字です。\nB<Perl> は言語です。"       => '太字です。Perl は言語です。',
        "Perl\nです。"                           => 'Perl です。',
        "文章\nPerl"                             => '文章 Perl',
        "文章。\n한글は文字です。"               => '文章。한글は文字です。',
        "文章。"                                 => '文章。',
    );
    for my $theme (qw(none quiet)) {
        for my $in (sort keys %text) {
            my $out = render_string('Pod::Text::Fancy', { width => 70, theme => $theme },
                                    "=encoding utf8\n\n=pod\n\n$in\n\nnext\n\n=cut\n");
            $out =~ s/\e\[[\d;:]*[mK]//g;
            is $out, "    $text{$in}\n\n    next\n\n", "$theme: $text{$in}";
        }
    }
};

# Pod::Text turns white space in S<> into no-break space.
subtest 'no break at non-breaking space' => sub {
    my $pod = "=encoding utf8\n\n=pod\n\n"
        . "Thus the expression behaves exactly like the other one, "
        . "assuming that S<gggg hhhh iiii> is as simple a scalar as it looks.\n\n"
        . "この式は S<gggg hhhh iiii> と同じであることを確かめるための文です。\n\n=cut\n";
    for my $w (20 .. 60) {
        my $out = render_string('Pod::Text::Fancy', { width => $w, theme => 'none' }, $pod);
        my $n = () = $out =~ /gggg hhhh iiii/g;
        is $n, 2, "S<> is on one line at width $w" or last;
    }
};

done_testing;
