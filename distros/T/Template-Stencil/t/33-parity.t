#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Template::Stencil;

# The draft-test scenario: rendering the same template from a source
# string and from a file (with and without .tmpl inference) must be
# byte-identical, wrapper and include and all.

my $e = Template::Stencil::_engine_new('t/template', 'wrapper.tmpl',
                                       0, 1, 256);

my $src = do {
    open my $fh, '<', 't/template/loops.tmpl' or die $!;
    local $/;
    <$fh>;
};

my %data = (
    js_scripts => ['lala.js'],
    page       => { header => 'This is a header', number => [3] },
    welcome    => 'Welcome',
    items      => [
        { inner => ['one', 'two', 'three'] },
        { inner => ['four', 'five', 'six'] },
    ],
);

my $from_string = Template::Stencil::_engine_render($e, $src, \%data);
my $from_file   = Template::Stencil::_engine_render($e,
    't/template/loops', \%data);
my $from_name   = Template::Stencil::_engine_render($e, 'loops', \%data);

is($from_string, $from_file,
   'rendering from string and file should be the same');
is($from_file, $from_name, 'template_dir-relative name matches too');

# Sanity on the actual content. (The ` > ` in header.tmpl is literal
# template text, never escaped.)
like($from_string, qr/<script src="lala\.js"/, 'wrapper js loop ran');
like($from_string, qr/This is a header > 3/, 'header include ran');
like($from_string, qr/Welcome/, 'variable rendered');
like($from_string, qr/class="first"[^>]*data-item-loop="0"/,
     'loop metadata rendered');
like($from_string, qr/1 last item_loop only once/, 'last-branch ran once');

Template::Stencil::_engine_free($e);

# The same parity for a switch: every kind of case, multi-line, with UTF-8
# text and a regex, rendered from a source string and from a file.
{
    require File::Temp;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $switch_src  = "{% for i in l %}{% switch i %}\n"
            . "  {% case 1 %}one\n  {% case \"caf\xc3\xa9\" %}caf\xc3\xa9!\n"
            . "  {% case /^\\d{3}\$/ %}three-digits\n  {% case [10 .. 20] %}teen\n"
            . "  {% case == lim %}lim\n  {% case undef %}none\n"
            . "  {% default %}[{% i %}]\n{% end %}{% end %}";
    open my $fh, '>', "$dir/sw.tmpl" or die $!;
    binmode $fh;
    print $fh $switch_src;
    close $fh;
    my $engine  = Template::Stencil::_engine_new($dir, undef, 0, 1, 256);
    my $src = $switch_src;
    utf8::decode($src);     # the source string as characters, as a caller has it
    my %d   = (l => [ 1, "caf\x{e9}", '123', 15, 7, undef, 'x' ], lim => 7);
    my $from_string = Template::Stencil::_engine_render($engine, $src, \%d);
    my $from_file   = Template::Stencil::_engine_render($engine, 'sw', \%d);
    is($from_string, $from_file, 'a switch renders the same from string and file');
    like($from_file, qr/one\n.*caf\xc3\xa9!\n.*three-digits.*teen.*lim.*none.*\[x\]/s,
         '... with every arm taken once');
    Template::Stencil::_engine_free($engine);
}

# Parity for non-ASCII text in a file. Files are UTF-8 on disk, so a file
# with non-ASCII text means what the same text means as a string, in its
# comparisons and under chars => 1. The ASCII-only checks above cannot see
# this.
{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $body = "{% if v eq \"caf\xc3\xa9\" %}y{% else %}n{% end %}|caf\xc3\xa9";
    open my $fh, '>', "$dir/eq.tmpl" or die $!;
    binmode $fh;
    print $fh $body;
    close $fh;
    my $src = $body;
    utf8::decode($src);
    my %d = (v => "caf\x{e9}");
    for my $chars (0, 1) {
        my $s = Template::Stencil->new(template_dir => $dir, chars => $chars);
        is($s->render('eq', \%d), $s->render($src, \%d),
           "non-ASCII literal: file and string agree (chars => $chars)");
    }
    is(Template::Stencil->new(template_dir => $dir)->render('eq', \%d),
       "y|caf\xc3\xa9", '... and the comparison is true');
    is(Template::Stencil->new(template_dir => $dir, chars => 1)->render('eq', \%d),
       "y|caf\x{e9}", '... and chars => 1 returns characters, not double-encoded bytes');

    # a file that is not valid UTF-8 (latin-1 on disk) keeps its old,
    # byte-for-byte meaning
    open $fh, '>', "$dir/latin1.tmpl" or die $!;
    binmode $fh;
    print $fh "caf\xe9 {% v %}";
    close $fh;
    is(Template::Stencil->new(template_dir => $dir)->render('latin1', { v => 'x' }),
       "caf\xe9 x", 'a latin-1 file still renders its bytes as they are');
}

done_testing;
