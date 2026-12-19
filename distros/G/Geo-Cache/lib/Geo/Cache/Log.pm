package Geo::Cache::Log;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.28';

my @FIELDS = qw(id date type finder finder_id text encoded lat lon);
my %FIELD  = map { $_ => 1 } @FIELDS;
my %FIND   = map { $_ => 1 } ( 'Found it', 'Attended', 'Webcam Photo Taken' );

sub new {
    my ( $class, %f ) = @_;
    for my $k ( keys %f ) {
        croak "Geo::Cache::Log: unknown field '$k'" unless $FIELD{$k};
    }
    return bless {%f}, ref($class) || $class;
}

for my $field (@FIELDS) {
    no strict 'refs';
    *{$field} = sub {
        my $self = shift;
        $self->{$field} = shift if @_;
        return $self->{$field};
    };
}

sub is_find { $FIND{ $_[0]{type} // '' } ? 1 : 0 }

sub datetime {
    my $self = shift;
    return unless defined $self->{date} && length $self->{date};
    require DateTime::Format::ISO8601;
    return DateTime::Format::ISO8601->parse_datetime( $self->{date} );
}

1;

__END__

=head1 NAME

Geo::Cache::Log - One log entry on a geocache

=head1 SYNOPSIS

    for my $log ( $cache->logs ) {
        printf "%s  %-15s %s\n", substr( $log->date, 0, 10 ), $log->type, $log->finder;
    }

=head1 DESCRIPTION

Pocket Queries include the most recent logs on each cache. A "My Finds"
query includes your own log on every cache you've found.

=head1 METHODS

=head2 new( %fields )

Builds a log by hand. Croaks on unknown fields.

=head2 id, date, type, finder, finder_id, text, encoded, lat, lon

C<date> is the string from the file. C<type> is C<Found it>,
C<Didn't find it>, C<Write note>, C<Attended> and so on. C<text> keeps
its line breaks and is returned as written, even when C<encoded> is
true. C<lat> and C<lon> are set when the log has its own coordinates,
and undef otherwise.

=head2 datetime

The date as a L<DateTime>. A date ending in C<Z> is UTC; one without a
time zone is floating.

=head2 is_find

True for C<Found it>, C<Attended> and C<Webcam Photo Taken>.

=head1 SEE ALSO

L<Geo::Cache>, L<Geo::Cache::File>

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com)

=head1 LICENSE

Copyright 2004-2026 Rich Bowen. Licensed under the Apache License,
Version 2.0. See the LICENSE file.

=cut
