use strict;
use warnings;
use Test::More;
use open qw(:std :encoding(utf-8));
use File::Temp qw(tempfile);

use lib '.';
use t::Util;

# omit: what is left out of the text.  "comment", the HTML comments
# that are lines of their own, with an empty line after one that is
# after an empty line; "front_matter", the front matter with the empty
# lines after it.

sub md_file {
    my($fh, $file) = tempfile(SUFFIX => '.md', UNLINK => 1);
    print $fh shift;
    close $fh;
    $file;
}

sub show {
    my($text, $config) = @_;
    my $out = run("'-Mmd::config($config)' -- " . md_file($text))->stdout;
    $out =~ s/\e\[[\d;]*[mK]//g;
    $out;
}

my $text = join '',
    "---\ntitle: x\n---\n\n",
    "<!-- top -->\n\n# Head\n\n",
    "aaa\nbbb\n\n<!--\nmulti\n-->\n\n",
    "ccc\nddd\n<!-- tail --> text\n\n",
    "```\n<!-- in code -->\n```\n\neee\n<!-- after -->\nfff\n";

is(show($text, 'omit=comment:front_matter'),
   join('', "# Head\n\n", "aaa\nbbb\n\n",
	"ccc\nddd\n<!-- tail --> text\n\n",
	"```\n<!-- in code -->\n```\n\neee\nfff\n"),
   'omit=comment:front_matter: comments of their own lines and front matter left out');

like(show($text, 'omit=comment'), qr/\A---\ntitle: x\n---\n\n# Head\n/,
     'omit=comment: front matter stays');
like(show($text, 'omit=front_matter'), qr/\A<!-- top -->\n/,
     'omit=front_matter: comments stay');
is(show($text, 'mode=light'), $text, 'nothing left out by default');

is(show("aaa\r\n\r\n<!-- c -->\r\n\r\nbbb\r\n", 'omit=comment'), "aaa\r\n\r\nbbb\r\n",
   'omit=comment: CRLF');
is(show("\n<!-- c -->\n\nbbb\n", 'omit=comment'), "\nbbb\n",
   'omit=comment: after an empty line at the top');

# the lines joined by refill below a comment left out are folded
SKIP: {
    require App::Greple::md::Blocks;
    App::Greple::md::Blocks::available() or skip 'no parser for refill', 1;
    my $out = show("<!--\na\nb\n-->\n\naaaa\nbbbb\ncccc\n\n<!-- x -->\n\ndddd\neeee\nffff\n",
		   'omit=comment,refill=1,fold=1,fold_width=10');
    is($out, "aaaa bbbb\ncccc\n\ndddd eeee\nffff\n", 'refill below the comments left out');
}

isnt(run("'-Mmd::config(omit=bad)' -- " . md_file("x\n"))->status, 0, 'an unknown part is an error');

done_testing;
