package P2P::qBittorrent;

use v5.36;
use Moose;
use namespace::autoclean;

use P2P::qBittorrent::Client;
use P2P::qBittorrent::Torrent;

our $VERSION = '0.01';

has 'username' => (is => 'ro', isa => 'Maybe[Str]');
has 'password' => (is => 'ro', isa => 'Maybe[Str]');
has 'host'     => (is => 'ro', isa => 'Str', default => 'localhost');
has 'port'     => (is => 'ro', isa => 'Int', default => 8080);
has 'scheme'   => (is => 'ro', isa => 'Str', default => 'http');
has 'timeout'  => (is => 'ro', isa => 'Int', default => 30);
has 'client'   => (is => 'ro', isa => 'P2P::qBittorrent::Client', lazy => 1, builder => '_build_client');

sub _build_client($self) {
    my %args = (
        host    => $self->host,
        port    => $self->port,
        scheme  => $self->scheme,
        timeout => $self->timeout,
    );
    $args{username} = $self->username if defined $self->username;
    $args{password} = $self->password if defined $self->password;

    return P2P::qBittorrent::Client->new(%args);
}

sub add($self, $torrent, %opts) {
    return $self->client->post('torrents/add', { %opts, urls => $torrent });
}

sub torrents($self, %filters) {
    my $data = $self->client->get('torrents/info', %filters ? \%filters : undef) // [];

    my @fields = qw(
        name state size progress added_on time_active last_activity
        seen_complete availability num_complete dlspeed upspeed eta
        num_leechs num_incomplete
    );

    my @torrents;
    for my $dl ($data->@*) {
        my %args = (
            hash   => $dl->{hash},
            client => $self->client,
        );
        for my $field (@fields) {
            $args{$field} = $dl->{$field} if defined $dl->{$field};
        }
        push @torrents, P2P::qBittorrent::Torrent->new(%args);
    }

    return \@torrents;
}

sub transfer_info($self) {
    return $self->client->get('transfer/info') // {};
}

sub transferInfo($self) {
    return $self->transfer_info;
}

sub download_speed($self) {
    return $self->transfer_info->{dl_info_speed} // 0;
}

sub upload_speed($self) {
    return $self->transfer_info->{up_info_speed} // 0;
}

__PACKAGE__->meta->make_immutable;
1;

__END__

=encoding utf-8

=head1 NAME

P2P::qBittorrent - Perl client for the qBittorrent WebUI API v2

=head1 SYNOPSIS

    use P2P::qBittorrent;

    my $qbt = P2P::qBittorrent->new(
        username => 'admin',       # optional if localhost auth bypass is enabled
        password => 'secret',
        host     => 'localhost',   # default
        port     => 8080,          # default
        scheme   => 'http',        # default
    );

    $qbt->add($magnet_uri, category => 'movies');

    for my $torrent ($qbt->torrents(filter => 'downloading')->@*) {
        say $torrent->name, ' (', $torrent->state, ')';
        for my $file ($torrent->files->@*) {
            say '  ', $file->name;
        }
    }

    say 'Download speed: ', $qbt->download_speed;
    say 'Upload speed:   ', $qbt->upload_speed;

=head1 DESCRIPTION

C<P2P::qBittorrent> is an object-oriented Perl client for the qBittorrent
WebUI API v2.

=head1 ATTRIBUTES

=over 4

=item username

Optional qBittorrent WebUI username. If omitted, authentication is skipped
(for setups with localhost authentication bypass enabled).

=item password

Optional qBittorrent WebUI password.

=item host

WebUI hostname. Defaults to C<localhost>.

=item port

WebUI port. Defaults to C<8080>.

=item scheme

URL scheme (C<http> or C<https>). Defaults to C<http>.

=item timeout

HTTP request timeout in seconds. Defaults to C<30>.

=item client

Underlying L<P2P::qBittorrent::Client> instance.

=back

=head1 METHODS

=over 4

=item add($url, %options)

Adds a torrent URL or magnet URI via C<torrents/add>. Any additional key/value
options (such as C<category>, C<savepath>, C<tags>, C<paused>) are forwarded
in the POST body. Returns C<1> on success or C<undef> on failure.

=item torrents(%filters)

Queries C<torrents/info> and returns an arrayref of L<P2P::qBittorrent::Torrent>
objects. Optional filter parameters (such as C<filter>, C<category>, C<tag>,
C<sort>, C<hashes>) are passed as query parameters.

=item transfer_info()

Queries C<transfer/info> and returns the decoded hashref. Also available under
the alias C<transferInfo>.

=item download_speed()

Returns the current global download speed in bytes/sec from C<transfer/info>.

=item upload_speed()

Returns the current global upload speed in bytes/sec from C<transfer/info>.

=back

=head1 SEE ALSO

L<P2P::qBittorrent::Client>, L<P2P::qBittorrent::Torrent>, L<P2P::qBittorrent::File>

=head1 AUTHOR

shdb E<lt>shdb@cpan.orgE<gt>

=head1 LICENSE

MIT License. See the F<LICENSE> file for details.

=cut
