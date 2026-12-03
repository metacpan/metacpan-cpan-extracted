use v5.14;
use warnings;
use utf8;
use Test::More 0.98;
use lib 't/lib';
use TestUtil;
use Pod::Text;
use Pod::Text::Fancy;

binmode Test::More->builder->$_, ':utf8' for qw(output failure_output todo_output);

my %opt = (width => 40, theme => 'none');
my $ja = render('Pod::Text::Fancy', \%opt, 't/data/ja.pod');
# verbatim paragraphs are not folded (spec), so leave them out
(my $ja_text = $ja) =~ s/^ +# 整形済みの段落.*//ms;
my @ja = split /\n/, $ja_text;

subtest 'width' => sub {
    for my $line (@ja) {
        my $w = vwidth($line);
        ok $w <= 40 + 4, "within width + runin: $line";
        next if $line =~ /[。」、）]$/;
        ok $w <= 40, "within width: $line";
    }
};

subtest 'kinsoku' => sub {
    for my $line (@ja) {
        unlike $line, qr/^\s*[。、」）]/, "no prohibited char at line head: $line";
    }
};

subtest 'wide space' => sub {
    (my $joined_ja = $ja) =~ s/\n *//g;
    like $joined_ja, qr/途中改行/, 'space from a source newline between wide characters is removed';
    like $joined_ja, qr/位置に余計/, 'another one';
    like $joined_ja, qr/ここには 太字/, 'space written in the source is kept';
    my $en = render('Pod::Text::Fancy', \%opt, 't/data/en.pod');
    (my $joined = $en) =~ s/\s+/ /g;
    like $joined, qr/wrapped several/, 'space between ASCII words is kept';
};

subtest 'ascii same as Pod::Text' => sub {
    my $fancy = render('Pod::Text::Fancy', \%opt, 't/data/en.pod');
    my $text  = render('Pod::Text', { width => 40 }, 't/data/en.pod');
    s/^LINK\n.*//ms for $fancy, $text;
    is $fancy, $text, 'same output as Pod::Text for ASCII POD';
};

subtest 'long word' => sub {
    my $en = render('Pod::Text::Fancy', \%opt, 't/data/en.pod');
    my ($link) = $en =~ /^LINK\n(.*)/ms;
    my @lines = grep /\S/, split /\n/, $link;
    ok @lines > 1, 'long URL is split';
    ok vwidth($_) <= 40, "within width: $_" for @lines;
    (my $url = join '', @lines) =~ s/\s+//g;
    like $url, qr{^https://example\.com/a{91}$}, 'URL is intact';
};

subtest 'item' => sub {
    my $out;
    my @w = warnings_of(sub {
        $out = render('Pod::Text::Fancy', \%opt, 't/data/ja.pod');
    });
    is_deeply [ grep /Bizarre/, @w ], [], 'no Bizarre space warning';
    like $out, qr/^ {4}名前\n {8}短い説明。$/m,
        'wide tag that does not fit goes on its own line';
};

done_testing;
