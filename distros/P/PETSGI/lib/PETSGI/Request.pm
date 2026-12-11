package PETSGI::Request;

use strict;
use warnings;

use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;

    my %self = (
        method     => uc($args{method} || 'GET'),
        operation  => $args{operation} || 'BAD_REQUEST',
        resource   => $args{resource},
        path       => defined $args{path} ? $args{path} : '/',
        page       => defined $args{page} ? 0 + $args{page} : 0,
        start      => defined $args{start} ? 0 + $args{start} : 0,
        end        => $args{end},
        body       => defined $args{body} ? $args{body} : '',
        query      => $args{query} || {},
        headers    => $args{headers} || {},
        client_id  => defined $args{client_id} ? $args{client_id} : '',
        binding    => defined $args{binding} ? $args{binding} : '',
        target     => defined $args{target} ? $args{target} : '',
        fresh      => $args{fresh} ? 1 : 0,
        environment => $args{environment} || {},
    );

    return baptise \%self, $class, qw(
        method operation resource path page start end body query headers
        client_id binding target fresh environment
    );
}

sub clone_with {
    my ($self, %changes) = @_;
    my %copy = map { $_ => $self->$_() } qw(
        method operation resource path page start end body query headers
        client_id binding target fresh environment
    );
    @copy{keys %changes} = values %changes;
    return ref($self)->new(%copy);
}

1;
