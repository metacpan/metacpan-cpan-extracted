use strict;
use warnings;
use utf8;
use Test::More;
use open qw(:std :encoding(utf-8));

use File::Temp qw(tempdir);
use MIME::Base64 qw(encode_base64);

use lib '.';
use t::Util;

# image_types=png:jpeg:gif: a line which is an image and nothing else is followed
# by the rows of the image, drawn by the Unicode placeholders of the
# kitty graphics protocol: U+10EEEE with the row and the column as
# combining characters, and the id of the image as the color.  The
# data of the image goes to the terminal (image_tty) by APC.  The size
# of the terminal is given by image_term here, as there is none.

$ENV{HOME} = my $dir = tempdir(CLEANUP => 1);

my $PH = "\x{10EEEE}";
# the first of the combining characters for row and column numbers
my @D = map { chr hex } qw(0305 030D 030E 0310 0312);

# a PNG which says it is W x H: only its header is read
sub png {
    my($file, $w, $h) = @_;
    open my $fh, '>:raw', $file or die;
    print $fh "\x89PNG\r\n\x1a\n", pack('N', 13), 'IHDR',
	pack('NNCCCCC', $w, $h, 8, 6, 0, 0, 0), "\0\0\0\0",
	pack('N', 0), 'IEND', "\xae\x42\x60\x82";
    close $fh;
}
png("$dir/a.png", 64, 68);	# 4 cells wide, 2 rows high in 16x34 cells

sub md {
    my($name, $text) = @_;
    open my $fh, '>:encoding(utf-8)', "$dir/$name" or die;
    print $fh $text;
    close $fh;
    "$dir/$name";
}

my $tty = "$dir/tty";
my $base = 'mode=light';
my $img  = "image_types=png:jpeg:gif,image_term=80x24:16x34,image_tty=$tty,image_align=left";

sub mdee_out {
    my($cfg, $md) = @_;
    unlink $tty;
    run("'-Mmd::config($cfg)' $md")->stdout;
}
sub sent { open my $fh, '<:raw', $tty or return ''; local $/; <$fh> }

my $doc = md('doc.md', "# Title\n\n![logo](a.png)\n\ntext with ![inline](a.png) in it\n\nend\n");

# without image_types, nothing changes
{
    my $off = mdee_out($base, $doc);
    unlike($off, qr/$PH/, 'off: no placeholder');
    is(sent(), '', 'off: nothing sent');
    is(mdee_out("$base,image_types=,image_term=80x24:16x34,image_tty=$tty", $doc), $off,
       'off: the output is the same with the other image parameters');
}

# the rows of the image
{
    my $out = mdee_out("$base,$img", $doc);
    my @l = split /\n/, $out;
    my($i) = grep { $l[$_] =~ /logo/ } keys @l;
    ok(defined $i, 'the line of the image is kept');
    my @rows = @l[$i + 1, $i + 2];
    my($color) = $rows[0] =~ /^(\e\[38;2;\d+;\d+;\d+m)/;
    ok($color, 'a row has the id of the image as its color');
    for my $r (0, 1) {
	(my $cells = $rows[$r]) =~ s/\e\[[0-9;]*m//g;
	is($cells, join('', map { $PH . $D[$r] . $D[$_] } 0 .. 3), "row $r: 4 cells with row and column");
    }
    unlike($l[$i + 3] // '', qr/$PH/, 'two rows, no more');
    is(scalar(() = $out =~ /$PH/g), 8, 'the inline image has no rows');

    my($r, $g, $b) = $color =~ /(\d+);(\d+);(\d+)m/;
    my $id = ($r << 16) | ($g << 8) | $b;
    my $sent = sent();
    like($sent, qr/^\e_Ga=T,U=1,i=$id,f=100,q=2,c=4,r=2,m=0;/, 'the image is sent with its id and size');
    open my $fh, '<:raw', "$dir/a.png" or die;
    my $data = encode_base64(do { local $/; <$fh> }, '');
    like($sent, qr/;\Q$data\E\e\\$/, 'the data of the image is sent');
}

# image_align: an image is put in the middle of the fold width, or of
# the terminal width, by default
{
    my $center = "image_types=png,image_term=80x24:16x34,image_tty=$tty";
    my $rows = sub { grep { /$PH/ } split /\n/, mdee_out("$base,$center,$_[0]", $doc) };
    my @rows = $rows->('mode=light');
    is(scalar @rows, 2, 'center: two rows');
    like($_, qr/^ {38}\e\[38;2;/, 'center: in the middle of the terminal width') for @rows;
    like(($rows->('fold=1,fold_width=20'))[0], qr/^ {8}\e\[38;2;/, 'center: in the middle of the fold width');
    like(($rows->('fold=1,fold_width=20,image_room=4'))[0], qr/^ {10}\e\[38;2;/, 'center: image_room, the room at the right of the fold width');
    like(($rows->('image_align=left'))[0], qr/^\e\[38;2;/, 'left: at the left end');
    my $r = run("'-Mmd::config($base,$center,image_align=right)' $doc");
    isnt($r->status, 0, 'an unknown image_align dies');
}

# image_width: a large image takes up to 90% of the fold width, or of
# the terminal width, by default, and is put in the middle of the whole;
# a small one keeps its size.  wide.png is 100 cells wide in 16x34.
{
    png("$dir/wide.png", 1600, 340);
    my $wide = md('wide.md', "![wide](wide.png)\n");
    my $term = "image_types=png,image_term=80x24:16x34,image_tty=$tty";
    my $cols = sub {
	my @r = grep { /$PH/ } split /\n/, mdee_out("$base,$term,$_[0]", $_[1] // $wide);
	[ scalar(() = ($r[0] // '') =~ /$PH/g), ($r[0] // '') =~ /^( *)/ ? length $1 : 0 ];
    };
    is_deeply($cols->('mode=light'), [ 72, 4 ], 'image_width: 90% of the terminal by default, in the middle');
    is_deeply($cols->('fold=1,fold_width=60'), [ 54, 3 ], 'image_width: 90% of the fold width');
    is_deeply($cols->('image_width=100%'), [ 80, 0 ], 'image_width=100%: the whole width');
    is_deeply($cols->('image_width=50'), [ 50, 15 ], 'image_width=50: columns');
    is_deeply($cols->('mode=light', $doc), [ 4, 38 ], 'image_width: a small image keeps its size');
    my $r = run("'-Mmd::config($base,$term,image_width=wide)' $wide");
    isnt($r->status, 0, 'an unknown image_width dies');
}

# image_osc=1: each row tells the file of the image, for ansi2pdf
{
    unlike(mdee_out("$base,$img", $doc), qr/\e\]7771;/, 'no OSC by default');
    my @rows = grep { /$PH/ } split /\n/, mdee_out("$base,$img,image_osc=1", $doc);
    is(scalar @rows, 2, 'image_osc=1: two rows');
    like($_, qr/^\e\]7771;i=\d+,c=4,r=2;\Q$dir\E\/a\.png\e\\/, 'image_osc=1: a row begins with the OSC')
	for @rows;
}

# intact=image: the line of the image and its rows are joined by GS,
# for ansicolumn --intact to keep them in one pane
{
    my $out = mdee_out("$base,$img,intact=image", $doc);
    my($line) = grep { /logo/ } split /\n/, $out;
    my @part = split /\x1D/, $line, -1;
    is(scalar @part, 3, 'intact=image: the line and two rows in one line');
    like($part[1], qr/$PH/, 'intact=image: the rows follow');
}

# image_source=0: the rows in place of the line of the image; a missing
# file and an inline image stay as they are
{
    my $md = md('nosource.md', "![logo](a.png)\n\n<p><img src=\"a.png\"></p>\n\n![none](missing.png)\n\ntext with ![inline](a.png) in it\n");
    my @l = split /\n/, mdee_out("$base,$img,image_source=0", $md) =~ s/\e\[[0-9;]*m//gr;
    like($l[0], qr/^$PH/, 'image_source=0: the rows from the first line');
    unlike(join("\n", @l), qr/logo|<img/, 'image_source=0: no line of the image');
    like($l[3], qr/^$PH/, 'image_source=0: an HTML <img> too');
    like(join("\n", @l), qr/missing\.png/, 'image_source=0: a missing file stays');
    like(join("\n", @l), qr/inline/, 'image_source=0: an inline image stays');
    my @g = split /\n/, mdee_out("$base,$img,image_source=0,intact=image", $md) =~ s/\e\[[0-9;]*m//gr;
    like($g[0], qr/^$PH[^\x1D]*\x1D$PH[^\x1D]*$/, 'image_source=0: intact=image joins the rows by GS');
    is($g[1], '', 'image_source=0: the blank line after the image follows');
}

# what is not shown
{
    my $other = md('other.md', join "\n",
		   '![none](missing.png)', '',
		   '![web](https://example.com/a.png)', '',
		   '```', '![code](a.png)', '```', '');
    my $out = mdee_out("$base,$img", $other);
    unlike($out, qr/$PH/, 'a missing file, a URL and a code block: no image');
    is(sent(), '', 'nothing sent for them');
}

# an image whose file is not found is in the color of image_missing
# (red), for the author to see, with images shown or not; a URL, a
# file which is there and a code span are not
{
    my $RED = qr/\e\[31;3m/;
    my $md = md('missing.md', join "\n",
		'![none](missing.png) and ![logo](a.png)', '',
		'[![badge](gone.png)](https://example.com/)', '',
		'![web](https://example.com/a.png) and `![code](missing.png)`', '');
    for my $cfg ($base, "$base,$img") {
	my @l = grep { /\S/ } split /\n/, mdee_out($cfg, $md);
	my $with = $cfg eq $base ? 'no images' : 'images';
	is(scalar(() = $l[0] =~ /$RED/g), 2, "$with: a missing file in red, ! and the text");
	like($l[0], qr/$RED\x{21}.*\e\[3m\x{21}/, "$with: the file which is there is not");
	is(scalar(() = $l[1] =~ /$RED/g), 2, "$with: an image as a link");
	unlike($l[2], $RED, "$with: a URL and a code span are not looked at");
    }
    # the text from the standard input has no directory
    my $stdin = greple("'-Mmd::config($base)'")->setstdin("![none](missing.png)\n")->run;
    unlike($stdin->stdout, $RED, 'the standard input: not looked at');
}

# an image which is not a PNG, by its content, is not taken as one
{
    open my $fh, '>', "$dir/fake.png" or die;
    print $fh "not an image\n";
    close $fh;
    my $out = mdee_out("$base,$img", md('fake.md', "![fake](fake.png)\n"));
    unlike($out, qr/$PH/, 'not an image: no rows');
}

# the HTML <img> of a README made from POD, and an image as a link
{
    my $out = mdee_out("$base,$img", md('html.md', join "\n",
	'<p><img src="a.png"></p>', '',
	'[![badge](a.png)](https://example.com/)', ''));
    is(scalar(() = $out =~ /$PH/g), 16, 'HTML <img> and a linked image: both shown');
}

# the width and height of an HTML <img> are its size in points, as a
# browser shows it: a pixel of the 16x34 cell to a point (64x68 is
# 4x2 cells without them).  Text::ANSI::Image 0.05 takes the size so.
SKIP: {
    require Text::ANSI::Image;
    eval { Text::ANSI::Image->VERSION('0.05') }
	or skip 'Text::ANSI::Image 0.05 is needed for the size of <img>', 6;
    my $cells = sub {
	my $out = mdee_out("$base,$img", md('size.md', "$_[0]\n"));
	my @r = grep { /$PH/ } split /\n/, $out;
	[ scalar(() = ($r[0] // '') =~ /$PH/g), scalar @r ];
    };
    is_deeply($cells->('<img src="a.png" width="128">'), [ 8, 4 ], '<img width>: 128 points, twice the pixels');
    is_deeply($cells->('<img src="a.png" height="34">'), [ 2, 1 ], '<img height>: the width by the ratio');
    is_deeply($cells->(q(<img width='32px' src="a.png">)), [ 2, 1 ], '<img width="32px">, in single quotes');
    is_deeply($cells->('<img src="a.png" width="50%">'), [ 4, 2 ], '<img width="50%">: not taken');
    is_deeply($cells->('<img src="a.png" data-width="64">'), [ 4, 2 ], 'data-width: not taken');
    is_deeply($cells->('![logo](a.png)'), [ 4, 2 ], 'a Markdown image: the pixels of the image');
}

# only the types in image_types are shown
{
    my $md = md('types.md', "![png](a.png)\n");
    unlike(mdee_out("$base,image_types=jpeg:gif,image_term=80x24:16x34,image_tty=$tty", $md),
	   qr/$PH/, 'a PNG is not shown without png in image_types');
    is(sent(), '', 'nothing sent for it');
    like(mdee_out("$base,image_types=png,image_term=80x24:16x34,image_tty=$tty", $md),
	 qr/$PH/, 'a PNG is shown with png alone');
}

# the HTML tags of a shown image are in code_info, as the info string
# of a code fence
{
    my $md = md('tag.md', join "\n",
	'<p><img src="a.png"></p>', '', '<p><img src="missing.png"></p>', '',
	'```{.note}', 'x', '```', '');
    my @l = split /\n/, mdee_out("$base,$img", $md);
    my($fence) = map { /^\e\[[0-9;]*m```\e\[m(?:\e\[K)?(\e\[[0-9;]*m)\{\.note\}/ } @l;
    my($shown) = grep { /a\.png/ } @l;
    my($missing) = grep { /missing\.png/ } @l;
    ok($fence, 'the info string has a color');
    like($shown, qr/^\Q$fence\E<p><img/, 'shown: the tags in the color of the info string');
    like($missing, qr/^<p><img/, 'not shown: the tags as they are');
}

# so is the line of a Markdown image which is shown, as it is written
{
    my $md = md('mdtag.md', join "\n",
	'![logo](a.png)', '', '[![badge](a.png)](https://example.com/)', '',
	'![none](missing.png)', '', '```{.note}', 'x', '```', '');
    my @l = split /\n/, mdee_out("$base,$img", $md);
    my($fence) = map { /^\e\[[0-9;]*m```\e\[m(?:\e\[K)?(\e\[[0-9;]*m)\{\.note\}/ } @l;
    my($logo)  = grep { /logo/ } @l;
    my($badge) = grep { /badge/ } @l;
    my($none)  = grep { /none/ } @l;
    like($logo, qr/^\Q$fence\E!\[logo\]\(a\.png\)\e\[m/, 'shown: the Markdown image in the color of the info string');
    like($badge, qr/^\Q$fence\E\[!\[badge\]\(a\.png\)\]\(https:\/\/example\.com\/\)/,
	 'shown: an image in a link too');
    unlike($none, qr/^\Q$fence\E/, 'not shown: the Markdown image as before');
}

# rows are limited by image_rows: the width goes down with them
{
    png("$dir/tall.png", 16, 340);	# 1 cell wide, 10 rows high
    my $out = mdee_out("$base,$img,image_rows=3", md('tall.md', "![tall](tall.png)\n"));
    my @rows = grep { /$PH/ } split /\n/, $out;
    is(scalar @rows, 3, 'image_rows: no more rows than given');
}

# with refill, the paragraph below an image is joined and folded, and
# the rows of the image are not folded
SKIP: {
    require App::Greple::md::Blocks;
    App::Greple::md::Blocks::available() or skip 'no parser for refill', 5;
    # three rows: with two, a wrong line number would hit the paragraph by chance
    png("$dir/three.png", 64, 102);
    my $md = md('refill.md', "![logo](three.png)\n\naaaa bbbb cccc\ndddd eeee ffff\n\nend\n");
    my $out = mdee_out("$base,$img,refill=1,fold=1,fold_width=10", $md);
    (my $plain = $out) =~ s/\e\[[0-9;]*m//g;
    my @l = split /\n/, $plain;
    my @text = grep { /[a-f]{4}/ } @l;
    is_deeply([ map { s/\h+$//r } @text ], [ 'aaaa bbbb', 'cccc dddd', 'eeee ffff' ],
	      'refill: the paragraph below the image is joined and folded');
    is(scalar(grep { /$PH/ } @l), 3, 'refill: the rows of the image stay');
    is(scalar(grep { /$PH/ && !/^(?:$PH.{2}){4}$/ } @l), 0, 'refill: the rows are not folded');
    for my $intact ('', ',intact=image') {
	my $out = mdee_out("$base,$img,image_source=0,refill=1,fold=1,fold_width=10$intact", $md);
	(my $plain = $out) =~ s/\e\[[0-9;]*m//g;
	my @text = grep { /[a-f]{4}/ } split /\n/, $plain;
	is_deeply([ map { s/\h+$//r } @text ], [ 'aaaa bbbb', 'cccc dddd', 'eeee ffff' ],
		  "image_source=0: refill below the image$intact");
    }
}

# a paragraph between a code block and an image stays where it is:
# the line of the image is counted in the text before the code block
# is made one line
SKIP: {
    App::Greple::md::Blocks::available() or skip 'no parser for refill', 1;
    png("$dir/three.png", 64, 102);
    my $md = md('code.md', "```\n1\n2\n3\n4\n5\n6\n```\n\naaaa bbbb cccc\ndddd eeee ffff\n\n![logo](three.png)\n\nend\n");
    my $out = mdee_out("$base,$img,refill=1,fold=1,fold_width=10", $md);
    (my $plain = $out) =~ s/\e\[[0-9;]*m//g;
    my @text = grep { /[a-f]{4}/ } split /\n/, $plain;
    is_deeply([ map { s/\h+$//r } @text ], [ 'aaaa bbbb', 'cccc dddd', 'eeee ffff' ],
	      'refill: the paragraph after a code block and above an image is folded');
}

# an image on GitHub of the repository of the file is the file in it
{
    my $repo = "$dir/repo";
    mkdir $repo; mkdir "$repo/images";
    png("$repo/images/b.png", 32, 34);
    system(qw(git -C), $repo, qw(init -q)) == 0 or plan skip_all => 'git is not available';
    system(qw(git -C), $repo, qw(remote add origin https://github.com/owner/repo.git)) == 0 or die;
    my $md = "$repo/README.md";
    open my $fh, '>', $md or die;
    print $fh join "\n",
	'![b](https://raw.githubusercontent.com/owner/repo/main/images/b.png)', '',
	'![c](https://github.com/owner/repo/blob/main/images/b.png?raw=true)', '',
	'![d](https://raw.githubusercontent.com/other/repo/main/images/b.png)', '',
	'![e](https://raw.githubusercontent.com/owner/repo/main/../../a.png)', '';
    close $fh;
    my $out = mdee_out("$base,$img", $md);
    is(scalar(() = $out =~ /$PH/g), 4, 'GitHub URLs of the repository: 2 images of 2 cells');
}

done_testing;
