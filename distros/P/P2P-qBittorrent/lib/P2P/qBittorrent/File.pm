package P2P::qBittorrent::File;

use v5.36;
use Moose;
use namespace::autoclean;

our $VERSION = '0.01';

has 'index'    => (is => 'ro', isa => 'Int', required => 1);
has 'name'     => (is => 'ro', isa => 'Str', required => 1);
has 'priority' => (is => 'rw', isa => 'Int');
has 'size'     => (is => 'rw', isa => 'Int');
has 'progress' => (is => 'rw', isa => 'Num');

__PACKAGE__->meta->make_immutable;
1;

__END__

=encoding utf-8

=head1 NAME

P2P::qBittorrent::File - Representation of a file within a qBittorrent torrent

=head1 DESCRIPTION

Represents an individual file returned by L<P2P::qBittorrent::Torrent/files>.

=head1 ATTRIBUTES

C<index>, C<name>, C<priority>, C<size>, C<progress>.

=cut
