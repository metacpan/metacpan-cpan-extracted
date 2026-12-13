package P2P::qBittorrent::Torrent;

use v5.36;
use Moose;
use namespace::autoclean;

use P2P::qBittorrent::File;

our $VERSION = '0.01';

has 'hash'           => (is => 'ro', isa => 'Str', required => 1);
has 'client'         => (is => 'ro', isa => 'P2P::qBittorrent::Client', required => 1);
has 'name'           => (is => 'rw', isa => 'Str');
has 'state'          => (is => 'rw', isa => 'Str');
has 'size'           => (is => 'rw', isa => 'Int');
has 'progress'       => (is => 'rw', isa => 'Num');
has 'added_on'       => (is => 'rw', isa => 'Int');
has 'time_active'    => (is => 'rw', isa => 'Int');
has 'last_activity'  => (is => 'rw', isa => 'Int');
has 'seen_complete'  => (is => 'rw', isa => 'Int');
has 'availability'   => (is => 'rw', isa => 'Num');
has 'num_complete'   => (is => 'rw', isa => 'Int');
has 'dlspeed'        => (is => 'rw', isa => 'Int');
has 'upspeed'        => (is => 'rw', isa => 'Int');
has 'eta'            => (is => 'rw', isa => 'Int');
has 'num_leechs'     => (is => 'rw', isa => 'Int');
has 'num_incomplete' => (is => 'rw', isa => 'Int');

sub files($self) {
    my $data = $self->client->get('torrents/files', { hash => $self->hash }) // [];

    my @ret;
    for my $fileinfo ($data->@*) {
        my %args = (
            index => $fileinfo->{index},
            name  => $fileinfo->{name},
        );
        for my $field (qw(priority size progress)) {
            $args{$field} = $fileinfo->{$field} if defined $fileinfo->{$field};
        }
        push @ret, P2P::qBittorrent::File->new(%args);
    }

    return \@ret;
}

sub set_file_priorities($self, $ids, $priority) {
    my $id_list = ref($ids) eq 'ARRAY' ? join('|', $ids->@*) : $ids;
    return $self->client->post(
        'torrents/filePrio',
        {
            hash     => $self->hash,
            id       => $id_list,
            priority => $priority,
        },
    );
}

sub setFilePriorities($self, $ids, $priority) {
    return $self->set_file_priorities($ids, $priority);
}

sub delete($self, $deletefiles = 0) {
    return $self->client->post(
        'torrents/delete',
        {
            hashes      => $self->hash,
            deleteFiles => ($deletefiles ? 'true' : 'false'),
        },
    );
}

__PACKAGE__->meta->make_immutable;
1;

__END__

=encoding utf-8

=head1 NAME

P2P::qBittorrent::Torrent - Representation of a torrent in qBittorrent

=head1 DESCRIPTION

Represents a torrent returned by L<P2P::qBittorrent/torrents>.

=head1 METHODS

=over 4

=item files()

Queries C<torrents/files> and returns an arrayref of L<P2P::qBittorrent::File>
objects for this torrent.

=item set_file_priorities($ids, $priority)

Sets download priority for one or more file indices. C<$ids> may be either a
pipe-separated string (e.g. C<'0|1'>) or an arrayref of indices (e.g. C<[0, 1]>).
Also available under the alias C<setFilePriorities>.

=item delete($delete_files)

Removes the torrent from qBittorrent. Pass a true value for C<$delete_files>
to also delete downloaded files from disk. Defaults to false.

=back

=cut
