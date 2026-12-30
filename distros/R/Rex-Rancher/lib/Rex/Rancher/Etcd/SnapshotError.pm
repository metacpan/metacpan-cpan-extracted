# ABSTRACT: Exception of a failed etcd snapshot save, with the files it left on the host

package Rex::Rancher::Etcd::SnapshotError;
our $VERSION = '0.005';
use v5.14.4;
use Moo;
use namespace::autoclean;

use overload
  '""'     => sub { $_[0]->message },
  fallback => 1;

has message => ( is => 'ro', required => 1 );

has paths => ( is => 'ro', predicate => 'paths_known' );

has new_files => ( is => 'ro' );

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Rex::Rancher::Etcd::SnapshotError - Exception of a failed etcd snapshot save, with the files it left on the host

=head1 VERSION

version 0.005

=head1 SYNOPSIS

  my $path = eval { save_etcd_snapshot( name => 'ocp-20261215' ) };
  unless ( defined $path ) {
    my $err = $@;
    if ( ref $err && $err->isa('Rex::Rancher::Etcd::SnapshotError') ) {
      if ( $err->paths_known ) {
        warn "left on the host: $_\n" for @{ $err->paths };
      }
      else {
        warn "what the save left on the host is unknown\n";
        warn "new, look before deleting: $_\n" for @{ $err->new_files || [] };
      }
    }
    die $err;
  }

=head1 DESCRIPTION

What L<Rex::Rancher::Etcd/"save_etcd_snapshot(%opts)"> dies with when it
fails once the save command was sent to the host, so that a snapshot file
may be there. It stringifies to its L</message>. Nothing on the host is
deleted: a snapshot may be the only backup there is.

A failure before the save command (an invalid option, no server on etcd) is
a plain string: that call wrote nothing.

=head2 message

Required. The error text, ending in a newline.

=head2 paths

The part of L</new_files> that is attributed to this save: an arrayref,
empty when the command failed without an C<etcd-snapshot error ID> and no new
file showed up in the listing after it. C<undef>, and C<paths_known> false, when that cannot be told: the
listing after the save failed, the connection died while the command ran,
the server failed the save and gave only an C<etcd-snapshot error ID> (a
save refused because another one is running looks the same, so the new files
may be that one's), or the command exited 0 and no new file is in the
snapshot directory, so it was written somewhere else.

The attribution rests on one listing and is not a proof of what this save
wrote. A save of the same name that ran in parallel or on schedule may have
contributed a file, and after a timeout on the client's side the server may
still be writing one that is not listed yet. Take both into account before
deleting anything.

=head2 new_files

An arrayref of the absolute paths of all C<NAME-*> files in the snapshot
directory that were not there before the save and were there after it,
whoever wrote them. C<undef> only when the listing after the save failed or
did not run (the connection died while the command ran).

For showing and for looking at them on the host, B<not> for deleting
unchecked: one may be another save's, or the only backup there is.

A file that was there before and that the save overwrote (same name, node
and second) is in neither list.

=head2 paths_known

True when L</paths> is defined, the empty list included.

=head1 SEE ALSO

L<Rex::Rancher::Etcd>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/rex-rancher/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
