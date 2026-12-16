use v5.44;
use utf8;
use experimental qw(class keyword_any);

# What the girls do together, saying their lines: the base of the finishing moves
# (Acme::PrettyCure::SuperMove) and the styles (Acme::PrettyCure::Style). A class under it says where
# its data is (`find`, `names`) and what the girls do (`verb`) (#85).
class Acme::PrettyCure::Ensemble;

use Acme::PrettyCure::Fairy;
use Acme::PrettyCure::I18N qw(loc);

# Its name in Acme::PrettyCure::Data (MarbleScrew, StarKiraringForm, ...).
field $name :param :reader;
field $data = __CLASS__->find($name) // die "can't find $name at pretty cure\n";

# Its name, as the girls call it (プリキュア・マーブルスクリュー).
method title { loc($data->{title}) }

# The series it is of.
method series_name { $data->{series} }

# The names of the girls who do it (Acme::PrettyCure::Girl::<name>), in the order of the data: one
# girl, or all of them together.
method member_names { $data->{members}->@* }

# Whether more than one girl does it together.
method is_combined { $data->{members}->@* > 1 ? true : false }

# What is said, a line each: hash refs of who says it (a name of `member_names`, an array ref of the
# names of some of them who say it at once, `together` for all of them, or `{ fairy => name }` for a
# fairy) and the words, in order; copies, which the caller may change. Nothing when the words are not
# known.
method lines {
    map {
        my $by = $_->[0];
        +{
            by    => ref $by eq 'ARRAY' ? [@$by] : ref $by eq 'HASH' ? {%$by} : $by,
            words => loc($_->[1]),
        };
    } ($data->{lines} // [])->@*;
}

# The words, a line each, as `challenge` of a girl gives them.
method words {
    map { $_->{words} } $self->lines;
}

# Whether a girl is one of the girls who do it: the girl of a name of `member_names`, or another form
# of her (CureBright of CureBloom, CureBlackMH of CureBlack), or a class of a user's own under her, all
# of whom are of her class.
method is_member ($girl) {
    any { $girl isa "Acme::PrettyCure::Girl::$_" } $self->member_names;
}

# The leader and her buddies do it: the leader must be one of `member_names`, and each of them must be
# one of the leader and the buddies, and be transformed. Each says her lines in her color, the first of
# them a line some of them say at once, and the leader the lines said `together`; a fairy says hers
# with her name. It returns the leader.
method perform ($leader, @buddies) {
    die $leader->human_name . " does not " . $self->verb . " " . $self->title . "\n"
        unless $self->is_member($leader);
    my %by;
    for my $member ($self->member_names) {
        my ($girl) = grep { $_ isa "Acme::PrettyCure::Girl::$member" } $leader, @buddies;
        die $self->title . " needs $member\n"     unless $girl;
        die $girl->name . " is not transformed\n" unless $girl->is_precure;
        $by{$member} = $girl;
    }
    for my $line ($self->lines) {
        my $by = $line->{by};
        if (ref $by eq 'HASH') {
            Acme::PrettyCure::Fairy->new(name => $by->{fairy})->say($line->{words});
            next;
        }
        my $girl = ref $by ? $by{ $by->[0] } : $by eq 'together' ? $leader : $by{$by};
        $girl->say($line->{words});
    }
    return $leader;
}

# All of them, in the order of the data (`names`).
sub all ($class) {
    map { $class->new(name => $_) } $class->names;
}

# What a class under it gives: its data by a name, or undef (`find`); the names, in order (`names`);
# and what the girls do, for the message of a leader who does not (`verb`).
sub find  ($class, $name) { die "$class does not say where its data is\n" }
sub names ($class)        { die "$class does not say where its data is\n" }
sub verb  ($class)        { 'do' }

1;

__END__

=encoding utf8

=head1 NAME

Acme::PrettyCure::Ensemble - キャラクターが口上や掛け声を言いながらすること（必殺技とスタイル）の基底クラス

=head1 DESCRIPTION

L<Acme::PrettyCure::SuperMove>（必殺技）と L<Acme::PrettyCure::Style>（名前の変わらないスタイル）が C<:isa> で継ぐ。名称（C<title>）、作品（C<series_name>）、するキャラクター（C<member_names>、C<is_combined>、C<is_member>）、言うこと（C<lines>、C<words>）、すべて（C<all>）を持つ。

C<perform($leader, @buddies)> でする。リーダーがするキャラクターでなければ、するキャラクターがそろっていなければ、変身していなければ死ぬ。言うことは、それぞれのキャラクターが自分の色で言い、みんなで言う行はリーダーが言い、妖精の行（C<< by => { fairy => 'ニコ' } >>）は妖精が名前を付けて言う。リーダーを返す。

継ぐクラスは、データの引き方（C<find($name)>、C<names>）と、リーダーがしないときの言葉の動詞（C<verb>）をクラスメソッドで書く。

=cut
