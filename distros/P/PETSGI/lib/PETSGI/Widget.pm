package PETSGI::Widget;
use strict;
use warnings;
use Exporter 'import';
our @EXPORT_OK=qw(progress);
# Semantic progress value; the target chooses whether to draw a bar or text.
sub progress {
    my ($label,$current,$total)=@_;
    die "invalid progress label\n" unless defined $label && $label =~ /\A[\x20-\x7e]{1,60}\z/;
    die "invalid progress count\n" unless defined $current && defined $total
        && $current =~ /\A\d+\z/ && $total =~ /\A\d+\z/ && $current<=$total;
    return {label=>$label,current=>0+$current,total=>0+$total,
        percent=>$total?int(100*$current/$total):0};
}
1;
