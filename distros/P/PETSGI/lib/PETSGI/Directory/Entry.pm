package PETSGI::Directory::Entry;

use strict;
use warnings;

use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;

    my %self = (
        name     => defined $args{name} ? $args{name} : '',
        path     => defined $args{path} ? $args{path} : $args{name},
        type     => uc($args{type} || ($args{is_dir} ? 'DIR' : 'PRG')),
        size     => defined $args{size} ? 0 + $args{size} : 0,
        is_dir   => $args{is_dir} ? 1 : 0,
        hidden   => $args{hidden} ? 1 : 0,
        metadata => $args{metadata} || {},
    );

    return baptise \%self, $class, qw(name path type size is_dir hidden metadata);
}

sub blocks {
    my ($self, $block_size) = @_;
    return 0 if $self->is_dir;
    $block_size ||= 256;
    return int(($self->size + $block_size - 1) / $block_size);
}

1;
