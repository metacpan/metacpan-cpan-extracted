use v5.14;
use warnings;
use Encode;
use utf8;

use Test::More;
use Data::Dumper;

use App::Greple::xlate::Text;

sub label {
    local $_ = shift;
    s/\n/\\n/g;
    qq(\"$_\");
}

for my $t ([ "a", "a", "a" ],
           [ " a", "a", "a" ],
           [ "a ", "a", "a" ],
           [ " ab \n", "ab\n", "ab\n" ],
           [ " a\nb \n", "a\nb\n", "a b\n" ],
           [ " a\n b \n", "a\nb\n", "a b\n" ],
           [ " a\n b\n ", "a\nb\n", "a b\n" ],
           [ " a\n b \n ", "a\nb\n", "a b\n" ],
       ) {
    my $opt = ref $t->[-1] ? pop @$t : {};
    my($s, @a) = @$t;
    my $save = $s;
    for my $is_paragraph (0) {
        local $TODO = $opt->{TODO};
        my $obj = App::Greple::xlate::Text->new($s, paragraph => $is_paragraph);
        my $s = $obj->normalized;
        my $l = label($save);
        $l .= '(paragraph)' if $is_paragraph;
        is($s, $a[$is_paragraph], "  strip: " . $l);
        $obj->unstrip($s);
        is($s, $obj->text, "unstrip: " . $l);
    }
}

# Korean words are separated by spaces, and a line break is a space
{
    my %text = (
        "라고 하기도 합니다만\n다른 널리 알려진\n" => "라고 하기도 합니다만 다른 널리 알려진\n",
        "한글\n漢字\n"                             => "한글 漢字\n",
        "日本語の文章で\n「引用」が行頭に来る\n"   => "日本語の文章で「引用」が行頭に来る\n",
        "日本語の\n文章\n"                         => "日本語の文章\n",
    );
    for my $in (sort keys %text) {
        my $obj = App::Greple::xlate::Text->new($in, paragraph => 1);
        (my $got = $obj->normalized) =~ s/\s*\z/\n/;
        ok($got eq $text{$in}, 'join lines of a paragraph')
            or diag explain [ $got, $text{$in} ];
    }
}

done_testing;
