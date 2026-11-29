#!/usr/bin/perl
# Text and coordinates from PDFs that PDF::Make did not write.
#
# Every document here is assembled by hand in the shape another producer
# gives it: fonts and their parts behind indirect references, a flipped and
# nested CTM, compressed objects behind a cross-reference stream, escaped
# strings, /ActualText, CID fonts with no /ToUnicode map. No font program
# is embedded, so each expected position follows from the widths the
# document itself states.

use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp qw(tempdir);

use PDF::Make::Builder;
use PDF::Make::Filter;

my $dir     = tempdir(CLEANUP => 1);
my $builder = PDF::Make::Builder->new(file_name => "$dir/unused.pdf");
my $serial  = 0;

# ── Assembling a document ───────────────────────────────

# A document under construction: object bodies by number. A stream is a
# pair [dictionary entries, data].
sub document { return { objects => [] } }

sub add {
    my ($doc, $body) = @_;
    push @{ $doc->{objects} }, $body;
    return scalar @{ $doc->{objects} };
}

sub reserve { return add($_[0], undef) }
sub set     { my ($doc, $number, $body) = @_; $doc->{objects}[ $number - 1 ] = $body }

# One page. The resources and the font dictionary are indirect objects, as
# they are in most producers' output.
sub finish {
    my ($doc, %arg) = @_;
    my $contents  = add($doc, $arg{contents});
    my $fonts     = add($doc, "<< $arg{fonts} >>");
    my $xobjects  = $arg{xobjects} ? " /XObject << $arg{xobjects} >>" : '';
    my $resources = add($doc, "<< /Font $fonts 0 R$xobjects >>");
    my $pages     = reserve($doc);
    my $page      = add($doc, "<< /Type /Page /Parent $pages 0 R /MediaBox [0 0 612 792] "
                            . "/Resources $resources 0 R /Contents $contents 0 R >>");
    set($doc, $pages, "<< /Type /Pages /Kids [$page 0 R] /Count 1 >>");
    $doc->{root} = add($doc, "<< /Type /Catalog /Pages $pages 0 R >>");
    return $doc;
}

sub stream_body {
    my ($entries, $data) = @_;
    return "<< $entries /Length " . length($data) . " >>\nstream\n$data\nendstream";
}

# A cross-reference table and a trailer, every object written out in full.
sub classic {
    my ($doc) = @_;
    my @objects = @{ $doc->{objects} };
    my $out = "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n";
    my @offsets;
    for my $i (0 .. $#objects) {
        my $body = ref $objects[$i] ? stream_body(@{ $objects[$i] }) : $objects[$i];
        push @offsets, length $out;
        $out .= ($i + 1) . " 0 obj\n$body\nendobj\n";
    }
    my $xref = length $out;
    $out .= "xref\n0 " . (@objects + 1) . "\n0000000000 65535 f \n";
    $out .= sprintf "%010d 00000 n \n", $_ for @offsets;
    $out .= "trailer\n<< /Size " . (@objects + 1) . " /Root $doc->{root} 0 R >>\n";
    $out .= "startxref\n$xref\n%%EOF\n";
    return $out;
}

# The PDF 1.5 layout: every object that is not a stream inside one object
# stream, and a cross-reference stream whose rows carry the PNG "up"
# predictor. This is what Acrobat, Word and most libraries write.
sub compressed {
    my ($doc) = @_;
    my @objects = @{ $doc->{objects} };
    my $out = "%PDF-1.5\n%\xE2\xE3\xCF\xD3\n";
    my (@entry, @packed);
    for my $i (0 .. $#objects) {
        if (ref $objects[$i]) {
            $entry[ $i + 1 ] = [ 1, length $out, 0 ];
            $out .= ($i + 1) . " 0 obj\n" . stream_body(@{ $objects[$i] }) . "\nendobj\n";
        }
        else {
            $entry[ $i + 1 ] = [ 2, 0, scalar @packed ];
            push @packed, [ $i + 1, $objects[$i] ];
        }
    }

    my $container = @objects + 1;
    my ($index, $bodies) = ('', '');
    for my $item (@packed) {
        $index  .= "$item->[0] " . length($bodies) . ' ';
        $bodies .= "$item->[1]\n";
    }
    $_->[1] = $container for grep { $_ && $_->[0] == 2 } @entry;
    $entry[$container] = [ 1, length $out, 0 ];
    $out .= "$container 0 obj\n"
          . stream_body('/Type /ObjStm /N ' . scalar(@packed) . ' /First ' . length($index)
                        . ' /Filter /FlateDecode',
                        PDF::Make::Filter::_flate_encode($index . $bodies))
          . "\nendobj\n";

    my $table = $container + 1;
    $entry[0]      = [ 0, 0, 255 ];
    $entry[$table] = [ 1, length $out, 0 ];
    my $rows = join '', map { pack 'C n C', @$_ } @entry;
    my $data = PDF::Make::Filter::_flate_encode(
        PDF::Make::Filter::_predictor_encode(12, 1, 8, 4, $rows));
    my $start = length $out;
    $out .= "$table 0 obj\n"
          . stream_body('/Type /XRef /Size ' . ($table + 1) . " /W [1 2 1] /Root $doc->{root} 0 R "
                        . '/Filter /FlateDecode /DecodeParms << /Columns 4 /Predictor 12 >>', $data)
          . "\nendobj\nstartxref\n$start\n%%EOF\n";
    return $out;
}

sub words_of {
    my ($bytes) = @_;
    my $file = sprintf '%s/doc%03d.pdf', $dir, ++$serial;
    open my $fh, '>:raw', $file or die "$file: $!";
    print {$fh} $bytes;
    close $fh or die "$file: $!";
    if (my $keep = $ENV{PDFMAKE_KEEP_FOREIGN}) {
        open my $copy, '>:raw', sprintf('%s/doc%03d.pdf', $keep, $serial) or die $!;
        print {$copy} $bytes;
        close $copy;
    }
    my $result = $builder->extract_structured($file, page => 0);
    my @words;
    for my $word ($result->words) {
        my $text = $word->text;
        utf8::decode($text) unless utf8::is_utf8($text);
        push @words, { text => $text, x0 => $word->x0, x1 => $word->x1,
                       y0 => $word->y0, y1 => $word->y1, baseline => $word->baseline };
    }
    return @words;
}

sub texts { return [ map { $_->{text} } @_ ] }

sub near {
    my ($got, $want, $name) = @_;
    ok(defined $got && abs($got - $want) < 0.05, $name)
        or diag sprintf 'got %s, wanted %s', $got // 'undef', $want;
}

# ── Fonts ───────────────────────────────────────────────

sub helvetica {
    my ($doc) = @_;
    return add($doc, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica '
                   . '/Encoding /WinAnsiEncoding >>');
}

# A font that is in no table: its widths are the ones it states, and it
# states them, like its descriptor, through references. A is one em wide,
# B half, C nothing at all, D a quarter.
sub stated_widths_font {
    my ($doc) = @_;
    my $widths = add($doc, '[ 1000 500 0 250 ]');
    my $descriptor = add($doc, '<< /Type /FontDescriptor /FontName /ABCDEF+Sample /Flags 32 '
        . '/Ascent 800 /Descent -200 /CapHeight 700 /ItalicAngle 0 /StemV 80 '
        . '/FontBBox [0 -200 1000 800] >>');
    return add($doc, "<< /Type /Font /Subtype /TrueType /BaseFont /ABCDEF+Sample "
        . "/FirstChar 65 /LastChar 68 /Widths $widths 0 R /FontDescriptor $descriptor 0 R "
        . "/Encoding /WinAnsiEncoding >>");
}

# A simple font whose text is known only through its /ToUnicode map. Every
# glyph is 0.6 em wide. The map is written the way careless producers write
# one: a section count that is wrong, an empty mapping, a mapping seven
# characters long, and a range array shorter than its range.
sub mapped_font {
    my ($doc) = @_;
    my $cmap = <<'CMAP';
/CIDInit /ProcSet findresource begin
12 dict begin
begincmap
/CMapName /Sample-UCS def
/CMapType 2 def
1 begincodespacerange
<00> <FF>
endcodespacerange
1 beginbfchar
<01> <05E9>
<02> <05DC>
<03> <>
<04> <05D5>
<05> <05DD>
<06> <0041004200430044004500460047>
<07> <0301>
<08> <0065>
<09> <0078>
endbfchar
2 beginbfrange
<10> <12> [<0061> <0062>]
<20> <22> <0030>
endbfrange
endcmap
CMapName currentdict /CMap defineresource pop
end
end
CMAP
    my $map = add($doc, [ '', $cmap ]);
    my $widths = join ' ', (600) x 34;
    return add($doc, "<< /Type /Font /Subtype /TrueType /BaseFont /ABCDEF+Mapped "
        . "/FirstChar 1 /LastChar 34 /Widths [ $widths ] /ToUnicode $map 0 R >>");
}

# A Type 0 font over one of the Adobe CJK collections, with no /ToUnicode
# map: what a glyph is follows from the collection alone. Its descendant
# font, the collection and the width array are each behind a reference.
sub cid_font {
    my ($doc, $ordering, $encoding) = @_;
    my $system = add($doc, "<< /Registry (Adobe) /Ordering ($ordering) /Supplement 0 >>");
    my $widths = add($doc, '[ 1 [ 250 ] 34 [ 700 ] 70 81 500 ]');
    my $descendant = add($doc, "<< /Type /Font /Subtype /CIDFontType0 /BaseFont /Sample-$ordering "
        . "/CIDSystemInfo $system 0 R /DW 1000 /W $widths 0 R >>");
    return add($doc, "<< /Type /Font /Subtype /Type0 /BaseFont /Sample-$ordering "
        . "/Encoding /$encoding /DescendantFonts [ $descendant 0 R ] >>");
}

# A Type 3 font: glyph space is a hundredth of an em, so a width of 60 is
# 0.6 em.
sub type3_font {
    my ($doc) = @_;
    my $glyph = add($doc, [ '', '60 0 d0 0 0 50 50 re f' ]);
    return add($doc, "<< /Type /Font /Subtype /Type3 /FontBBox [0 0 100 100] "
        . "/FontMatrix [0.01 0 0 0.01 0 0] /CharProcs << /A $glyph 0 R /B $glyph 0 R >> "
        . "/Encoding << /Type /Encoding /Differences [ 65 /A /B ] >> "
        . "/FirstChar 65 /LastChar 66 /Widths [ 60 60 ] /Resources << >> >>");
}

# ── A flipped, nested CTM and an escaped string ─────────

# Chrome's page set-up: flip the y axis, then scale again inside it, and
# flip the text matrix back.
my $transformed = 'q 0.5 0 0 -0.5 0 792 cm 2 0 0 2 100 100 cm '
                . 'BT /F1 20 Tf 1 0 0 -1 40 75 Tm (Hi \\(there\\) caf\\351) Tj ET Q';

sub transformed_document {
    my $doc = document();
    my $font = helvetica($doc);
    return finish($doc, contents => [ '', $transformed ], fonts => "/F1 $font 0 R");
}

{
    my @words = words_of(classic(transformed_document()));
    is_deeply(texts(@words), [ 'Hi', '(there)', 'café' ],
        'escapes in a literal string are decoded');
    near($words[0]{x0}, 90, 'two cm operators compose in the order they are written');
    near($words[0]{baseline}, 667, 'the baseline is carried through a flipped CTM');
    near($words[0]{x1}, 108.88, 'the width is the text width under the whole transform');
    near($words[1]{x0}, 114.44, 'the second word starts after the first and a space');
    near($words[2]{x0}, 178.90, 'an escaped parenthesis advances as one glyph');
    ok($words[0]{y0} < 667 && $words[0]{y1} > 667, 'the box stands upright on the baseline')
        or diag "y0 $words[0]{y0} y1 $words[0]{y1}";
    near($words[0]{y1} - $words[0]{y0}, 18.5, 'the box is the font height at the drawn size');
}

# ── Compressed objects behind a cross-reference stream ──

{
    my @plain  = words_of(classic(transformed_document()));
    my @packed = words_of(compressed(transformed_document()));
    is_deeply(\@packed, \@plain,
        'object streams and a predicted cross-reference stream read the same');
    is(scalar @packed, 3, 'and the words are there');
}

# ── An incremental update ───────────────────────────────

# A file saved twice: the second save appends a new copy of the catalog and
# a cross-reference section that points back at the first through /Prev.
{
    my $doc   = transformed_document();
    my $bytes = classic($doc);
    my ($first) = $bytes =~ /startxref\n(\d+)\n%%EOF\n\z/;
    my $root   = $doc->{root};
    my $offset = length $bytes;
    $bytes .= "$root 0 obj\n$doc->{objects}[ $root - 1 ]\nendobj\n";
    my $second = length $bytes;
    $bytes .= sprintf "xref\n%d 1\n%010d 00000 n \n", $root, $offset;
    $bytes .= "trailer\n<< /Size " . (@{ $doc->{objects} } + 1) . " /Root $root 0 R /Prev $first >>\n";
    $bytes .= "startxref\n$second\n%%EOF\n";

    is_deeply(texts(words_of($bytes)), [ 'Hi', '(there)', 'café' ],
        'a /Prev chain is followed to the first cross-reference section');

    my $file = "$dir/updated.pdf";
    open my $fh, '>:raw', $file or die "$file: $!";
    print {$fh} $bytes;
    close $fh or die "$file: $!";
    my $text = eval { $builder->extract_text($file, 0) };
    is($@, '', 'and the reader opens it without the repair scan');
    utf8::decode($text) if defined $text && !utf8::is_utf8($text);
    like($text // '', qr/Hi \(there\) caf\x{E9}/, 'to the same text');
}

# ── A filter array ──────────────────────────────────────

{
    my $doc = document();
    my $font = helvetica($doc);
    my $data = PDF::Make::Filter::_asciihex_encode(
        PDF::Make::Filter::_flate_encode($transformed));
    finish($doc, contents => [ '/Filter [ /ASCIIHexDecode /FlateDecode ]', $data ],
                 fonts => "/F1 $font 0 R");
    is_deeply(texts(words_of(classic($doc))), [ 'Hi', '(there)', 'café' ],
        'a filter array is decoded first filter first');
}

# ── Widths the font states ──────────────────────────────

{
    my $doc = document();
    my $font = stated_widths_font($doc);
    finish($doc, contents => [ '', 'BT /F1 10 Tf 50 700 Td (ABCA) Tj ET' ],
                 fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), ['ABCA'], 'a zero-width glyph does not break its word');
    near($words[0]{x0}, 50, 'the word starts at the text origin');
    near($words[0]{x1}, 75, '/Widths behind a reference is read, a stated 0 included');
    near($words[0]{y1}, 708, '/FontDescriptor behind a reference gives the ascent');
    near($words[0]{y0}, 698, 'and the descent');
}

{
    my $doc = document();
    my $font = type3_font($doc);
    finish($doc, contents => [ '', 'BT /F1 10 Tf 50 700 Td (AB) Tj ET' ],
                 fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), ['AB'], 'a Type 3 font names its glyphs through /Differences');
    near($words[0]{x1}, 62, 'Type 3 widths are scaled by /FontMatrix');
}

# ── Rotated text ────────────────────────────────────────

{
    my $doc = document();
    my $font = helvetica($doc);
    finish($doc, contents => [ '', 'BT /F1 12 Tf 0 1 -1 0 300 200 Tm (Up we go) Tj ET' ],
                 fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), [ 'Up', 'we', 'go' ], 'text turned a quarter circle reads in order');
    near($words[0]{y0}, 200, 'the first word starts at the text origin');
    near($words[1]{y0}, 218.672, 'the second starts one word and a space up the page');
    near($words[2]{y0}, 237.344, 'and the third after that');
    ok($words[1]{x0} < 300 && $words[1]{x1} > 300, 'the box lies across the upright baseline')
        or diag "x0 $words[1]{x0} x1 $words[1]{x1}";
}

# ── A /ToUnicode map, and right-to-left text ────────────

{
    my $doc = document();
    my $font = mapped_font($doc);
    # Hebrew is painted left to right, last letter first.
    my $contents = 'BT /F1 10 Tf 50 700 Td (\\005\\004\\002\\001) Tj ET '
                 . 'BT /F1 10 Tf 50 680 Td (\\006) Tj ET '
                 . 'BT /F1 10 Tf 50 660 Td (\\020\\021\\040\\041\\042) Tj ET';
    finish($doc, contents => [ '', $contents ], fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is($words[0]{text}, "\x{5E9}\x{5DC}\x{5D5}\x{5DD}", 'a right-to-left word is in reading order');
    near($words[0]{x0}, 50, 'at the position it was painted');
    near($words[0]{x1}, 74, 'with the width of its four glyphs');
    is($words[1]{text}, 'ABCDEFG', 'a mapping of seven characters is kept whole');
    is($words[2]{text}, 'ab012',
        'a miscounted section, an empty mapping and a short array cost nothing after them');
}

{
    my $doc = document();
    my $font = mapped_font($doc);
    # e, then an acute accent painted past the origin of the x that follows.
    my $contents = 'BT /F1 10 Tf 50 700 Td (\\010) Tj ET '
                 . 'BT /F1 10 Tf 58 700 Td (\\007) Tj ET '
                 . 'BT /F1 10 Tf 56 700 Td (\\011) Tj ET';
    finish($doc, contents => [ '', $contents ], fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), ["e\x{301}x"], 'a combining mark stays with the letter it follows');
}

# ── /ActualText ─────────────────────────────────────────

{
    my $doc = document();
    my $font = helvetica($doc);
    my $contents = 'BT /F1 12 Tf 50 500 Td '
                 . '/Span << /ActualText (m) >> BDC (M) Tj EMC (ARK) Tj ( ) Tj '
                 . '/Span << /ActualText <FEFF03BC> >> BDC (u) Tj EMC (m) Tj ( o) Tj '
                 . '/Span << /ActualText (ffi) >> BDC (X) Tj EMC (ce) Tj ET';
    finish($doc, contents => [ '', $contents ], fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), [ 'mARK', "\x{3BC}m", 'office' ],
        '/ActualText replaces the glyphs of its span');
    near($words[2]{x1} - $words[2]{x0}, 12 * (556 + 667 + 500 + 556) / 1000,
        'and the replacement keeps the extent of what was painted');
}

# ── Word boundaries ─────────────────────────────────────

{
    my $doc = document();
    my $font = helvetica($doc);
    my $contents = 'BT /F1 12 Tf 50 500 Td (one\\240two) Tj ET '
                 . 'BT /F1 12 Tf 50 480 Td (Bold) Tj ET BT /F1 12 Tf 50.3 480 Td (Bold) Tj ET '
                 . 'BT /F1 12 Tf 50 460 Td (x) Tj 5 Ts /F1 8 Tf (2) Tj 0 Ts /F1 12 Tf ( + y) Tj ET '
                 . 'BT /F1 10 Tf 50 440 Td [ (AB) -3000 ( ) ] TJ ET BT /F1 10 Tf 64.5 440 Td (CD) Tj ET';
    finish($doc, contents => [ '', $contents ], fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), [ 'one', 'two', 'Bold', 'x2', '+', 'y', 'AB', 'CD' ],
        'no-break space, overprinting, a superscript and a stray space') or diag explain texts(@words);
    near($words[3]{baseline}, 460, 'a word that starts on the line keeps the line baseline');
}

# A heading with a line of small text close under it: the small text is a
# line of its own, not a subscript of the heading.
{
    my $doc = document();
    my $font = helvetica($doc);
    finish($doc, contents => [ '', 'BT /F1 100 Tf 50 600 Td (BIG) Tj ET '
                 . 'BT /F1 12 Tf 50 555 Td (small line) Tj ET' ],
                 fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), [ 'BIG', 'small', 'line' ],
        'small text under a large heading is its own line') or diag explain texts(@words);
}

# ── A form XObject and an inline image ──────────────────

{
    my $doc = document();
    my $font = helvetica($doc);
    my $form = add($doc, [
        "/Type /XObject /Subtype /Form /BBox [0 0 300 300] /Matrix [1 0 0 1 10 20] "
        . "/Resources << /Font << /F9 $font 0 R >> >>",
        'BT /F9 12 Tf 50 250 Td (Inside) Tj ET',
    ]);
    # The image data holds an open parenthesis, an open dictionary and an
    # open array, and an EI that is not the end of it.
    my $contents = "BT /F1 12 Tf 50 700 Td (Before) Tj ET\n"
                 . "BI /W 3 /H 3 /BPC 8 /CS /G ID \x00(\xFF<<[ EI \x01\x02 EI\n"
                 . "q 1 0 0 1 100 0 cm /Fm1 Do Q\n"
                 . 'BT /F1 12 Tf 50 100 Td (After) Tj ET';
    finish($doc, contents => [ '', $contents ], fonts => "/F1 $font 0 R",
                 xobjects => "/Fm1 $form 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), [ 'Before', 'Inside', 'After' ],
        'text is read on both sides of an inline image and inside a form') or diag explain texts(@words);
    near($words[1]{x0}, 160, 'a form is placed by the CTM and its /Matrix');
    near($words[1]{baseline}, 270, 'in both directions');
}

# ── CID fonts with no /ToUnicode map ────────────────────

{
    my $doc = document();
    my $font = cid_font($doc, 'Japan1', 'Identity-H');
    # 日本語, a space, then "Apple" from the collection's Latin row.
    finish($doc, contents => [ '', 'BT /F1 10 Tf 50 600 Td '
                 . '<0CD40E8A07A00001002200510051004D0046> Tj ET' ],
                 fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is_deeply(texts(@words), [ "\x{65E5}\x{672C}\x{8A9E}", 'Apple' ],
        'Adobe-Japan1 CIDs are read through the bundled table');
    near($words[0]{x1}, 80, '/DW gives the width of a CID that /W leaves out');
    near($words[1]{x0}, 82.5, '/W behind a reference is read in its array form');
    near($words[1]{x1}, 109.5, 'and in its range form');
}

{
    my $doc = document();
    my $font = cid_font($doc, 'Japan1', 'Identity-H');
    # One glyph spelled in eight characters, one above U+FFFF, one that is
    # a digit with a variation selector, and a CID past the collection.
    finish($doc, contents => [ '', 'BT /F1 10 Tf 50 600 Td <2E6B> Tj ET '
                 . 'BT /F1 10 Tf 50 580 Td <1DD9> Tj ET '
                 . 'BT /F1 10 Tf 50 560 Td <00E6> Tj ET '
                 . 'BT /F1 10 Tf 50 540 Td <FFF0> Tj ET' ],
                 fonts => "/F1 $font 0 R");
    my @words = words_of(classic($doc));
    is($words[0]{text}, "\x{30AA}\x{30F3}\x{30B0}\x{30B9}\x{30C8}\x{30ED}\x{30FC}\x{30E0}",
        'a CID that stands for eight characters gives all eight');
    near($words[0]{x1}, 60, 'in the box of its one glyph');
    is($words[1]{text}, "\x{28CDD}", 'a CID above the BMP is one character');
    is($words[2]{text}, "0\x{FE00}", 'a CID that stands for two characters gives both');
    is($words[3]{text}, "\x{FFFD}", 'a CID outside the collection is reported unknown');
}

{
    my %sample = (
        Korea1 => [ '<0CE004D6>', "\x{D55C}\x{AE00}" ],
        KR     => [ '<0B130188>', "\x{D55C}\x{AE00}" ],
        GB1    => [ '<11CF0ED3>', "\x{4E2D}\x{6587}" ],
        CNS1   => [ '<029502D6>', "\x{4E2D}\x{6587}" ],
    );
    for my $ordering (sort keys %sample) {
        my $doc = document();
        my $font = cid_font($doc, $ordering, 'Identity-H');
        finish($doc, contents => [ '', "BT /F1 10 Tf 50 600 Td $sample{$ordering}[0] Tj ET" ],
                     fonts => "/F1 $font 0 R");
        my @words = words_of(classic($doc));
        is($words[0]{text}, $sample{$ordering}[1], "Adobe-$ordering CIDs are read through the bundled table");
    }
}

{
    my $doc = document();
    my $unicode = cid_font($doc, 'Japan1', 'UniJIS-UCS2-H');
    my $legacy  = cid_font($doc, 'Japan1', '90ms-RKSJ-H');
    my $other   = cid_font($doc, 'Identity', 'Identity-H');
    finish($doc, contents => [ '', 'BT /F1 10 Tf 50 600 Td <65E5672C> Tj ET '
                 . 'BT /F2 10 Tf 50 580 Td <93FA967B> Tj ET '
                 . 'BT /F3 10 Tf 50 560 Td <00410042> Tj ET' ],
                 fonts => "/F1 $unicode 0 R /F2 $legacy 0 R /F3 $other 0 R");
    my @words = words_of(classic($doc));
    is($words[0]{text}, "\x{65E5}\x{672C}", 'under a Uni CMap the code is the character');
    is($words[1]{text}, "\x{FFFD}\x{FFFD}",
        'under a legacy CMap the text is reported unknown, not guessed');
    is($words[2]{text}, 'AB', 'a font outside the collections is left as it was');
}

done_testing;
