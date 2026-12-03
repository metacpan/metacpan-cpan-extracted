package WWW::iDRAC::Logs;

# ABSTRACT: The system event log and the lifecycle log of an iDRAC

use Moo;
use Time::Piece;
use WWW::iDRAC::Util qw( text );
use namespace::autoclean;

our $VERSION = '0.001';

sub area { 'logs' }

with 'WWW::iDRAC::Role::Capability';


# what a log service is called: an iDRAC 7 and 8 name theirs SEL and LC, and
# serve them at .../LogServices/Sel and .../LogServices/Lclog
my %NAMES = ( sel => [qw( sel )], lclog => [qw( lclog lc )] );

sub service_from {
  my ( $class, $id, $services ) = @_;
  for my $service ( @$services ) {
    my %called = map { lc $_ => 1 } grep { defined } text( $service->{Id} ), ( ( $service->{'@odata.id'} // '' ) =~ m{([^/]+)/?\z} )[0];
    return $service if grep { $called{$_} } @{ $NAMES{$id} };
  }
  return undef;
}


sub service {
  my ( $self, $id, $method ) = @_;
  my $path     = $self->linked_path( $self->resource( Managers => $method ), LogServices => $method );
  my @services = $self->fetch_members( $path, $method );
  my $service  = $self->service_from( $id, \@services );
  $self->unsupported( $method, 'the controller has no log service '.$id ) unless defined $service;
  return $service;
}


sub entries {
  my ( $self, $id, $method, %arg ) = @_;
  my $path    = $self->linked_path( $self->service( $id, $method ), Entries => $method );
  my @entries = map { $self->entry_from($_) } $self->fetch_members( $path, $method, limit => $arg{limit} // 50 );
  return [ sort { ( _epoch($b->{created}) // 0 ) <=> ( _epoch($a->{created}) // 0 ) || ( $b->{created} // '' ) cmp ( $a->{created} // '' ) } @entries ];
}

# an ISO 8601 timestamp as epoch seconds, or undef when the controller did
# not write one; entries without a timestamp go last, then by string
sub _epoch {
  my ( $iso ) = @_;
  return undef unless defined $iso && $iso =~ m{\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(Z|[+-]\d{2}:\d{2})\z};
  my ( $y, $mo, $d, $h, $mi, $s, $tz ) = ( $1, $2, $3, $4, $5, $6, $7 );
  # Time::Piece's %z wants ±HHMM, no colon
  my $z = $tz eq 'Z' ? '+0000' : ( substr( $tz, 0, 3 ).substr( $tz, 4, 2 ) );
  my $t = Time::Piece->strptime( "${y}-${mo}-${d}T${h}:${mi}:${s}${z}", '%Y-%m-%dT%H:%M:%S%z' );
  return $t->epoch;
}

sub entry_from {
  my ( $class, $doc ) = @_;
  my $severity = text( $doc->{Severity} );
  return {
    id         => text( $doc->{Id} ),
    created    => text( $doc->{Created} ),
    severity   => defined $severity ? lc $severity : undef,
    message    => text( $doc->{Message} ),
    # firmware 2.50 of an iDRAC 8 spells the key MessageID
    message_id => text( $doc->{MessageId} ) // text( $doc->{MessageID} )
  };
}


sub sel       { my ( $self, %arg ) = @_; $self->entries( sel   => 'sel',       %arg ) }
sub lifecycle { my ( $self, %arg ) = @_; $self->entries( lclog => 'lifecycle', %arg ) }


sub clear_action_from {
  my ( $class, $service ) = @_;
  my $action = ref $service->{Actions} eq 'HASH' ? $service->{Actions}{'#LogService.ClearLog'} : undef;
  $class->unsupported( 'clear_sel', 'the log service offers no clear action' ) unless ref $action eq 'HASH' && defined $action->{target};
  return $action->{target};
}


sub clear_action {
  my ( $self ) = @_;
  return $self->clear_action_from( $self->service( sel => 'clear_sel' ) );
}

sub clear_sel {
  my ( $self ) = @_;
  $self->redfish->post( $self->clear_action, {} );
  return 1;
}


sub probe_sel       { $_[0]->linked_document( $_[0]->service( sel   => 'sel' ),       Entries => 'sel' ) }
sub probe_lifecycle { $_[0]->linked_document( $_[0]->service( lclog => 'lifecycle' ), Entries => 'lifecycle' ) }
sub probe_clear_sel { $_[0]->clear_action }


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Logs - The system event log and the lifecycle log of an iDRAC

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    print $_->{created}, ' ', $_->{severity}, ' ', $_->{message}, "\n" for @{ $idrac->logs->sel( limit => 20 ) };

    $idrac->logs->clear_sel;

=head1 DESCRIPTION

The two logs an iDRAC keeps: the system event log of the hardware and the
lifecycle log of the controller. Both are found through the log services the
manager lists, by the name the service gives itself or the last part of its
address: C<SEL> or C<Sel>, and C<LC> or C<Lclog>.

C<limit> is the number of entries fetched, 50 unless given, taken from the
front of the list as the controller serves it, which is newest first on an
iDRAC. The entries fetched are returned newest first.

=head2 service_from

    my $doc = WWW::iDRAC::Logs->service_from( sel => \@log_services );

The document of the log service C<sel> or C<lclog> out of an array of
service documents, or C<undef> when none matches.

=head2 service

    my $doc = $logs->service( sel => 'clear_sel' );

The document of the log service C<sel> or C<lclog>.

=head2 entries

    my $entries = $logs->entries( sel => 'sel', limit => 50 );

What L</sel> and L</lifecycle> are made of.

=head2 entry_from

    my $entry = WWW::iDRAC::Logs->entry_from($entry_document);

The translation of one entry, without I/O.

=head2 sel

    my $entries = $logs->sel( limit => 50 );

The system event log. One hash per entry: C<id>, C<created>, C<severity> in
lower case, C<message>, C<message_id>.

=head2 lifecycle

    my $entries = $logs->lifecycle( limit => 50 );

The lifecycle log, in the same form.

=head2 clear_action_from

    my $target = WWW::iDRAC::Logs->clear_action_from($log_service_document);

The target behind L</clear_action>, without I/O: where a log service document
of an iDRAC says to POST, or L<WWW::iDRAC::Error::Unsupported>.

=head2 clear_sel

Empties the system event log. The order is taken at once and carried out
after it: an iDRAC 7 answers every read of the log with an error while it
erases it, for about a minute.

=head2 clear_action

Where L</clear_sel> sends its order, or L<WWW::iDRAC::Error::Unsupported>.

=head2 probe_sel

Reads the entry collection of the system event log, as L</sel> does.

=head2 probe_lifecycle

Reads the entry collection of the Lifecycle log, as L</lifecycle> does.

=head2 probe_clear_sel

Checks that the log service offers the action that L</clear_sel> sends.

What L<WWW::iDRAC::Role::Area/supports> asks.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
