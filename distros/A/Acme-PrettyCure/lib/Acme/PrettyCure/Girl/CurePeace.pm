# Made by author/generate-girls.pl. Her data is in Acme::PrettyCure::Data.
use v5.44;
use utf8;
use experimental qw(class);

class Acme::PrettyCure::Girl::CurePeace :isa(Acme::PrettyCure::Girl);

# The janken of the call of each episode ("0": none).
field $janken_db :param :reader = [
    qw(0 0 チョキ パー グー チョキ チョキ グー チョキ パー グー パー
        チョキ グー パー グー パー チョキ チョキ パー グー パー チョキ
        パー チョキ パー パー グー チョキ グー パー 0 グー パー チョキ
        グー パー グッチョッパー 0 0 チョキ 0 0 0 チョキ 0 0 0)
];

# Her call with the janken of the episode, or a janken at random.
method challenge_with_jankenpon ($story_no = undef) {
    my $jankenpon = $story_no ? $janken_db->[ $story_no - 1 ] : (qw(グー チョキ パー))[ rand 3 ];
    $jankenpon ||= '';
    return scalar($self->challenge) =~ s/(?=♪)/（$jankenpon）/r;
}
