package PETSGI::Test::Meatloaf;

use strict;
use warnings;

use PETSGI::Binding::Meatloaf;
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
        app       => $args{app} || die("app required\n"),
        binding   => $args{binding} || PETSGI::Binding::Meatloaf->new,
        client_id => $args{client_id} || 'mock-meatloaf',
        host      => $args{host} || 'example.test',
    );
    return baptise \%self, $class, qw(app binding client_id host);
}

sub request {
    my ($self, %args) = @_;
    my $request = $self->binding->normalize(
        method    => $args{method} || 'GET',
        path      => defined $args{path} ? $args{path} : '/',
        query     => $args{query} || {},
        body      => defined $args{body} ? $args{body} : '',
        client_id => $self->client_id,
        headers   => {
            host       => $self->host,
            user_agent => 'MEATLOAF/TEST',
        },
    );
    my $response = $self->app->call($request);
    return ($request, $response, $self->binding->encode_response($response, $request));
}

sub get {
    my ($self, $path, $query) = @_;
    my (undef, undef, $wire) = $self->request(
        method => 'GET', path => $path, query => $query || {},
    );
    return $wire;
}

sub load {
    my ($self, $path) = @_;
    my $wire = $self->get($path);
    die "load failed: $path\n" unless $wire->{status} == 200;
    return $wire->{body};
}

sub directory_lines {
    my ($self, $path) = @_;
    my $bytes = $self->load($path);
    return _parse_directory($bytes);
}

sub _parse_directory {
    my ($bytes) = @_;
    return unless length($bytes) >= 2;
    my $offset = 2;
    my @lines;

    while ($offset + 2 <= length $bytes) {
        last if substr($bytes, $offset, 2) eq "\0\0";
        last if $offset + 4 > length $bytes;
        my $next = unpack 'v', substr($bytes, $offset, 2);
        my $number = unpack 'v', substr($bytes, $offset + 2, 2);
        $offset += 4;
        my $end = index($bytes, "\0", $offset);
        last if $end < 0;
        my $text = substr($bytes, $offset, $end - $offset);
        push @lines, {
            next   => $next,
            number => $number,
            text   => $text,
        };
        $offset = $end + 1;
    }

    return @lines;
}

1;
