package PETSGI::Response;

use strict;
use warnings;

use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;

    my %self = (
        status       => defined $args{status} ? 0 + $args{status} : 200,
        kind         => $args{kind} || 'bytes',
        body         => defined $args{body} ? $args{body} : '',
        size         => $args{size},
        entries      => $args{entries} || [],
        content_type => $args{content_type} || 'application/octet-stream',
        headers      => $args{headers} || {},
        filename     => $args{filename},
        metadata     => $args{metadata} || {},
    );

    return baptise \%self, $class, qw(
        status kind body size entries content_type headers filename metadata
    );
}

sub bytes {
    my ($class, $body, %args) = @_;
    return $class->new(%args, kind => 'bytes', body => defined $body ? $body : '');
}

sub directory {
    my ($class, $entries, %args) = @_;
    return $class->new(%args, kind => 'directory', entries => $entries || []);
}

sub stat {
    my ($class, $size, %args) = @_;
    return $class->new(%args, kind => 'stat', size => 0 + ($size || 0));
}

sub empty {
    my ($class, %args) = @_;
    return $class->new(%args, kind => 'empty', body => '');
}

sub error {
    my ($class, $status, %args) = @_;
    return $class->new(%args, status => $status, kind => 'empty', body => '');
}

1;
