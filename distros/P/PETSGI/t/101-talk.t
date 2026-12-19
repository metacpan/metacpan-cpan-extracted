use strict;
use warnings;
use Test::More;
use JSON::PP qw(decode_json);
use PETSGI::Reader qw(reader section preformatted deck_screen);
use PETSGI::Target::X16::Reader;

open my $fh, '<:raw', 'server/x16/apps/talk/slides.json' or die $!;
my $source = decode_json(do { local $/; <$fh> });
close $fh;
my $doc = reader($source->{title}, map {
    section($_->{title}, map {ref $_ eq 'HASH' ? preformatted($_->{code}, language => $_->{language}) : $_} @{$_->{blocks}})
} @{$source->{slides}});
my $n = @{$source->{slides}};
is $n, 39, 'complete conference deck including demos and CGI reference';
my $route = sub { (($_[0]{mode}//'') eq 'contents' ? 'toc-' : 'slide-') . $_[0]{s} };
ok !deck_screen($doc,{s=>0},$route), 'legacy mode does not claim support';
local $PETSGI::Reader::full_screen = 1;
for my $i (0..$n-1) {
    my $p = deck_screen($doc,{s=>$i},$route);
    my %controls = map {($_->{key}//'B') => $_->{to}} @{$p->{controls}};
    is $controls{N}, $i < $n-1 ? 'slide-'.($i+1) : undef, "slide $i next";
    is $controls{P}, $i ? 'slide-'.($i-1) : undef, "slide $i previous";
    ok exists $controls{Q} && !defined $controls{Q}, "slide $i quit";
    is $controls{T}, "toc-$i", "slide $i contents";
    my $asset = PETSGI::Target::X16::Reader::asset($p);
    my $prg = PETSGI::Target::X16::Reader::render($p,"slide-$i",defined $asset);
    is unpack('v',substr($prg,0,2)), 0x0801, "slide $i load address";
    ok length($prg) <= 4096, "slide $i fits PRG budget";
    ok @{$p->{lines}} <= 26 && !grep(length($_)>38,@{$p->{lines}}), "slide $i fits screen";
    my $toc = deck_screen($doc,{s=>$i, mode=>'contents'},$route);
    is $toc->{selected}, $i+1, "contents focus $i";
    is $toc->{return}, "slide-$i", "contents back $i";
    is $toc->{choices}[$i]{to}, "slide-$i", "contents destination $i";
}
ok !deck_screen($doc,{s=>$n},$route), 'unknown slide rejected';
my $toc = deck_screen($doc,{s=>0,mode=>'contents'},$route);
is @{$toc->{choices}}, $n, 'full contents';
my $data = PETSGI::Target::X16::Reader::asset($toc);
is length($data), $n*109, 'contents asset is labels and routes only';
ok length(PETSGI::Target::X16::Reader::render($toc,'toc-0',1))<=4096, 'contents loader fits';
my ($dancer) = grep { $source->{slides}[$_]{title} eq 'What I Like About Dancer2' } 0..$n-1;
my $code = deck_screen($doc,{s=>$dancer},$route);
like join("\n",@{$code->{lines}}), qr/    return 'HELLO FROM PERL';/, 'Perl example remains case-sensitive and indented';
done_testing;
