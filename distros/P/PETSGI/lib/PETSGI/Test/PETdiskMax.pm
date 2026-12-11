package PETSGI::Test::PETdiskMax;

use strict;
use warnings;

use MIME::Base64 qw(encode_base64);
use PETSGI::Binding::PETdiskMax;
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
        app       => $args{app} || die("app required\n"),
        binding   => $args{binding} || PETSGI::Binding::PETdiskMax->new,
        client_id => $args{client_id} || 'mock-petdisk-max',
        block     => $args{block} || 512,
    );
    return baptise \%self, $class, qw(app binding client_id block);
}

sub request {
    my ($self, %args) = @_;
    my $request = $self->binding->normalize(
        %args,
        client_id => $self->client_id,
    );
    my $response = $self->app->call($request);
    return ($request, $response, $self->binding->encode_response($response, $request));
}

sub directory {
    my ($self, $path) = @_;
    my @names;
    for (my $page = 0; ; $page++) {
        my (undef, undef, $wire) = $self->request(
            method => 'GET',
            query  => { d => 1, p => $page, path => defined $path ? $path : '/' },
        );
        last if $wire->{body} eq "\n";
        push @names, grep { length } split /\n/, $wire->{body};
    }
    return @names;
}

sub load {
    my ($self, $name) = @_;
    my (undef, undef, $stat) = $self->request(
        method => 'GET', query => { file => $name, l => 1 },
    );
    die "resource not found: $name\n" unless $stat->{status} == 200;
    my ($size) = $stat->{body} =~ /\A(\d+)/;

    my $bytes = '';
    for (my $start = 0; $start < $size; $start += $self->block) {
        my $end = $start + $self->block;
        $end = $size if $end > $size;
        my (undef, undef, $wire) = $self->request(
            method => 'GET',
            query  => { file => $name, s => $start, e => $end },
        );
        die "read failed: $name\n" unless $wire->{status} == 200;
        $bytes .= $wire->{body};
    }
    return $bytes;
}

sub save {
    my ($self, $name, $bytes) = @_;
    my $first = 1;
    for (my $start = 0; $start < length($bytes) || ($first && !length($bytes)); $start += $self->block) {
        my $chunk = substr($bytes, $start, $self->block);
        my %query = (f => $name, b64 => 1);
        $query{n} = 1 if $first;
        my (undef, undef, $wire) = $self->request(
            method => 'PUT',
            query  => \%query,
            body   => encode_base64($chunk, ''),
        );
        die "save failed: $name\n" unless $wire->{status} == 200;
        $first = 0;
        last if !length $bytes;
    }
    return 1;
}

sub update {
    my ($self, $name, $start, $bytes) = @_;
    my $end = $start + length $bytes;
    my (undef, undef, $wire) = $self->request(
        method => 'PUT',
        query  => { f => $name, u => 1, s => $start, e => $end, b64 => 1 },
        body   => encode_base64($bytes, ''),
    );
    return $wire->{status} == 200;
}

1;
