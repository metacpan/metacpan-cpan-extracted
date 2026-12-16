use strict;
use warnings;
use utf8;
use Test::More;
use open qw(:std :encoding(utf-8));
use File::Temp qw(tempfile tempdir);
use File::Path qw(make_path);

BEGIN {
    eval { require Text::ANSI::Highlight; 1 }
        or plan skip_all => 'Text::ANSI::Highlight is not installed';
    # the line of a fence for the language, the parts of a block and
    # background => 0 are from 0.04
    Text::ANSI::Highlight->can('parts')
        or plan skip_all => 'Text::ANSI::Highlight 0.04 is required';
}

use lib '.';
use t::Util;

# The code in a fenced code block is shown in the colors of its
# language, by a highlighter of Text::ANSI::Highlight.  Here the
# highlighters are modules made for the test, found before the real
# ones: they know the languages c and perl (and those in
# MDEE_TEST_LANGUAGES), and put a color on each
# line, 31 by pandoc and 32 by sourcehighlight.  With a style, the
# color is 36 for haddock, the default in the light mode, and 35 on the
# background 40 for another, as a style for a dark screen.
my $dir = tempdir(CLEANUP => 1);
{
    my $path = "$dir/lib/Text/ANSI/Highlight";
    make_path($path);
    for (['pandoc', 31], ['sourcehighlight', 32]) {
        my($name, $color) = @$_;
        open my $fh, '>', "$path/$name.pm" or die;
        print $fh <<"END";
package Text::ANSI::Highlight::$name;
sub language { my \$l = join '|', qw(c perl), split ' ', \$ENV{MDEE_TEST_LANGUAGES} // ''; \$_[0] =~ /^(?:\$l)\$/ ? \$_[0] : undef }
sub markdown { 0 }
our \$STYLE;
sub highlight {
    my \$c = !defined \$STYLE ? $color : \$STYLE eq 'haddock' ? 36 : '35;40';
    map { \$_->[1] =~ s/^(.+)\$/\\e[\${c}m\$1\\e[0m/mgr } \@_;
}
1;
END
        close $fh;
    }
    $ENV{PERL5LIB} = join ':', "$dir/lib", $ENV{PERL5LIB} // ();
}

sub md_file {
    my($fh, $file) = tempfile(SUFFIX => '.md', UNLINK => 1);
    binmode $fh, ':encoding(utf-8)';
    print $fh shift;
    close $fh;
    $file;
}

# The colors of the md module are replaced by marks, to see which label
# each line gets; the colors of the highlighter are left, as ^[
our $marks = join ' ',
    q(--cm 'code_mark=sub{"<M:$_>"}'),
    q(--cm 'code_info=sub{"<I:$_>"}'),
    q(--cm 'code_block=sub{"<B:$_>"}');

sub show {
    my($text, $config) = @_;
    my $opt = $config ? "'-Mmd::config($config)'" : '-Mmd';
    my $out = run("$opt $marks -- " . md_file($text))->stdout;
    $out =~ s/\e\[K//g;
    $out =~ s/\e/^[/g;
    $out;
}

my $md = "```c\nint x;\n\nint y;\n```\n";

is(show($md),
   "<M:```><I:c>\n<B:^[[36mint x;^[[0m\n><B:\n><B:^[[36mint y;^[[0m\n><M:```>\n",
   'the code is in the colors of the highlighter, inside the code block');

is(show("```\nint x;\n```\n"), "<M:```>\n<B:int x;\n><M:```>\n",
   'no language: as it is');
is(show("```nosuchlanguage\nfoo\n```\n"), "<M:```><I:nosuchlanguage>\n<B:foo\n><M:```>\n",
   'a language which is not known: as it is');
is(show("```c\n```\n"), "<M:```><I:c>\n<M:```>\n", 'an empty block');

is(show("```c title=\"a.c\"\nint x;\n```\n"),
   "<M:```><I:c title=\"a.c\">\n<B:^[[36mint x;^[[0m\n><M:```>\n",
   'the language is the first word after the fence');

is(show("~~~perl\nmy \$x;\n~~~\n\ntext\n\n```c\nint x;\n```\n\n```\nplain\n```\n"),
   "<M:~~~><I:perl>\n<B:^[[36mmy \$x;^[[0m\n><M:~~~>\n\ntext\n\n"
   . "<M:```><I:c>\n<B:^[[36mint x;^[[0m\n><M:```>\n\n<M:```>\n<B:plain\n><M:```>\n",
   'blocks: each by its language, and the text between them as it was');

is(show("   ````c\n   int x; // ```\n   ````\n"),
   "<M:   ````><I:c>\n<B:^[[36m   int x; // ```^[[0m\n><M:   ````>\n",
   'a longer fence with an indent');

is(show("```c\nint x = \"日本語\";\n```\n"),
   "<M:```><I:c>\n<B:^[[36mint x = \"日本語\";^[[0m\n><M:```>\n",
   'wide characters');

# Front matter: the body in the colors of YAML (between --- lines) or
# TOML (between +++ lines), on the background of code_block; the
# delimiter lines in meta_mark.  highlight=0 leaves it as it was, in
# meta_block.
{
    local $ENV{MDEE_TEST_LANGUAGES} = 'yaml toml';
    my $meta = q(--cm 'meta_block=sub{"<F:$_>"}' --cm 'meta_mark=sub{"<FM:$_>"}');
    my $front = sub {
        my($text, $config) = @_;
        my $opt = $config ? "'-Mmd::config($config)'" : '-Mmd';
        my $out = run("$opt $marks $meta -- " . md_file($text))->stdout;
        $out =~ s/\e\[K//g;
        $out =~ s/\e/^[/g;
        $out;
    };
    is($front->("---\ntitle: x\nid: 1\n---\ntext\n"),
       "<FM:--->\n<B:^[[36mtitle: x^[[0m\n><B:^[[36mid: 1^[[0m\n><FM:--->\ntext\n",
       'YAML front matter in the colors of yaml, on the background of code_block');
    is($front->("+++\ntitle = 1\n+++\ntext\n"),
       "<FM:+++>\n<B:^[[36mtitle = 1^[[0m\n><FM:+++>\ntext\n",
       'TOML front matter in the colors of toml');
    is($front->("---\ntitle: x\n---\ntext\n", 'highlight=0'),
       "<FM:--->\n<F:title: x\n><FM:--->\ntext\n",
       'highlight=0: front matter as it was');
}

# config: highlight
is(show($md, 'highlight=0'), "<M:```><I:c>\n<B:int x;\n><B:\n><B:int y;\n><M:```>\n",
   'highlight=0: as it is');
is(show($md, 'highlight=sourcehighlight'),
   "<M:```><I:c>\n<B:^[[32mint x;^[[0m\n><B:\n><B:^[[32mint y;^[[0m\n><M:```>\n",
   'highlight=sourcehighlight');
like(show($md, 'highlight=gnu'), qr/\Q<B:^[[32mint x;^[[0m\E/, 'highlight=gnu, the short name');
like(show($md, 'highlight=pandoc'), qr/\Q<B:^[[31mint x;^[[0m\E/, 'highlight=pandoc');
is(show($md, 'highlight=nosuchhighlighter'), "<M:```><I:c>\n<B:int x;\n><B:\n><B:int y;\n><M:```>\n",
   'a highlighter which is not there: as it is');

# The background of the code block goes on after the resets of the
# highlighter
{
    my $out = run("-Mmd -- " . md_file("```c\nint x;\n```\n"))->stdout;
    my($line) = $out =~ /^(.*int x;.*)$/m;
    like $line, qr/\e\[36mint x;\e\[0m/, 'real colors: the color of the highlighter';
    like $line, qr/\A\e\[48;[\d;]+m/, 'real colors: the background at the top of the line';
    (my $plain = $out) =~ s/\e\[[\d;]*[mK]//g;
    is $plain, "```c\nint x;\n```\n", 'real colors: the text is the same';
}

# In the dark mode the default highlighter has a style for a dark
# screen.  The background of the style is taken out: it is that of the
# code block.
is(show($md, 'mode=dark'),
   "<M:```><I:c>\n<B:^[[35mint x;^[[0m\n><B:\n><B:^[[35mint y;^[[0m\n><M:```>\n",
   'dark: a style for a dark screen, without its background');
is(show($md, 'mode=light'),
   "<M:```><I:c>\n<B:^[[36mint x;^[[0m\n><B:\n><B:^[[36mint y;^[[0m\n><M:```>\n",
   'light: pandoc in haddock');
is(show($md, 'mode=dark,highlight=pandoc'),
   "<M:```><I:c>\n<B:^[[31mint x;^[[0m\n><B:\n><B:^[[31mint y;^[[0m\n><M:```>\n",
   'dark: a highlighter which is named is as it is named');
is(show($md, 'mode=dark,highlight=gnu:x'),
   "<M:```><I:c>\n<B:^[[35mint x;^[[0m\n><B:\n><B:^[[35mint y;^[[0m\n><M:```>\n",
   'a style which is named, without its background');

# A block which has parts: a block of pandoc-embedz has a configuration,
# a template and data.  The lines of a part are in the color of its
# label, code_config and code_data, and those of the template in
# code_block, as code_template is not defined.  The lines of ---
# between them have no color.
SKIP: {
    skip 'Text::ANSI::Highlight::Block::embedz is not installed', 4
        unless eval { require Text::ANSI::Highlight::Block::embedz; 1 };
    local $marks = join ' ', $marks,
        q(--cm 'code_config=sub{"<C:$_>"}'),
        q(--cm 'code_data=sub{"<D:$_>"}');
    my $embedz = "```embedz\n---\ndata: a.csv\nn: 1\n---\n{{ n }}\n---\nx,y\n```\n";

    is(show($embedz),
       "<M:```><I:embedz>\n---\n<C:data: a.csv\n><C:n: 1\n>---\n<B:{{ n }}\n>---\n<D:x,y\n><M:```>\n",
       'the parts of a block of embedz');
    is(show("```{.embedz define=t}\n{{ n }}\n```\n"),
       "<M:```><I:{.embedz define=t}>\n<B:{{ n }}\n><M:```>\n",
       'a template alone is as a code block');
    is(show("```{.embedz as=t}\nx,y\n```\n\n```c\nint x;\n```\n"),
       "<M:```><I:{.embedz as=t}>\n<D:x,y\n><M:```>\n\n<M:```><I:c>\n<B:^[[36mint x;^[[0m\n><M:```>\n",
       'the data alone, and a block of a language after it');
    is(show($embedz, 'highlight=0'),
       "<M:```><I:embedz>\n<B:---\n><B:data: a.csv\n><B:n: 1\n><B:---\n><B:{{ n }}\n><B:---\n><B:x,y\n><M:```>\n",
       'highlight=0: a code block as it was');
}

done_testing;
