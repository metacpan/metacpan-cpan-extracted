package PETSGI::Resource;

use strict;
use warnings;

use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;

    die "resource name required\n" unless defined $args{name} && length $args{name};

    my %self = (
        name     => _canonical($args{name}),
        type     => uc($args{type} || 'PRG'),
        role     => uc($args{role} || 'RESOURCE'),
        listed   => exists $args{listed} ? ($args{listed} ? 1 : 0) : 1,
        read     => $args{read},
        write    => $args{write},
        metadata => $args{metadata} || {},
    );

    return baptise \%self, $class, qw(name type role listed read write metadata);
}

sub _canonical {
    my ($name) = @_;
    $name =~ s{\A/+}{};
    $name =~ s{/+\z}{};
    return uc $name;
}

1;
