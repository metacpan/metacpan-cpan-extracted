use strict;
use warnings;
use utf8;
use Test::More;
use open qw(:std :encoding(utf-8));

use File::Temp qw(tempdir);

use lib '.';
use t::Util;

# image_types with mermaid: the diagrams of the fenced code blocks of
# mermaid are drawn by mermaid_command, a stub of mmdr here, and the
# rows of their images go below the closing fences.  mmdr has no
# options for the background and the scale, so the background is given
# in a file of -c, and the size of the diagram multiplied by the scale,
# which it is asked for first with --size.  Each diagram is drawn in a
# run of its own, from a .mmd file.  The stub fails on an option that
# mmdr does not have, tells 64x33.5 as the size of a diagram, writes a
# PNG of the size it is given (64x34 without), and logs its arguments
# and the file of -c.  With BAD in the code it fails, and writes an
# error with escape sequences in it.

$ENV{HOME} = my $dir = tempdir(CLEANUP => 1);
$ENV{TMPDIR} = "$dir/tmp";
mkdir "$dir/tmp";
my $cache = "$dir/tmp/mdee-mermaid-$>";

my $PH = "\x{10EEEE}";

my $log  = "$dir/log";
my $stub = "$dir/mmdr-stub";
$ENV{STUB_LOG} = $log;
{
    open my $fh, '>', $stub or die;
    print $fh "#!$^X\n", <<'STUB';
use strict;
use warnings;
my(%opt, $size);
while (@ARGV) {
    my $o = shift;
    if    ($o eq '--size')         { $size = 1 }
    elsif ($o =~ /^-[ioetcwH]$/)   { $opt{$o} = shift }
    else                           { exit 2 }
}
my $conf = '';
if (defined $opt{-c}) {
    open my $c, '<', $opt{-c} or exit 2;
    chomp($conf = do { local $/; <$c> });
}
open my $log, '>>', $ENV{STUB_LOG} or die;
print $log join(' ', map { "$_ $opt{$_}" } grep { defined $opt{$_} } qw(-i -o -e -t -w -H)),
    $size ? ' --size' : '', " conf=$conf\n";
close $log;
exit 1 if $ENV{FAIL};
$opt{-i} =~ /\.mmd$/ or exit 2;
open my $in, '<', $opt{-i} or die;
my $text = do { local $/; <$in> };
if ($text =~ /BAD/) {
    print STDERR "error: bad \e[31mdiagram\e]0;title\a\n\tat line 1\n";
    exit 1;
}
if ($size) {
    print $ENV{NOSIZE} ? "?\n" : qq({\n  "width": 64.0,\n  "height": 33.5\n}\n);
    exit 0;
}
my($w, $h) = ($opt{-w} // 64, $opt{-H} // 34);
open my $png, '>:raw', $opt{-o} or die;
print $png "\x89PNG\r\n\x1a\n", pack('N', 13), 'IHDR',
    pack('NNCCCCC', $w, $h, 8, 6, 0, 0, 0), "\0\0\0\0",
    pack('N', 0), 'IEND', "\xae\x42\x60\x82";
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
my $term = "image_term=80x24:16x34,image_tty=$tty,image_align=left,mermaid_scale=3";
my $img  = "$term,mermaid_command=$stub";

sub mdee_out {
    my($cfg, $md) = @_;
    unlink $tty;
    run("'-Mmd::config($cfg)' $md")->stdout;
}
sub plain { (my $s = shift) =~ s/\e\[[0-9;]*[mK]//g; $s }

my $doc = md('doc.md', join '',
    "# Title\n\n",
    "```mermaid\nflowchart LR\n  A[入力] --> B\n```\n\n",
    "```perl\nprint 1;\n```\n\n",
    "```mermaid\nsequenceDiagram\n  A->>B: hi\n```\n\n",
    "```mermaid\nflowchart LR\n  A[入力] --> B\n```\n\n",
    "end\n");

# without mermaid in image_types, nothing changes and nothing is drawn
{
    my $out = mdee_out("$base,image_types=png:jpeg:gif,$img", $doc);
    unlike($out, qr/$PH/, 'off: no placeholder');
    is(scalar(runs()), 0, 'off: the command is not run');
}

# the rows of the images below the closing fences; each diagram in two
# runs, for its size and for the image, which is 192x101 (64x33.5 by
# the scale 3): 12 cells wide, 3 rows high
{
    my $out = mdee_out("$base,image_types=mermaid,$img", $doc);
    my @l = split /\n/, plain($out);
    my @fence = grep { $l[$_] eq '```' } keys @l;
    is(scalar @fence, 4, 'the code blocks are kept');
    for my $i (@fence[0, 2, 3]) {
	is(scalar(grep { /$PH/ } @l[$i + 1 .. $i + 3]), 3, "three rows below the fence at line $i");
	unlike($l[$i + 4], qr/$PH/, "no more rows below the fence at line $i");
    }
    unlike($l[$fence[1] + 1], qr/$PH/, 'no rows below a code block of perl');
    ok(-s $tty, 'the data of the images is sent');
    my @runs = runs();
    is(scalar @runs, 4, 'two runs for each diagram, the same one once');
    is(scalar(grep { /-i \S+\.mmd / } @runs), 4, 'from a .mmd file each');
    is(scalar(grep { / --size / } @runs), 2, 'the size is asked for');
    my($draw) = grep { !/ --size / } @runs;
    like($draw, qr/-e png -t default -w 192 -H 101 /, 'the default theme, and the size by the scale 3');
    like($draw, qr/conf=\{"themeVariables":\{"background":"white"\}\}$/, 'the background in the file of -c');
    is(scalar(() = glob "$cache/*.png"), 2, 'two diagrams are kept');
    is(scalar(grep { !/\.png$/ } glob "$cache/*"), 0, 'no temporary file is left');
    is((stat $cache)[2] & 0777, 0700, 'the cache is private to the user');
}

# drawn once: the second time comes from the cache
{
    unlink $log;
    my $out = mdee_out("$base,image_types=mermaid,$img", $doc);
    is(scalar(() = plain($out) =~ /^$PH/mg), 9, 'cache: the rows are there');
    is(scalar(runs()), 0, 'cache: the command is not run');
}

# the same diagram in another file comes from the cache as well
{
    unlink $log;
    my $md = md("another.md", "# Another\n\ntext\n\n```mermaid\nflowchart LR\n  A[入力] --> B\n```\n");
    like(mdee_out("$base,image_types=mermaid,$img", $md), qr/$PH/, "another file: the diagram is shown");
    is(scalar(runs()), 0, "another file: the command is not run");
}

# the dark mode, and the look by the config: drawn again
{
    unlink $log;
    mdee_out("mode=dark,image_types=mermaid,$img", $doc);
    my($draw) = grep { !/ --size / } runs();
    like($draw // '', qr/-t dark .*"background":"#0d1117"/, 'the dark theme on the dark background');
    unlink $log;
    mdee_out("$base,image_types=mermaid,$img,mermaid_theme=forest,mermaid_background=#fff,mermaid_scale=2", $doc);
    ($draw) = grep { !/ --size / } runs();
    like($draw // '', qr/-t forest -w 128 -H 67 .*"background":"#fff"/, 'mermaid_theme, mermaid_background, mermaid_scale');
}

# the scale is 1.5 by default: 96x51 (64x33.5 multiplied)
{
    unlink $log;
    mdee_out("$base,image_types=mermaid,image_term=80x24:16x34,image_tty=$tty,mermaid_command=$stub", $doc);
    my($draw) = grep { !/ --size / } runs();
    like($draw // "", qr/ -w 96 -H 51 /, "the scale 1.5 by default");
}

# with the scale 1 the size is not asked for
{
    unlink $log;
    mdee_out("$base,image_types=mermaid,$img,mermaid_scale=1", $doc);
    my @runs = runs();
    is(scalar @runs, 2, 'scale 1: one run for each diagram');
    unlike($runs[0], qr/ -w | --size /, 'scale 1: no size');
}

# a size that is not told: the diagram is drawn in its own size
{
    unlink $log;
    local $ENV{NOSIZE} = 1;
    my $md = md('nosize.md', "```mermaid\ngraph TD\n  N1 --> N2\n```\n");
    my $out = mdee_out("$base,image_types=mermaid,$img", $md);
    like($out, qr/$PH/, 'no size: drawn');
    my($draw) = grep { !/ --size / } runs();
    unlike($draw, qr/ -w /, 'no size: no -w');
}

# the command with -c of its own is given no other
{
    unlink $log;
    my $own = md('own.json', qq({"themeVariables":{"background":"#123456"}}\n));
    my $md = md('own.md', "```mermaid\ngraph TD\n  O1 --> O2\n```\n");
    my $out = mdee_out("$base,image_types=mermaid,$term,mermaid_command=$stub -c $own", $md);
    like($out, qr/$PH/, 'own -c: drawn');
    is(scalar(grep { !/#123456/ } runs()), 0, 'own -c: the file of the command is used');
}

# the command with a width of its own is not asked for the size
{
    unlink $log;
    my $md = md('width.md', "```mermaid\ngraph TD\n  W1 --> W2\n```\n");
    mdee_out("$base,image_types=mermaid,$term,mermaid_command=$stub -w 320", $md);
    my @runs = runs();
    is(scalar @runs, 1, 'own -w: one run');
    like($runs[0], qr/ -w 320 conf=/, 'own -w: the width of the command, and no -H');
}

# a command with a space in its path, quoted
{
    mkdir "$dir/with space";
    symlink $stub, "$dir/with space/mmdr" or die;
    my $md = md('space.md', "```mermaid\ngraph TD\n  S --> T\n```\n");
    my $out = mdee_out("$base,image_types=mermaid,$term,mermaid_command=\"$dir/with space/mmdr\"", $md);
    like($out, qr/$PH/, 'a quoted path with a space');
}

# a diagram that fails is not shown, the other is, and it is tried
# again the next time
{
    unlink $log;
    my $md = md('bad.md', join '',
	"```mermaid\nBAD\n```\n\n",
	"```mermaid\ngraph TD\n  G1 --> G2\n```\n");
    my $out = mdee_out("$base,image_types=mermaid,$img", $md);
    is(scalar(() = plain($out) =~ /^$PH/mg), 3, 'bad: the other diagram is shown');
    is(scalar(grep { -z } glob "$cache/*.png"), 0, 'bad: nothing is kept for it');
    # what the command said, below the closing fence, in a shadow box
    # as wide as the terminal with the name of the command on its top,
    # in the color of message, without the sequences of the command
    my @l = split /\n/, $out;
    my($fence) = grep { plain($l[$_]) eq '```' } 0 .. $#l;
    my @box = map { plain($_) } @l[$fence + 1 .. $fence + 4];
    like($box[0], qr/^\x{250C}\x{2500} mmdr-stub \x{2500}+\x{2510} $/, 'bad: the name on the top of the box');
    like($box[1], qr/^\x{2502} error: bad diagram +\x{2590}\x{258C}$/, 'bad: the message in the box');
    like($box[2], qr/^\x{2502} +at line 1 +\x{2590}\x{258C}$/, 'bad: its second line');
    like($box[3], qr/^\x{2514}\x{2584}+\x{259F}\x{258C}$/, 'bad: the bottom with the shadow');
    is(length $box[1], 80, 'bad: as wide as the terminal');
    like($l[$fence + 1], qr/^\e\[31m/, 'bad: in the color of message');
    unlike($out, qr/\e\[31mdiagram|\e\]0;/, 'bad: no sequences of the command');
    # kept in one pane: the lines of the box are joined by GS
    my @g = split /\n/, mdee_out("$base,image_types=mermaid,$img,intact=image", $md);
    my($gs) = grep { /mmdr-stub/ } @g;
    is(scalar(() = $gs =~ /\x1D/g), 3, 'bad: intact=image joins the lines of the box');
    unlink $log;
    mdee_out("$base,image_types=mermaid,$img", $md);
    ok(scalar(runs()) > 0, 'bad: tried again');
}

# a command given which is not there is told below the diagram; the
# default one which is not there says nothing, and nor does one which
# fails without a word
{
    my $md = md('none.md', "```mermaid\nBAD\n```\n");
    my $out = mdee_out("$base,image_types=mermaid,$term,mermaid_command=$dir/no-such-command", $md);
    my @l = split /\n/, $out;
    my($fence) = grep { plain($l[$_]) eq '```' } 0 .. $#l;
    my @box = map { plain($_) } @l[$fence + 1 .. $fence + 2];
    like($box[0], qr/^\x{250C}\x{2500} no-such-command \x{2500}+\x{2510} $/, 'no command given: its name on the box');
    like($box[1], qr/^\x{2502} not found +\x{2590}\x{258C}$/, 'no command given: not found');
    require App::Greple::md::Mermaid;
    {
	local $ENV{PATH} = "$dir/none";
	no warnings 'once';
	local $App::Greple::md::Mermaid::COMMAND;
	my @errors;
	my @f = App::Greple::md::Mermaid::diagram_files(
	    codes => [ "graph TD\n  N1 --> N2\n" ], errors => \@errors);
	ok(!defined $f[0] && !@errors, 'no default command: nothing, and nothing said');
    }
    local $ENV{FAIL} = 1;
    $out = mdee_out("$base,image_types=mermaid,$img", md('silent.md', "```mermaid\ngraph TD\n  S1 --> S2\n```\n"));
    is(plain($out), "```mermaid\ngraph TD\n  S1 --> S2\n```\n", 'failed without a word: the code alone');
}

# with refill, the paragraph below a message is joined and folded
SKIP: {
    require App::Greple::md::Blocks;
    App::Greple::md::Blocks::available() or skip 'no parser for refill', 1;
    my $md = md('refill-bad.md', join '',
	"```mermaid\nBAD\n```\n\n",
	"aaaa bbbb cccc\ndddd eeee ffff\n\nend\n");
    my $out = mdee_out("$base,image_types=mermaid,$img,refill=1,fold=1,fold_width=10", $md);
    my @text = grep { /^[a-f]{4}/ } split /\n/, plain($out);
    is_deeply([ map { s/\h+$//r } @text ], [ 'aaaa bbbb', 'cccc dddd', 'eeee ffff' ],
	      'refill: the paragraph below a message is joined and folded');
}

# the class .mermaid in the attributes of pandoc, as pandoc-plot takes
# it, with or without other attributes before and after it; not a
# class which only begins with mermaid, nor a word in a string
{
    my $md = md('pandoc.md', join '',
	"```{.mermaid caption=\"図\" #fig:a width=100%}\ngraph TD\n  P1 --> P2\n```\n\n",
	"``` { #fig:b .mermaid }\ngraph TD\n  P3 --> P4\n```\n\n",
	"```{.mermaidx}\ngraph TD\n  P5 --> P6\n```\n\n",
	"```{.python caption=\"a .mermaid\"}\nprint(1)\n```\n");
    my @l = split /\n/, plain(mdee_out("$base,image_types=mermaid,$img", $md));
    my @after = map { $l[$_ + 1] // '' } grep { $l[$_] eq '```' } 0 .. $#l;
    is_deeply([ map { /^$PH/ ? 1 : 0 } @after ], [ 1, 1, 0, 0 ],
	      'pandoc: {.mermaid ...} drawn, {.mermaidx} and a string not');
}

# a block of mermaid inside an HTML comment is not drawn
{
    unlink $log;
    my $md = md('comment.md', "<!--\n```mermaid\ngraph TD\n  E --> F\n```\n-->\n\ntext\n");
    my $out = mdee_out("$base,image_types=mermaid,$img", $md);
    unlike($out, qr/$PH/, 'comment: not drawn');
    is(scalar(runs()), 0, 'comment: the command is not run');
}

# a <!-- inside a code block starts no comment
{
    my $md = md('incode.md', join '',
	"```html\n<!-- start\n```\n\n",
	"```mermaid\ngraph TD\n  I --> J\n```\n\n",
	"<!-- real -->\n");
    like(mdee_out("$base,image_types=mermaid,$img", $md), qr/$PH/, 'a <!-- in a code block hides no diagram');
}

# intact=image: the rows are joined by GS, below the closing fence
{
    my $out = mdee_out("$base,image_types=mermaid,$img,intact=image", $doc);
    my @l = split /\n/, plain($out);
    my @line = grep { /$PH/ } @l;
    is(scalar @line, 3, 'intact=image: one line for each diagram');
    like($line[0], qr/^(?:[^\x1D]*$PH[^\x1D]*\x1D){2}[^\x1D]*$PH[^\x1D]*$/, 'intact=image: three rows joined by GS');
    my($i) = grep { $l[$_] =~ /$PH/ } keys @l;
    is($l[$i - 1], '```', 'intact=image: the closing fence is a line of its own');
}

# with refill, the paragraph below a diagram is joined and folded, and
# the rows are not folded
SKIP: {
    require App::Greple::md::Blocks;
    App::Greple::md::Blocks::available() or skip 'no parser for refill', 2;
    my $md = md('refill.md', join '',
	"```mermaid\nflowchart LR\n  A[入力] --> B\n```\n\n",
	"aaaa bbbb cccc\ndddd eeee ffff\n\nend\n");
    my $out = mdee_out("$base,image_types=mermaid,$img,refill=1,fold=1,fold_width=10,image_width=100%", $md);
    my @l = split /\n/, plain($out);
    my @text = grep { /[a-f]{4}/ } @l;
    is_deeply([ map { s/\h+$//r } @text ], [ 'aaaa bbbb', 'cccc dddd', 'eeee ffff' ],
	      'refill: the paragraph below the diagram is joined and folded');
    # 12 cells reduced to the fold width
    is(scalar(grep { /$PH/ && !/^(?:$PH.{2}){10}$/ } @l), 0, 'refill: the rows are not folded');
}

# a paragraph above a diagram stays where it is: the rows are counted
# from the line of the closing fence
SKIP: {
    App::Greple::md::Blocks::available() or skip 'no parser for refill', 1;
    my $md = md('above.md', join '',
	"# Title\n\n",
	"aaaa bbbb cccc\ndddd eeee ffff\n\n",
	"```mermaid\nflowchart LR\n  A[入力] --> B\n```\n\nend\n");
    my $out = mdee_out("$base,image_types=mermaid,$img,refill=1,fold=1,fold_width=10", $md);
    my @text = grep { /[a-f]{4}/ } split /\n/, plain($out);
    is_deeply([ map { s/\h+$//r } @text ], [ 'aaaa bbbb', 'cccc dddd', 'eeee ffff' ],
	      'refill: the paragraph above the diagram is joined and folded');
}

# diagram_source=0: the rows in place of the code block of a diagram,
# below the type in an empty box when the source says nothing more;
# the code of one that cannot be drawn, and of other languages, stays
{
    my $md = md('nosource.md', join '',
	"```mermaid\nflowchart LR\n  A[入力] --> B\n```\n\n",
	"```perl\nprint 1;\n```\n\n",
	"```mermaid\nBAD\n```\n\nend\n");
    my $out = mdee_out("$base,image_types=mermaid,$img,diagram_source=0", $md);
    my @l = split /\n/, plain($out);
    like($l[0], qr/^\x{250C}\x{2500} mermaid \x{2500}+\x{2510}$/, 'diagram_source=0: the type on the top of an empty box');
    like($l[1], qr/^\x{2514}\x{2500}+\x{2518}$/, 'diagram_source=0: its bottom on the next line');
    is(scalar(grep { /$PH/ } @l[2 .. 4]), 3, 'diagram_source=0: the rows below it');
    unlike(plain($out), qr/flowchart/, 'diagram_source=0: no code of the diagram drawn');
    like(plain($out), qr/print 1;/, 'diagram_source=0: the code of perl stays');
    like(plain($out), qr/BAD/, 'diagram_source=0: the code of a diagram not drawn stays');
    like(plain($out), qr/mmdr-stub/, 'diagram_source=0: with its message');
    # kept in one pane: the note and the rows are each one line,
    # joined by GS, apart from each other
    my @g = split /\n/, plain(mdee_out("$base,image_types=mermaid,$img,diagram_source=0,intact=image", $md));
    like($g[0], qr/^\x{250C}\x{2500} mermaid [^\x1D]*\x1D[^\x1D]*\x{2518}$/, 'diagram_source=0: intact=image joins the lines of the note by GS');
    like($g[1], qr/^(?:[^\x1D]*$PH[^\x1D]*\x1D){2}[^\x1D]*$PH[^\x1D]*$/, 'diagram_source=0: and the rows, on the next line');
    is($g[2], '', 'diagram_source=0: the blank line after the block follows');
}

# diagram_source=0: the note of what only the source says, in place of
# the source, above the rows: accTitle and accDescr of Mermaid, or the
# caption of pandoc, in a box with the type on its top
{
    my $md = md('note.md', join '',
	"```mermaid\nflowchart LR\n  accTitle: The flow\n  accDescr {\n    from A\n    to B\n  }\n  A --> B\n```\n\n",
	"```{.mermaid #fig:x caption=\"By pandoc\"}\nflowchart LR\n  C --> D\n```\n\nend\n");
    my @l = split /\n/, plain(mdee_out("$base,image_types=mermaid,$img,diagram_source=0", $md));
    like($l[0], qr/^\x{250C}\x{2500} mermaid \x{2500}+\x{2510}$/, 'note: the type on the top of the box');
    is_deeply([ map { s/^\x{2502} | +\x{2502}$//gr } @l[1 .. 3] ], [ 'The flow', 'from A', 'to B' ],
	      'note: accTitle and the lines of accDescr');
    like($l[4], qr/^\x{2514}\x{2500}+\x{2518}$/, 'note: the bottom of the box');
    is(scalar(grep { /$PH/ } @l[5 .. 7]), 3, 'note: the rows below it');
    my($i) = grep { $l[$_] =~ /By pandoc/ } keys @l;
    ok($i, 'note: the caption of pandoc');
    like($l[$i - 1], qr/\x{2500} mermaid \x{2500}/, 'note: the type, not the attributes, on the top');
    unlike(join("\n", @l), qr/fig:x|accTitle/, 'note: no code');
    my @n = split /\n/, plain(mdee_out("$base,image_types=mermaid,$img,diagram_source=0,note.source=none", $md));
    is($n[0] =~ s/\h+$//r, 'The flow', 'note.source=none: the lines without a box');
    like(plain(mdee_out("$base,image_types=mermaid,$img,diagram_source=0,note.source=none",
			md('nonote.md', "```mermaid\nflowchart LR\n  A --> B\n```\n"))),
	 qr/^$PH/, 'note.source=none: nothing above the rows when the source says nothing');
    # the code is shown, and no note, when the source is shown
    my $src = plain(mdee_out("$base,image_types=mermaid,$img", $md));
    like($src, qr/accTitle: The flow/, 'note: none with the source shown');
    unlike($src, qr/ mermaid \x{2500}/, 'note: no box with the source shown');
}

# with refill, the paragraphs above and below a diagram drawn without
# its code are joined and folded: the lines below are counted up by
# the rows and the note, and down by the lines of the block
SKIP: {
    App::Greple::md::Blocks::available() or skip 'no parser for refill', 2;
    my $md = md('refill-nosource.md', join '',
	"aaaa bbbb cccc\ndddd eeee ffff\n\n",
	"```mermaid\nflowchart LR\n  accTitle: the flow\n  A[入力] --> B\n  B --> C\n  C --> D\n```\n\n",
	"gggg hhhh iiii\njjjj kkkk llll\n\nend\n");
    for my $intact ('', ',intact=image') {
	my $out = mdee_out("$base,image_types=mermaid,$img,diagram_source=0,refill=1,fold=1,fold_width=10$intact", $md);
	my @text = grep { /[a-l]{4}/ } split /\n/, plain($out);
	is_deeply([ map { s/\h+$//r } @text ],
		  [ 'aaaa bbbb', 'cccc dddd', 'eeee ffff', 'gggg hhhh', 'iiii jjjj', 'kkkk llll' ],
		  "diagram_source=0: refill above and below the diagram$intact");
    }
}

# an unwritable cache: the text is shown, without the diagram
SKIP: {
    skip 'root can write anywhere', 2 if $> == 0;
    local $ENV{TMPDIR} = "$dir/ro";
    mkdir "$dir/ro"; mkdir "$dir/ro/mdee-mermaid-$>";
    chmod 0500, "$dir/ro/mdee-mermaid-$>";
    my $md = md('ro.md', "```mermaid\ngraph TD\n  R --> O\n```\n\nafter\n");
    my $out = mdee_out("$base,image_types=mermaid,$img", $md);
    like($out, qr/after/, 'unwritable cache: the text is shown');
    unlike($out, qr/$PH/, 'unwritable cache: no diagram');
    chmod 0700, "$dir/ro/mdee-mermaid-$>";
}

# in a shared /tmp, a symbolic link in place of the directory is not
# used, and the files that the system has cleaned up are drawn again
{
    local $ENV{TMPDIR} = "$dir/link";
    mkdir "$dir/link"; mkdir "$dir/other";
    symlink "$dir/other", "$dir/link/mdee-mermaid-$>" or die;
    my $md = md("link.md", "```mermaid\ngraph TD\n  L --> K\n```\n");
    unlike(mdee_out("$base,image_types=mermaid,$img", $md), qr/$PH/, "a symbolic link: no diagram");
    is(scalar(() = glob "$dir/other/*"), 0, "a symbolic link: nothing is written there");
}
{
    unlink glob "$cache/*.png";
    unlink $log;
    my $out = mdee_out("$base,image_types=mermaid,$img", $doc);
    is(scalar(() = plain($out) =~ /^$PH/mg), 9, "cleaned up: the rows are there");
    ok(scalar(runs()) > 0, "cleaned up: drawn again");
}

done_testing;
