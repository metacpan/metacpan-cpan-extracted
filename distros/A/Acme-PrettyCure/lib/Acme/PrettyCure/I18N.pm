use v5.44;
use utf8;

# The language of what the girls say and of their names (#53), with Locale::Maketext: the Lexicon of
# each language is Acme::PrettyCure::I18N::<lang>, by the words of the data in Japanese. Japanese, the
# language of the data, is the default, and gives the data as it is.
package Acme::PrettyCure::I18N;

use experimental qw(builtin);
use parent 'Locale::Maketext';

# `use Acme::PrettyCure::I18N qw(loc)`: `loc` in the scope of the caller only (lexically), so that it is
# not a method of the class that uses it (a girl).
sub import ($class, @names) {
    my %can = (loc => \&loc);
    builtin::export_lexically(
        map { $_ => ($can{$_} // die "Acme::PrettyCure::I18N exports loc only, not $_\n") } @names)
        if @names;
}

# Nothing of its own: not _AUTO, which the languages would inherit, and read the words of the data
# (with "[" in them, as the colors of CureBlack) as the format of Locale::Maketext.
our %Lexicon = ();

# The languages there are.
my @LANGS = qw(ja en);

# The language set by `lang` (or `local $Acme::PrettyCure::I18N::LANG = 'en'`): without it, the
# environment variable ACME_PRETTYCURE_LANG, or else Japanese. Not LANG: the default does not change
# with the locale of the system.
our $LANG;

sub languages ($class) { @LANGS }

my sub is_lang ($lang) {
    defined $lang && grep { $_ eq $lang } @LANGS;
}

my sub check_lang ($lang) {
    die(($lang // 'undef') . " is not a language of Acme::PrettyCure: " . join(', ', @LANGS) . "\n")
        unless is_lang($lang);
}

# The language of ACME_PRETTYCURE_LANG, as LANG is written too (EN, en_US.UTF-8 is en). One that is not
# there is Japanese, with a warning once: the environment does not make every word die.
my %warned;

my sub env_lang () {
    my $env  = $ENV{ACME_PRETTYCURE_LANG} || return 'ja';
    my $lang = lc($env =~ s/[_.\-@].*//sr);
    return $lang if is_lang($lang);
    warn "ACME_PRETTYCURE_LANG=$env is not a language of Acme::PrettyCure: Japanese\n"
        unless $warned{$env}++;
    return 'ja';
}

my sub current () { $LANG // env_lang() }

# The language now. Given one, sets it; one that is not there dies.
sub lang ($class, @value) {
    if (@value) {
        check_lang($value[0]);
        $LANG = $value[0];
    }
    my $lang = current();
    check_lang($lang);
    return $lang;
}

# A handle (Locale::Maketext) of each language, made once: the language is checked then, not at each
# word.
my %handle;

sub handle ($class, $lang = current()) {
    $handle{$lang} //= do {
        check_lang($lang);
        $class->get_handle($lang) // die "no handle for $lang\n";
    };
}

# The words of the data in the language now; with the values, the text of a format (`[_1]`).
# Japanese without the values is the words as they are, without Locale::Maketext. A function, which
# the classes import (`import`).
sub loc ($text, @values) {
    my $lang = current();
    return $text if !defined $text || (!@values && $lang eq 'ja');
    return __PACKAGE__->handle($lang)->maketext($text, @values);
}

# The words in Japanese in Latin letters (Hepburn), as the words without a translation are given in a
# language that is not Japanese: プリキュア・マーブル・スクリュー is Purikyua Māburu Sukuryū. Words
# with a kanji, which cannot be read without a dictionary, are the words as they are.
my %KANA = (
    (
        map { split /:/ }
            qw(
            あ:a い:i う:u え:e お:o か:ka き:ki く:ku け:ke こ:ko さ:sa し:shi す:su せ:se そ:so
            た:ta ち:chi つ:tsu て:te と:to な:na に:ni ぬ:nu ね:ne の:no は:ha ひ:hi ふ:fu へ:he ほ:ho
            ま:ma み:mi む:mu め:me も:mo や:ya ゆ:yu よ:yo ら:ra り:ri る:ru れ:re ろ:ro わ:wa ゐ:i ゑ:e
            を:o ん:n が:ga ぎ:gi ぐ:gu げ:ge ご:go ざ:za じ:ji ず:zu ぜ:ze ぞ:zo だ:da ぢ:ji づ:zu で:de
            ど:do ば:ba び:bi ぶ:bu べ:be ぼ:bo ぱ:pa ぴ:pi ぷ:pu ぺ:pe ぽ:po ゔ:vu
            ぁ:a ぃ:i ぅ:u ぇ:e ぉ:o ゃ:ya ゅ:yu ょ:yo ゎ:wa ゕ:ka ゖ:ke
            きゃ:kya きゅ:kyu きょ:kyo しゃ:sha しゅ:shu しょ:sho ちゃ:cha ちゅ:chu ちょ:cho
            にゃ:nya にゅ:nyu にょ:nyo ひゃ:hya ひゅ:hyu ひょ:hyo みゃ:mya みゅ:myu みょ:myo
            りゃ:rya りゅ:ryu りょ:ryo ぎゃ:gya ぎゅ:gyu ぎょ:gyo じゃ:ja じゅ:ju じょ:jo
            ぢゃ:ja ぢゅ:ju ぢょ:jo びゃ:bya びゅ:byu びょ:byo ぴゃ:pya ぴゅ:pyu ぴょ:pyo
            しぇ:she じぇ:je ちぇ:che てぃ:ti でぃ:di とぅ:tu どぅ:du でゅ:dyu てゅ:tyu
            ふぁ:fa ふぃ:fi ふぇ:fe ふぉ:fo ふゅ:fyu うぃ:wi うぇ:we うぉ:wo いぇ:ye
            つぁ:tsa つぃ:tsi つぇ:tse つぉ:tso ゔぁ:va ゔぃ:vi ゔぇ:ve ゔぉ:vo ゔゅ:vyu
            くぁ:kwa ぐぁ:gwa
            )
    ),
    '・' => ' ',
    '、' => ', ',
    '。' => '. ',
    '「' => '"',
    '」' => '"',
    '『' => '"',
    '』' => '"',
    '〜' => '~',
    '～' => '~',
    '　' => ' ',
    '！' => '!',
    '？' => '?',
);
my %LONG = (a => 'ā', i => 'ī', u => 'ū', e => 'ē', o => 'ō');

sub romanize ($class, $text) {

    # Without kana (in Latin letters already), as it is.
    # By the script (sc), not \p{Han} (Script_Extensions), which has ・, 、 and 。 too.
    return $text if $text =~ /\p{sc=Han}/ || $text !~ /[\p{sc=Hiragana}\p{sc=Katakana}]/;

    # Katakana as hiragana (ァ to ヶ, and ヴ), but not ー.
    my $kana = $text =~ tr/ァ-ヶ/ぁ-ゖ/r;
    my ($out, $double, $after_n) = ('', false, false);
    my @chars = split //, $kana;
    while (defined(my $c = shift @chars)) {
        if ($c eq 'っ') { $double = true;                   next }
        if ($c eq 'ー') { $out =~ s/([aiueo])\z/$LONG{$1}/; next }
        my $latin;
        if   (@chars && exists $KANA{ $c . $chars[0] }) { $latin = $KANA{ $c . shift @chars } }
        else                                            { $latin = $KANA{$c} // $c }

        # っ doubles the consonant after it (ch as tch); ん is n' before a vowel or y.
        if ($double) {
            $latin =
                ($latin =~ /\Ach/ ? 't' : $latin =~ /\A([b-df-hj-np-tv-z])/ ? $1 : '') . $latin;
            $double = false;
        }
        $out .= "'" if $after_n && $latin =~ /\A[aiueoy]/;
        $after_n = $c eq 'ん';
        $out .= $latin;
    }

    # っ with no consonant after it (at the end, or before a "!") is not written.
    $out =~ s/ {2,}/ /g;
    $out =~ s/\s+\z//;

    # Each word with a capital, after the colors of the terminal too (\e[38;5;201m, in the data of
    # CureBlack).
    $out =~ s/(\A|\s)((?:\e\[[0-9;]*m)*)(\p{Ll})/$1$2\u$3/g;
    return $out;
}

# The handle of a language: the words without a translation in it, in Latin letters, with the values
# of a format put in after that ([_1] of `loc($text, @values)`, as Locale::Maketext does).
sub init ($self) {
    $self->SUPER::init;
    $self->fail_with(
        sub ($handle, $text, @values) {
            Acme::PrettyCure::I18N->romanize($text) =~
                s/\[_([1-9][0-9]*)\]/$values[$1 - 1] \/\/ ''/ger;
        }
    );
    return;
}

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::I18N - 誰も得をしない I18N

=head1 SYNOPSIS

  use Acme::PrettyCure lang => 'en';
  Acme::PrettyCure->lang('en');                    # 同じ
  local $Acme::PrettyCure::I18N::LANG = 'en';      # このブロックの中だけ

  my ($nagisa) = Acme::PrettyCure->girls;
  say $nagisa->name;                               # Nagisa Misumi

  say Acme::PrettyCure::I18N->romanize('プリキュア・マーブル・スクリュー');   # Purikyua Māburu Sukuryū

=head1 DESCRIPTION

名前、作品の題名、台詞を、日本語以外の言語で出す。言語は、C<lang> で決めたもの、無ければ環境変数 C<ACME_PRETTYCURE_LANG>、それも無ければ日本語（C<ja>）。C<LANG> や C<LC_MESSAGES> は見ない（システムのロケールで既定の出力が変わらないように）。今ある言語は C<ja> と C<en>。ほかの言語を指定すると死ぬ。

訳はコアの L<Locale::Maketext> で、言語ごとの Lexicon（C<Acme::PrettyCure::I18N::en>）に、データの日本語をキーにして持つ。訳は公式の表記（海外での配信の英語の名前と題名）だけで、推測では埋めない。訳の無い言葉は、ヘボン式のローマ字にする（「にぎにぎ!」は「Niginigi!」）。漢字を含む言葉は、辞書が無いと読めないので、日本語のまま出す。

=head1 METHODS

=over 4

=item C<< Acme::PrettyCure::I18N->lang >>, C<< Acme::PrettyCure::I18N->lang($lang) >>

今の言語。C<< Acme::PrettyCure->lang >> と同じ。

=item C<< Acme::PrettyCure::I18N->languages >>

ある言語の一覧。

=item C<loc($text, @values)>

  use Acme::PrettyCure::I18N qw(loc);

データの日本語を今の言語で。関数で、C<use> したスコープの中だけに（C<builtin::export_lexically> で）入る。

=item C<< Acme::PrettyCure::I18N->romanize($text) >>

かなをヘボン式のローマ字に。長音（ー）は長音符（ā）、促音（っ）は子音を重ね、「ん」の後の母音と y の前には C<'> を入れる。単語の頭は大文字。漢字があれば、そのまま返す。

=back

=cut
